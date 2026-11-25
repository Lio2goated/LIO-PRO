//! Which platform the hub runs on. Lio Hub targets Windows, macOS, iOS and Android.
//! Linux builds exist only for development and automated testing.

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
    matches!(normalize_os(os), "windows" | "macos" | "ios" | "android")
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn supported_platforms() {
        for os in ["windows", "macos", "ios", "android"] {
            assert!(is_supported(os), "{os}");
            assert_eq!(normalize_os(os), os);
        }
        assert!(!is_supported("linux"));
        assert!(!is_supported("freebsd"));
        assert_eq!(normalize_os("freebsd"), "other");
    }
}
