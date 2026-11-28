//! Lio Hub's full feature set currently targets Windows desktop.
//! Other targets are development-only and do not report full support.

pub fn normalize_os(os: &str) -> &'static str {
    match os {
        "windows" => "windows",
        "macos" => "macos",
        "ios" => "ios",
        "android" => "android",
        "linux" => "linux",
        _ => "other",
    }
}

pub fn is_supported(os: &str) -> bool {
    matches!(normalize_os(os), "windows")
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn supported_platforms() {
        for os in ["windows"] {
            assert!(is_supported(os), "{os}");
            assert_eq!(normalize_os(os), os);
        }
        assert!(!is_supported("macos"));
        assert!(!is_supported("ios"));
        assert!(!is_supported("android"));
        assert!(!is_supported("linux"));
        assert!(!is_supported("freebsd"));
        assert_eq!(normalize_os("freebsd"), "other");
    }
}
