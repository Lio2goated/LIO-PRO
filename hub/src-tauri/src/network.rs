//! Safe, read-only network latency diagnostics.
use serde::{Deserialize, Serialize};
use std::process::Command;

#[derive(Debug, Clone, Serialize)]
pub struct PingResult {
    pub host: String,
    pub sent: u8,
    pub received: u8,
    pub packet_loss_percent: f64,
    pub min_ms: Option<f64>,
    pub average_ms: Option<f64>,
    pub max_ms: Option<f64>,
    pub jitter_ms: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all(deserialize = "PascalCase"))]
pub struct NetworkAdapterInfo {
    pub name: String,
    pub manufacturer: String,
    pub enabled: String,
    pub speed: String,
    pub driver_version: String,
    pub driver_date: String,
}

fn truncate_utf8(value: &mut String, max_bytes: usize) {
    if value.len() <= max_bytes { return; }
    let mut boundary = max_bytes;
    while !value.is_char_boundary(boundary) { boundary -= 1; }
    value.truncate(boundary);
}

/// Reads a bounded list of physical network adapters and their installed driver metadata.
pub fn adapters() -> Result<Vec<NetworkAdapterInfo>, String> {
    if !cfg!(windows) {
        return Err("Network adapter inventory is currently supported on Windows only.".into());
    }
    let script = "$items = Get-CimInstance -ClassName Win32_NetworkAdapter -Filter \"PhysicalAdapter=True\" | Where-Object { $_.Name } | Select-Object -First 16; $rows = @($items | ForEach-Object { [pscustomobject]@{ Name=[string]$_.Name; Manufacturer=[string]$_.Manufacturer; Enabled=[string]$_.NetEnabled; Speed=[string]$_.Speed; DriverVersion=[string]$_.DriverVersion; DriverDate=[string]$_.DriverDate } }); ConvertTo-Json -InputObject $rows -Compress";
    let output = Command::new("powershell.exe")
        .args(["-NoProfile", "-NonInteractive", "-Command", script])
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .output()
        .map_err(|e| format!("Couldn't inspect Windows network adapters: {e}"))?;
    if !output.status.success() {
        return Err("Windows could not read network adapter information.".into());
    }
    if output.stdout.len() > 64 * 1024 {
        return Err("Windows returned an unexpectedly large network adapter list.".into());
    }
    let text = String::from_utf8_lossy(&output.stdout);
    let parsed: Vec<NetworkAdapterInfo> = serde_json::from_str(text.trim())
        .map_err(|_| "Windows returned unreadable network adapter information.".to_string())?;
    Ok(parsed.into_iter().filter(|a| !a.name.trim().is_empty())
        .map(|mut a| {
            truncate_utf8(&mut a.name, 200);
            truncate_utf8(&mut a.manufacturer, 200);
            truncate_utf8(&mut a.enabled, 20);
            truncate_utf8(&mut a.speed, 40);
            truncate_utf8(&mut a.driver_version, 80);
            truncate_utf8(&mut a.driver_date, 80);
            a
        }).take(16).collect())
}

pub fn validate_host(host: &str) -> Result<(), String> {
    if host.is_empty() || host.len() > 253 || !host.is_ascii()
        || !host.chars().all(|c| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | ':'))
        || host.starts_with('.') || host.starts_with('-') || host.ends_with('.') || host.contains("..")
    {
        return Err("Enter a valid hostname or IP address.".into());
    }
    Ok(())
}

fn parse_times(output: &str) -> Vec<f64> {
    output.lines().filter_map(|line| {
        let lower = line.to_ascii_lowercase();
        let marker = lower.find("time")?;
        let after = lower[marker + 4..].trim_start();
        if after.starts_with('<') { return Some(1.0); }
        let after = after.trim_start_matches('=').trim_start();
        let token: String = after.chars().take_while(|c| c.is_ascii_digit() || *c == '.').collect();
        token.parse::<f64>().ok().filter(|v| v.is_finite() && *v >= 0.0 && *v < 120_000.0)
    }).collect()
}


#[derive(Debug, Clone, Serialize)]
pub struct DnsResult {
    pub host: String,
    pub lookup_ms: f64,
    pub is_ip_literal: bool,
    pub addresses: Vec<String>,
}

/// Measures the operating system's DNS resolution for the selected host.
pub fn dns_lookup(host: &str) -> Result<DnsResult, String> {
    use std::net::ToSocketAddrs;
    use std::time::Instant;
    validate_host(host)?;
    let start = Instant::now();
    // IP literals do not need DNS resolution. Return them directly rather than
    // passing an unbracketed IPv6 address to the socket-address resolver.
    if let Ok(ip) = host.parse::<std::net::IpAddr>() {
        return Ok(DnsResult { host: host.to_string(), lookup_ms: 0.0, is_ip_literal: true, addresses: vec![ip.to_string()] });
    }
    let resolved = (host, 0u16).to_socket_addrs()
        .map_err(|_| "DNS lookup failed. Check the hostname and your DNS connection.".to_string())?;
    let mut addresses = Vec::new();
    for address in resolved.take(8) {
        let value = address.ip().to_string();
        if !addresses.contains(&value) { addresses.push(value); }
    }
    if addresses.is_empty() {
        return Err("DNS returned no addresses for that host.".into());
    }
    Ok(DnsResult {
        host: host.to_string(),
        lookup_ms: (start.elapsed().as_secs_f64() * 1000.0 * 10.0).round() / 10.0,
        is_ip_literal: false,
        addresses,
    })
}

