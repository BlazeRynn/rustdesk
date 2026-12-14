use super::direct;
use crate::server::{self, ConnectionMeta};
use base::config::keys::OPTION_DIRECT_SERVER;
use hbb_common::{
    allow_err,
    config::{self, Config},
    log, sleep, tokio, Stream,
};
use std::time::Duration;

pub(crate) async fn run() {
    if config::is_outgoing_only() {
        return std::future::pending::<()>().await;
    }
    server::check_zombie();
    let server = server::new();
    std::thread::spawn(|| {
        allow_err!(super::start_listening());
    });
    scrap::codec::test_av1();

    loop {
        if Config::get_bool_option("stop-service") {
            server.write().unwrap().close_connections();
            sleep(1.).await;
            continue;
        }
        if !Config::get_bool_option(OPTION_DIRECT_SERVER) {
            sleep(1.).await;
            continue;
        }
        let port = direct::configured_port();
        let listener = match hbb_common::tcp::listen_any(port).await {
            Ok(listener) => listener,
            Err(err) => {
                hbb_common::throttled_log!(
                    Duration::from_secs(30),
                    error,
                    "Direct listener on {port}: {err}"
                );
                sleep(1.).await;
                continue;
            }
        };
        direct::listening(port);
        while Config::get_bool_option(OPTION_DIRECT_SERVER)
            && !Config::get_bool_option("stop-service")
            && port == direct::configured_port()
        {
            let (stream, addr) = match hbb_common::timeout(1000, listener.accept()).await {
                Ok(Ok(pair)) => pair,
                Ok(Err(err)) => {
                    hbb_common::throttled_log!(
                        Duration::from_secs(30),
                        error,
                        "Direct accept: {err}"
                    );
                    sleep(1.).await;
                    break;
                }
                Err(_) => continue,
            };
            if let Err(err) = stream.set_nodelay(true) {
                log::trace!("TCP_NODELAY: {err}");
            }
            let local = stream
                .local_addr()
                .unwrap_or_else(|_| Config::get_any_listen_addr(true));
            let server = server.clone();
            tokio::spawn(async move {
                if let Err(err) = server::create_tcp_connection(
                    server,
                    Stream::from(stream, local),
                    addr,
                    ConnectionMeta::default(),
                )
                .await
                {
                    log::trace!("Direct connection: {err}");
                }
            });
        }
        direct::listening(0);
    }
}
