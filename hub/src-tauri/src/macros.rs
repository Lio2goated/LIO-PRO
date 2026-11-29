//! Macro Studio files: export (Save dialog) and import (Open dialog).
//! Only plain-text Lio Macro Studio files, at most 1 MB. The interface checks the content
//! (format, version, safety rules) before using it.

use serde::Deserialize;

pub const MAX_FILE: usize = 1_000_000;

#[derive(Debug, Clone, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum MacroStep {
    CopyText { text: String },
    LaunchApp { app: String },
    OpenUrl { url: String },
    Wait { milliseconds: u64 },
}

fn valid_port(port: &str) -> bool {
    !port.is_empty()
        && !port.starts_with('0')
        && port.bytes().all(|b| b.is_ascii_digit())
        && port.parse::<u16>().is_ok_and(|value| value != 0)
}

fn valid_https_host(authority: &str) -> bool {
    if authority.is_empty() || authority.contains('@') || !authority.is_ascii() {
        return false;
    }

    // Bracketed IPv6 literals are valid URL authorities; colons in an IPv6
    // address must not be mistaken for a port separator.
    if let Some(literal) = authority.strip_prefix('[') {
        let Some((address, suffix)) = literal.split_once(']') else { return false };
        if address.parse::<std::net::Ipv6Addr>().is_err() {
            return false;
        }
        return suffix.is_empty()
            || suffix.strip_prefix(':').is_some_and(valid_port);
    }

    let mut parts = authority.split(':');
    let hostname = parts.next().unwrap_or("");
    if let Some(port) = parts.next() {
        if !valid_port(port) || parts.next().is_some() {
            return false;
        }
    }
    if hostname.is_empty() || hostname.len() > 253 {
        return false;
    }
    hostname.split('.').all(|label| {
        !label.is_empty() && label.len() <= 63
            && label.as_bytes()[0].is_ascii_alphanumeric()
            && label.as_bytes()[label.len() - 1].is_ascii_alphanumeric()
            && label.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-')
    })
}

pub fn validate_steps(steps: &[MacroStep]) -> Result<(), String> {
    if steps.is_empty() || steps.len() > 25 {
        return Err("A macro must contain between 1 and 25 steps.".into());
    }
    let mut total_wait = 0u64;
    for step in steps {
        match step {
            MacroStep::CopyText { text } if text.len() <= 10_000 => {},
            MacroStep::CopyText { .. } => return Err("A text snippet can contain up to 10,000 bytes.".into()),
            MacroStep::LaunchApp { app } if ["notepad", "calculator", "file_explorer", "task_manager", "paint", "snipping_tool"].contains(&app.as_str()) => {},
            MacroStep::LaunchApp { .. } => return Err("That app is not in the safe launch list.".into()),
            MacroStep::OpenUrl { url } => {
                if url.len() > 2_048 || url.trim() != url || !url.is_ascii()
                    || url.bytes().any(|byte| byte.is_ascii_control() || byte.is_ascii_whitespace())
                    || url.contains('\\')
                {
                    return Err("Macro links must be valid HTTPS addresses up to 2,048 bytes.".into());
                }
                let Some((scheme, rest)) = url.split_once("://") else { return Err("Macro links must use HTTPS.".into()) };
                if scheme != "https" { return Err("Macro links must use HTTPS.".into()); }
                let host = rest.split(|c| matches!(c, '/' | '?' | '#')).next().unwrap_or("");
                if !valid_https_host(host) {
                    return Err("That macro link has an invalid hostname or port.".into());
                }
            },
            MacroStep::Wait { milliseconds } if *milliseconds <= 10_000 => {
                total_wait = total_wait.saturating_add(*milliseconds);
                if total_wait > 30_000 { return Err("A macro can contain up to 30 seconds of total waiting.".into()); }
            },
            MacroStep::Wait { .. } => return Err("A single wait step can be up to 10 seconds.".into()),
        }
    }
    Ok(())
}


/// Keeps a suggested file name to letters, numbers, spaces, dots and dashes.
pub fn safe_file_name(name: &str) -> String {
    let base: String = name.chars().filter(|c| c.is_alphanumeric() || matches!(c, ' ' | '.' | '-' | '_')).take(60).collect();
    let base = base.trim().trim_matches('.').to_string();
    let base = if base.is_empty() { "macros".to_string() } else { base };
    if base.to_ascii_lowercase().ends_with(".json") { base } else { format!("{base}.lio-macros.json") }
}

pub fn check_export(contents: &str) -> Result<(), String> {
    if contents.len() > MAX_FILE {
        return Err("This profile is too large to export.".into());
    }
    let value: serde_json::Value = serde_json::from_str(contents)
        .map_err(|_| "That profile is not valid JSON.".to_string())?;
    if value.get("format").and_then(serde_json::Value::as_str) != Some("lio-macro-studio") {
        return Err("Only Lio Macro Studio profiles can be exported.".into());
    }
    // Match the desktop and website import rule: never write a profile version
    // that this build does not understand. Missing version remains accepted for
    // compatibility with older profile files.
    if let Some(version) = value.get("version") {
        let Some(version) = version.as_f64().filter(|v| v.is_finite() && v.fract() == 0.0 && *v >= 1.0) else {
            return Err("That profile has an unsupported version.".into());
        };
        if version > 1.0 {
            return Err("That profile was made by a newer version of Lio Macro Studio.".into());
        }
    }
    Ok(())
}

pub fn read_import(bytes: &[u8]) -> Result<String, String> {
    if bytes.len() > MAX_FILE {
        return Err("That file is too large to be a Lio Macro Studio export.".into());
    }
    String::from_utf8(bytes.strip_prefix(&[0xEF, 0xBB, 0xBF]).unwrap_or(bytes).to_vec()).map_err(|_| "That file isn't a Lio Macro Studio export.".to_string())
}

