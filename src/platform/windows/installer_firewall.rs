use hbb_common::config;

pub(super) const FAILURE: u32 = 0x5253_0006;
const DIRECT: &str = "Direct TCP";
const DISCOVERY: &str = "Discovery UDP";

pub(super) fn install(exe: &str, preference: &str) -> String {
    if preference != "1" {
        return String::new();
    }
    commands(
        &crate::get_app_name(),
        exe,
        crate::lan::direct::configured_port(),
        config::is_outgoing_only(),
    )
}

fn commands(app: &str, exe: &str, port: u16, outgoing_only: bool) -> String {
    let rule = |label: &str, direction: &str, ports: &str| {
        let selector = format!(r#"name="{app} {label}" dir={direction}"#);
        let settings =
            format!(r#"program="{exe}" action=allow enable=yes profile=any remoteip=any {ports}"#);
        format!(
            r#"netsh advfirewall firewall show rule {selector} >nul
if errorlevel 1 (
    netsh advfirewall firewall add rule {selector} {settings}
) else (
    netsh advfirewall firewall set rule {selector} new {settings}
)
if errorlevel 1 exit /b {FAILURE}
"#
        )
    };
    let mut script = rule("Service", "out", "");
    // Older EXE installs used one unrestricted inbound rule for the same executable.
    script.push_str(&format!(
        "netsh advfirewall firewall delete rule name=\"{app} Service\" dir=in program=\"{exe}\" >nul\n"
    ));
    if !outgoing_only {
        script.push_str(&rule(
            DIRECT,
            "in",
            &format!("protocol=TCP localport={port}"),
        ));
        script.push_str(&rule(
            DISCOVERY,
            "in",
            &format!("protocol=UDP localport={}", config::DISCOVERY_PORT),
        ));
    }
    script
}

pub(super) fn uninstall(app: &str) -> String {
    ["Service", DIRECT, DISCOVERY]
        .map(|label| format!("netsh advfirewall firewall delete rule name=\"{app} {label}\""))
        .join("\n")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn install_and_repair_scope_inbound_rules_to_the_installed_executable() {
        let exe = r"C:\Program Files (x86)\Desk & Tools\RustDesk.exe";
        let script = commands("RustDesk", exe, 32100, false);
        for (label, protocol, port) in [(DIRECT, "TCP", 32100), (DISCOVERY, "UDP", 21119)] {
            let name = format!(r#"name="RustDesk {label}""#);
            assert!(script.contains(&format!("show rule {name} dir=in")));
            for action in ["add", "set"] {
                let line = script
                    .lines()
                    .find(|l| l.contains(&format!("{action} rule {name} dir=in")))
                    .unwrap();
                assert!(line.contains(&format!(r#"program="{exe}""#)));
                assert!(line.contains(&format!(
                    "profile=any remoteip=any protocol={protocol} localport={port}"
                )));
            }
            assert!(uninstall("RustDesk").contains(&format!("delete rule {name}")));
        }
    }

    #[test]
    fn opt_out_and_outgoing_only_do_not_open_inbound_ports() {
        assert!(install("RustDesk.exe", "0").is_empty());
        let script = commands("RustDesk", "RustDesk.exe", 21118, true);
        assert!(!script
            .lines()
            .any(|l| l.contains("dir=in") && l.contains("action=allow")));
    }
}
