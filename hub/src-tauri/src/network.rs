//! Safe, read-only network latency diagnostics.
use serde::Serialize;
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
        let after = &lower[marker + 4..];
        let after = after.trim_start_matches(|c: char| c == ' ' || c == '=' || c == '<');
        if after.starts_with('<') { return Some(1.0); }
        let token: String = after.chars().take_while(|c| c.is_ascii_digit() || *c == '.').collect();
        token.parse::<f64>().ok().filter(|v| v.is_finite() && *v >= 0.0 && *v < 120_000.0)
    }).collect()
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

#[cfg(test)]
mod tests {
    use super::*;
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
    fn parses_windows_and_unix_ping_times() {
        let sample = "Reply from 1.1.1.1: bytes=32 time=12ms TTL=58\n64 bytes from 1.1.1.1: icmp_seq=1 ttl=58 time=14.5 ms";
        assert_eq!(parse_times(sample), vec![12.0,14.5]);
    }
}