pub fn read_import_reader<R: std::io::Read>(reader: R) -> Result<String, String> {
    use std::io::Read;
    let mut bytes = Vec::with_capacity(MAX_FILE + 1);
    reader.take((MAX_FILE + 1) as u64).read_to_end(&mut bytes)
        .map_err(|_| "Couldn't open the file.".to_string())?;
    read_import(&bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn file_names_are_safe() {
        assert_eq!(safe_file_name("My macros"), "My macros.lio-macros.json");
        assert_eq!(safe_file_name("../../evil\\name:*?"), "evilname.lio-macros.json");
        assert_eq!(safe_file_name(""), "macros.lio-macros.json");
        assert_eq!(safe_file_name("work.lio-macros.json"), "work.lio-macros.json");
    }
    #[test]
    fn only_macro_profiles_are_exported() {
        assert!(check_export(r#"{"format": "lio-macro-studio","version":1}"#).is_ok());
        assert!(check_export(r#"{"format":"lio-macro-studio"}"#).is_ok());
        assert!(check_export(r#"{"format":"lio-macro-studio","version":1}"#).is_ok());
        assert!(check_export(r#"{"format":"lio-macro-studio","version":99}"#).is_err(), "future profile versions are refused");
        for version in [r#""1""#, "0", "-1", "1.5", "null"] {
            let invalid = format!(r#"{{"format":"lio-macro-studio","version":{version}}}"#);
            assert!(check_export(&invalid).is_err(), "malformed version {version} is refused");
        }
        assert!(check_export(r#"{"format":"lio-macro-studio","version":1.0}"#).is_ok(), "integer-valued JSON decimals match JavaScript validation");
        assert!(check_export("anything else").is_err());
        assert!(check_export(r#"{"format":"lio-macro-studio" broken}"#).is_err(), "matching text inside malformed JSON is not enough");
        assert!(check_export(r#"{"format":"other"}"#).is_err());
        assert!(check_export(&"x".repeat(MAX_FILE + 1)).is_err());
    }
    #[test]
    fn https_authorities_accept_ipv6_and_validate_ports() {
        assert!(valid_https_host("example.com"));
        assert!(valid_https_host("example.com:443"));
        assert!(valid_https_host("[2001:db8::1]"));
        assert!(valid_https_host("[2001:db8::1]:8443"));
        assert!(!valid_https_host("[not-ipv6]"));
        assert!(!valid_https_host("[2001:db8::1]:0"));
        assert!(!valid_https_host("example.com:70000"));
        assert!(!valid_https_host("example.com:443:80"));
        assert!(!valid_https_host("example.com:0443"));
        assert!(!valid_https_host("user@example.com"));
    }

    #[test]
    fn imports_are_small_text_files() {
        assert_eq!(read_import(b"{\"a\":1}").unwrap(), "{\"a\":1}");
        assert_eq!(read_import(b"\xEF\xBB\xBF{}").unwrap(), "{}", "byte-order mark removed");
        assert!(read_import(&[0xff, 0xfe, 0x00]).is_err());
        assert!(read_import(&vec![b' '; MAX_FILE + 1]).is_err());
        let oversized = std::io::Cursor::new(vec![b' '; MAX_FILE + 10]);
        assert!(read_import_reader(oversized).is_err(), "reader stops at the size limit plus one byte");
        let valid = std::io::Cursor::new(b"{\"format\":\"lio-macro-studio\"}".to_vec());
        assert_eq!(read_import_reader(valid).unwrap(), r#"{"format":"lio-macro-studio"}"#);
    }
    #[test]
    fn validates_https_hosts_and_ports() {
        assert!(valid_https_host("example.com"));
        assert!(valid_https_host("example.com:443"));
        for host in ["", "-evil.com", "evil-.com", "a..b", "example.com:abc", "example.com:70000", "example.com:443:80", "user@example.com"] {
            assert!(!valid_https_host(host), "accepted {host}");
        }
    }

    #[test]
    fn validates_only_bounded_desktop_actions() {
        let safe = vec![
            MacroStep::CopyText { text: "Hello".into() },
            MacroStep::LaunchApp { app: "notepad".into() },
            MacroStep::OpenUrl { url: "https://example.com/tools".into() },
            MacroStep::Wait { milliseconds: 500 },
        ];
        assert!(validate_steps(&safe).is_ok());
        assert!(validate_steps(&[]).is_err());
        assert!(validate_steps(&[MacroStep::LaunchApp { app: "cmd".into() }]).is_err());
        assert!(validate_steps(&[MacroStep::OpenUrl { url: "javascript:alert(1)".into() }]).is_err());
        assert!(validate_steps(&[MacroStep::OpenUrl { url: "https://example.com@evil.test".into() }]).is_err());
        for url in [" https://example.com", "https://example.com ", "https://example.com\\@evil.test", "https://example.com\n.evil", "https://éxample.com"] {
            assert!(validate_steps(&[MacroStep::OpenUrl { url: url.into() }]).is_err(), "accepted invalid URL {url:?}");
        }
        assert!(validate_steps(&[MacroStep::OpenUrl { url: format!("https://example.com/{}", "a".repeat(2_050)) }]).is_err());
        assert!(validate_steps(&[MacroStep::Wait { milliseconds: 10_001 }]).is_err());
        assert!(validate_steps(&[
            MacroStep::Wait { milliseconds: 10_000 },
            MacroStep::Wait { milliseconds: 10_000 },
            MacroStep::Wait { milliseconds: 10_000 },
            MacroStep::Wait { milliseconds: 1 },
        ]).is_err());
    }

}