pub fn ping(host: &str) -> Result<PingResult, String> {
    validate_host(host)?;
    let mut cmd = if cfg!(windows) { let mut c=Command::new("ping"); c.args(["-n","5","-w","1200",host]); c }
        else { let mut c=Command::new("ping"); c.args(["-c","5","-W","2",host]); c };
    let output = cmd.stdout(std::process::Stdio::piped()).stderr(std::process::Stdio::null())
        .output().map_err(|e| format!("Couldn't run the system ping test: {e}"))?;
    let text = String::from_utf8_lossy(&output.stdout);
    let times = parse_times(&text);
    let received = times.len().min(5) as u8;
    let sent = 5u8;
    let loss = ((sent - received) as f64 / sent as f64) * 100.0;
    let min = times.iter().copied().reduce(f64::min);
    let max = times.iter().copied().reduce(f64::max);
    let avg = if times.is_empty() { None } else { Some(times.iter().sum::<f64>() / times.len() as f64) };
    let jitter = if times.len() < 2 { None } else {
        let diffs: Vec<f64> = times.windows(2).map(|w| (w[1]-w[0]).abs()).collect();
        Some(diffs.iter().sum::<f64>() / diffs.len() as f64)
    };
    if !output.status.success() && times.is_empty() {
        return Err("The ping test received no replies. Check the hostname and network connection.".into());
    }
    Ok(PingResult { host: host.into(), sent, received, packet_loss_percent: loss,
        min_ms: min, average_ms: avg, max_ms: max, jitter_ms: jitter })
}

#[derive(Debug, Clone, Serialize)]
pub struct TraceResult {
    pub host: String,
    pub hops: Vec<String>,
}

/// Runs a bounded, read-only Windows route trace. It never changes network settings.
pub fn trace_route(host: &str) -> Result<TraceResult, String> {
    validate_host(host)?;
    if !cfg!(windows) {
        return Err("Route tracing is currently supported on Windows only.".into());
    }
    let output = Command::new("tracert")
        .args(["-d", "-h", "12", "-w", "700", host])
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .output()
        .map_err(|e| format!("Couldn't start the Windows route trace: {e}"))?;
    let text = String::from_utf8_lossy(&output.stdout);
    let hops = text.lines()
        .map(str::trim)
        .filter(|line| !line.is_empty())
        .filter(|line| line.chars().any(|c| c.is_ascii_digit()))
        .take(16)
        .map(|line| line.chars().take(200).collect::<String>())
        .collect::<Vec<_>>();
    if hops.is_empty() {
        return Err("Windows returned no route trace results. Check the hostname and network connection.".into());
    }
    Ok(TraceResult { host: host.to_string(), hops })
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn adapter_metadata_truncation_preserves_utf8_boundaries() {
        let mut value = "é".repeat(120);
        truncate_utf8(&mut value, 201);
        assert!(value.len() <= 201);
        assert!(value.is_char_boundary(value.len()));
    }

    #[test]
    fn network_adapter_inventory_deserializes_bounded_driver_metadata() {
        let json = r#"[{"Name":"Intel Wi-Fi","Manufacturer":"Intel","Enabled":"True","Speed":"866 Mbps","DriverVersion":"23.4.0","DriverDate":"2026-01-01"}]"#;
        let adapters: Vec<NetworkAdapterInfo> = serde_json::from_str(json).unwrap();
        assert_eq!(adapters.len(), 1);
        assert_eq!(adapters[0].name, "Intel Wi-Fi");
        assert_eq!(adapters[0].driver_version, "23.4.0");
        assert_eq!(adapters[0].speed, "866 Mbps");
    }

    #[test]
    fn rejects_shell_metacharacters_and_bad_hosts() {
        for host in ["", "bad host", "example.com; whoami", "$(cmd)", "a..b", ".hidden", "-t"] {
            assert!(validate_host(host).is_err(), "accepted {host}");
        }
        assert!(validate_host("1.1.1.1").is_ok());
        assert!(validate_host("dns.google").is_ok());
        assert!(validate_host("2001:4860:4860::8888").is_ok());
    }
    #[test]
    fn route_trace_rejects_invalid_hosts_before_running() {
        assert!(trace_route("-d").is_err());
        assert!(trace_route("example.com;whoami").is_err());
    }

    #[test]
    fn dns_ip_literals_do_not_go_through_hostname_resolution() {
        let result = dns_lookup("2001:4860:4860::8888").unwrap();
        assert_eq!(result.addresses, vec!["2001:4860:4860::8888"]);
        assert_eq!(result.lookup_ms, 0.0);
        assert!(result.is_ip_literal);
    }
    #[test]
    fn parses_windows_and_unix_ping_times_including_sub_millisecond_replies() {
        let sample = "Reply from 1.1.1.1: bytes=32 time=12ms TTL=58\n64 bytes from 1.1.1.1: icmp_seq=1 ttl=58 time=14.5 ms\nReply from 192.168.1.1: bytes=32 time<1ms TTL=64";
        assert_eq!(parse_times(sample), vec![12.0,14.5,1.0]);
    }
}
