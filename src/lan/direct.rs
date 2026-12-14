use base::config::keys;
use hbb_common::{
    bail,
    config::{self, Config, CONNECT_TIMEOUT},
    ResultType, Stream,
};
use std::{
    net::{IpAddr, SocketAddr},
    sync::atomic::{AtomicU16, Ordering},
};

const DEFAULT_PORT: u16 = 21118;
const PORT_PREFIX: &str = "direct-port=";
static LISTENING_PORT: AtomicU16 = AtomicU16::new(0);

pub(crate) fn configure() {
    config::DEFAULT_SETTINGS
        .write()
        .unwrap()
        .entry(keys::OPTION_DIRECT_SERVER.to_owned())
        .or_insert_with(|| "Y".to_owned());
}

pub(crate) fn listening(port: u16) {
    LISTENING_PORT.store(port, Ordering::Relaxed);
}

pub(crate) fn port() -> u16 {
    LISTENING_PORT.load(Ordering::Relaxed)
}

pub(crate) fn configured_port() -> u16 {
    parse_port(&Config::get_option(keys::OPTION_DIRECT_ACCESS_PORT))
}

fn parse_port(value: &str) -> u16 {
    value
        .parse::<u16>()
        .ok()
        .filter(|&p| p != 0)
        .unwrap_or(DEFAULT_PORT)
}

#[cfg(not(target_os = "ios"))]
pub(crate) fn local_endpoints() -> String {
    let port = parse_port(&crate::ui_interface::get_option(
        keys::OPTION_DIRECT_ACCESS_PORT,
    ));
    let mut interfaces = default_net::get_interfaces();
    interfaces.sort_by_key(|i| i.gateway.is_none());
    let mut addresses = Vec::new();
    for interface in interfaces {
        if !interface.is_up() || interface.is_loopback() {
            continue;
        }
        for addr in interface.ipv4 {
            if let Some(id) = address_label(IpAddr::V4(addr.addr), port) {
                if !addresses.contains(&id) {
                    addresses.push(id);
                }
            }
        }
    }
    addresses.join(",")
}

fn socket_address(peer: &str) -> Option<SocketAddr> {
    peer.parse::<IpAddr>()
        .map(|ip| SocketAddr::new(ip, DEFAULT_PORT))
        .or_else(|_| peer.parse::<SocketAddr>())
        .ok()
        .filter(|addr| addr.port() != 0 && !addr.ip().is_unspecified() && !addr.ip().is_multicast())
}

pub(crate) fn is_discovery_target(id: &str) -> bool {
    socket_address(id).is_some()
}

// Only an explicit connection target may use DNS. Discovery always uses the packet source.
fn endpoint(peer: &str) -> Option<String> {
    if let Some(addr) = socket_address(peer) {
        return Some(addr.to_string());
    }
    let host = crate::check_port(peer, DEFAULT_PORT.into());
    let (domain, port) = host.rsplit_once(':')?;
    if domain.len() > 253
        || port.parse::<u16>().ok()? == 0
        || !hbb_common::is_domain_port_str(&host)
    {
        return None;
    }
    Some(host)
}

pub(crate) fn is_endpoint(id: &str) -> bool {
    endpoint(id).is_some()
}

pub(crate) async fn connect(peer: &str) -> ResultType<Stream> {
    let Some(addr) = endpoint(peer) else {
        bail!("Invalid IP");
    };
    Stream::new(addr, None, CONNECT_TIMEOUT).await
}

pub(super) fn advertise(port: u16) -> String {
    format!("{PORT_PREFIX}{port}")
}

pub(super) fn discovered(ip: IpAddr, misc: &str) -> Option<String> {
    let port = misc.strip_prefix(PORT_PREFIX)?.parse::<u16>().ok()?;
    address_label(ip, port)
}

fn address_label(ip: IpAddr, port: u16) -> Option<String> {
    match port {
        0 => None,
        DEFAULT_PORT => Some(ip.to_string()),
        _ => Some(SocketAddr::new(ip, port).to_string()),
    }
}

pub(crate) fn online(ids: Vec<String>) -> (Vec<String>, Vec<String>) {
    let peers = config::LanPeers::load();
    ids.into_iter()
        .partition(|id| peers.peers.iter().any(|p| p.online && p.id == *id))
}

#[cfg(test)]
mod tests {
    use super::*;
    use hbb_common::{
        direct_proto::{DiscoveryMessage, PeerDiscovery},
        protobuf::Message as _,
        tokio,
    };

    #[tokio::test]
    async fn a_discovered_endpoint_exchanges_frames_without_a_server() {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let addr = listener.local_addr().unwrap();
        let inbox = std::net::UdpSocket::bind("127.0.0.1:0").unwrap();
        let responder = std::net::UdpSocket::bind("127.0.0.1:0").unwrap();
        let mut reply = DiscoveryMessage::new();
        reply.set_peer_discovery(PeerDiscovery {
            cmd: "pong".to_owned(),
            id: "123456789".to_owned(),
            mac: "02:00:00:00:00:01".to_owned(),
            misc: advertise(addr.port()),
            ..Default::default()
        });
        responder
            .send_to(
                &reply.write_to_bytes().unwrap(),
                inbox.local_addr().unwrap(),
            )
            .unwrap();
        let mut peers = crate::lan::spawn_wait_responses(vec![inbox]);
        let peer = hbb_common::timeout(5000, peers.recv())
            .await
            .unwrap()
            .unwrap();
        assert_eq!(peer.id, addr.to_string());
        let mut client = connect(&peer.id).await.unwrap();
        let (socket, _) = listener.accept().await.unwrap();
        let mut receiver = Stream::from(socket, addr);
        client.send_raw(b"lan".to_vec()).await.unwrap();
        assert_eq!(
            &receiver.next_timeout(2000).await.unwrap().unwrap()[..],
            b"lan"
        );
    }

    #[test]
    fn discovery_connects_to_the_responder_at_its_direct_port() {
        let ip = IpAddr::V4(std::net::Ipv4Addr::new(192, 168, 1, 24));
        for port in [DEFAULT_PORT, 24242] {
            let id = discovered(ip, &advertise(port)).unwrap();
            assert_eq!(
                endpoint(&id).unwrap(),
                SocketAddr::new(ip, port).to_string()
            );
        }
        let public = "203.0.113.1".parse().unwrap();
        assert_eq!(
            discovered(public, &advertise(32100)).as_deref(),
            Some("203.0.113.1:32100")
        );
        assert!(discovered(ip, "").is_none());
        assert!(discovered(ip, "direct-port=0").is_none());
        assert!(discovered(ip, "direct-port=other:21118").is_none());
    }

    #[test]
    fn manual_hosts_accept_public_addresses_and_domains_without_id_lookup() {
        for (peer, target) in [
            ("203.0.113.1", "203.0.113.1:21118"),
            ("203.0.113.1:32100", "203.0.113.1:32100"),
            ("2001:db8::1", "[2001:db8::1]:21118"),
            ("[2001:db8::1]:1234", "[2001:db8::1]:1234"),
            ("desk.example.org", "desk.example.org:21118"),
            ("desk.example.org:31234", "desk.example.org:31234"),
        ] {
            assert_eq!(endpoint(peer).as_deref(), Some(target));
            assert_eq!(is_discovery_target(peer), !peer.contains("example.org"));
        }
        for peer in [
            "123456789",
            "10.0.0.2:0",
            "desk.example.org:65536",
            "https://desk.example.org",
            "0.0.0.0",
        ] {
            assert!(!is_endpoint(peer), "{peer}");
        }
    }
}
