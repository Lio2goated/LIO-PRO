//! The hub only ever opens Lio Tweaks' own websites in the user's browser:
//! the live site, and the store-test copy used by the test environment.

pub const LIO_SITES: [&str; 2] = ["https://liostweaks.netlify.app", "https://store-test--liostweaks.netlify.app"];

/// Returns the URL if it is an https page on a Lio Tweaks site, otherwise an error.
pub fn check_lio_link(url: &str) -> Result<&str, String> {
    let rest = LIO_SITES
        .iter()
        .find_map(|s| url.strip_prefix(s))
        .ok_or_else(|| "Lio Hub only opens liostweaks.netlify.app pages.".to_string())?;
    // Must be the site root or a path/query/hash on it - never "liostweaks.netlify.app.evil.com"
    // or "liostweaks.netlify.app@evil.com".
    if !(rest.is_empty() || rest.starts_with('/') || rest.starts_with('#') || rest.starts_with('?')) {
        return Err("Lio Hub only opens liostweaks.netlify.app pages.".to_string());
    }
    if url.chars().any(|c| c.is_control() || c.is_whitespace()) {
        return Err("That link isn't valid.".to_string());
    }
    Ok(url)
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn allows_only_the_lio_site() {
        for ok in [
            "https://liostweaks.netlify.app",
            "https://liostweaks.netlify.app/",
            "https://liostweaks.netlify.app/#/guides",
            "https://liostweaks.netlify.app/?a=1#/store",
            "https://store-test--liostweaks.netlify.app/#/pro",
        ] {
            assert!(check_lio_link(ok).is_ok(), "{ok}");
        }
        for bad in [
            "http://liostweaks.netlify.app/",
            "https://liostweaks.netlify.app.evil.com/",
            "https://liostweaks.netlify.app@evil.com/",
            "https://evil.com/?https://liostweaks.netlify.app",
            "file:///C:/Windows/System32/cmd.exe",
            "javascript:alert(1)",
            "https://liostweaks.netlify.app/ x",
            "https://other--liostweaks.netlify.app/",
            "https://store-test--liostweaks.netlify.app.evil.com/",
            "",
        ] {
            assert!(check_lio_link(bad).is_err(), "{bad}");
        }
    }
}
