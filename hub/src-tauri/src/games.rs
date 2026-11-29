//! Read-only game discovery for common Windows launchers.
use serde::Serialize;
use std::{fs, io::Read, path::{Path, PathBuf}};

const MAX_MANIFEST_BYTES: usize = 1_000_000;

fn read_bounded<R: Read>(reader: R, max_bytes: usize) -> Option<String> {
    let mut bytes = Vec::with_capacity(max_bytes.min(8192));
    reader.take((max_bytes + 1) as u64).read_to_end(&mut bytes).ok()?;
    if bytes.len() > max_bytes { return None; }
    String::from_utf8(bytes).ok()
}

fn read_manifest(path: &Path) -> Option<String> {
    read_bounded(fs::File::open(path).ok()?, MAX_MANIFEST_BYTES)
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct GameEntry {
    pub name: String,
    pub launcher: String,
    pub install_path: String,
    pub executable: Option<String>,
}

fn add_if_valid(out: &mut Vec<GameEntry>, name: String, launcher: &str, path: PathBuf, exe_rel: Option<&str>) {
    if !path.is_dir() || name.is_empty() || name.len() > 200 || path.as_os_str().len() > 4096 { return; }
    if out.iter().any(|g| g.install_path.eq_ignore_ascii_case(&path.to_string_lossy())) { return; }
    let exe = exe_rel.map(|p| path.join(p)).filter(|p| p.is_file()).map(|p| p.to_string_lossy().into_owned());
    out.push(GameEntry { name, launcher: launcher.into(), install_path: path.to_string_lossy().into_owned(), executable: exe });
}

fn epic_games(out: &mut Vec<GameEntry>) {
    let mut roots = Vec::new();
    if let Ok(pd) = std::env::var("PROGRAMDATA") {
        roots.push(PathBuf::from(pd).join("Epic").join("EpicGamesLauncher").join("Data").join("Manifests"));
    }
    for root in roots {
        let Ok(entries) = fs::read_dir(root) else { continue };
        for entry in entries.flatten().take(500) {
            let p = entry.path();
            if p.extension().and_then(|s| s.to_str()) != Some("item") { continue; }
            let Some(raw) = read_manifest(&p) else { continue };
            let Ok(v) = serde_json::from_str::<serde_json::Value>(&raw) else { continue };
            let name = v.get("DisplayName").and_then(|x| x.as_str()).unwrap_or("Epic game");
            let app = v.get("AppName").and_then(|x| x.as_str()).unwrap_or("");
            let install = v.get("InstallLocation").and_then(|x| x.as_str()).unwrap_or("");
            if install.is_empty() { continue; }
            let exe = if app.eq_ignore_ascii_case("Fortnite") {
                Some("FortniteGame/Binaries/Win64/FortniteClient-Win64-Shipping.exe")
            } else { None };
            add_if_valid(out, name.to_string(), "Epic Games", PathBuf::from(install), exe);
        }
    }
}

fn steam_library_paths() -> Vec<PathBuf> {
    let mut roots = Vec::new();
    if let Some(p) = std::env::var_os("PROGRAMFILES(X86)") { roots.push(PathBuf::from(p).join("Steam")); }
    if let Some(p) = std::env::var_os("PROGRAMFILES") { roots.push(PathBuf::from(p).join("Steam")); }
    if let Some(local) = std::env::var_os("LOCALAPPDATA") { roots.push(PathBuf::from(local).join("Steam")); }
    let mut libraries = Vec::new();
    for root in roots {
        if root.join("steamapps").is_dir() { libraries.push(root.clone()); }
        let vdf = root.join("steamapps").join("libraryfolders.vdf");
        let Some(text) = read_manifest(&vdf) else { continue };
        for line in text.lines().take(1000) {
            let trimmed = line.trim();
            if !trimmed.contains("\"path\"") { continue; }
            if let Some((_, rest)) = trimmed.split_once("\"path\"") {
                let value = rest.trim().trim_start_matches('"').trim();
                if let Some(end) = value.find('"') {
                    let path = value[..end].replace("\\\\", "\\");
                    let candidate = PathBuf::from(path);
                    if candidate.join("steamapps").is_dir() { libraries.push(candidate); }
                }
            }
        }
    }
    libraries.sort();
    libraries.dedup();
    libraries
}

fn valid_steam_install_dir(value: &str) -> bool {
    !value.is_empty()
        && value.len() <= 200
        && value != "."
        && value != ".."
        && !value.contains('/')
        && !value.contains('\\')
        && !value.contains(':')
        && value.trim() == value
}

fn steam_games(out: &mut Vec<GameEntry>) {
    for library in steam_library_paths() {
        let apps = library.join("steamapps");
        let Ok(entries) = fs::read_dir(apps) else { continue };
        for entry in entries.flatten().take(5000) {
            let file = entry.path();
            let Some(filename) = file.file_name().and_then(|s| s.to_str()) else { continue };
            if !filename.starts_with("appmanifest_") || file.extension().and_then(|s| s.to_str()) != Some("acf") { continue; }
            let Some(text) = read_manifest(&file) else { continue };
            let name = vdf_value(&text, "name").unwrap_or_else(|| "Steam game".into());
            let install_dir = vdf_value(&text, "installdir").unwrap_or_default();
            if !valid_steam_install_dir(&install_dir) { continue; }
            let path = library.join("steamapps").join("common").join(install_dir);
            add_if_valid(out, name, "Steam", path, None);
        }
    }
}

fn vdf_value(text: &str, key: &str) -> Option<String> {
    for line in text.lines().take(2000) {
        let line = line.trim();
        let Some(after_open) = line.strip_prefix('"') else { continue };
        let Some((found_key, after_key)) = after_open.split_once('"') else { continue };
        if found_key != key { continue; }
        let value = after_key.trim().strip_prefix('"')?;
        let (value, _) = value.split_once('"')?;
        return Some(value.to_string());
    }
    None
}


/// Read-only discovery for launchers that keep their games in conventional folders.
/// This intentionally avoids crawling protected WindowsApps directories or modifying manifests.
fn conventional_launcher_games(out: &mut Vec<GameEntry>) {
    let pf = std::env::var_os("PROGRAMFILES").map(PathBuf::from).unwrap_or_else(|| PathBuf::from(r"C:\Program Files"));
    let pfx86 = std::env::var_os("PROGRAMFILES(X86)").map(PathBuf::from).unwrap_or_else(|| PathBuf::from(r"C:\Program Files (x86)"));
    let mut roots: Vec<(PathBuf, &str)> = Vec::new();

    roots.push((pf.join("EA Games"), "EA app"));
    roots.push((pfx86.join("Ubisoft").join("Ubisoft Game Launcher").join("games"), "Ubisoft Connect"));
    let system = std::env::var_os("SYSTEMDRIVE").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("C:\\"));
    roots.push((system.join("XboxGames"), "Xbox app"));

    for (root, launcher) in roots {
        let Ok(entries) = fs::read_dir(&root) else { continue };
        for entry in entries.flatten().take(1000) {
            let path = entry.path();
            if !path.is_dir() { continue; }
            let name = entry.file_name().to_string_lossy().trim().to_string();
            if name.is_empty() { continue; }
            add_if_valid(out, name, launcher, path, None);
        }
    }

    // Riot's common default install paths. Verify the game executable before listing it.
    let riot = PathBuf::from(r"C:\Riot Games");
    add_if_valid(out, "VALORANT".into(), "Riot Client", riot.join("VALORANT").join("live"),
        Some("VALORANT.exe"));
    add_if_valid(out, "League of Legends".into(), "Riot Client", riot.join("League of Legends"),
        Some("LeagueClient.exe"));
}

pub fn scan() -> Vec<GameEntry> {
    let mut games = Vec::new();
    if cfg!(windows) { epic_games(&mut games); steam_games(&mut games); conventional_launcher_games(&mut games); }
    games.sort_by(|a,b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    games
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;
    #[test]
    fn bounded_manifest_reader_rejects_oversized_and_invalid_utf8() {
        assert_eq!(read_bounded(std::io::Cursor::new(b"small"), 5).as_deref(), Some("small"));
        assert!(read_bounded(std::io::Cursor::new(b"larger"), 5).is_none());
        assert!(read_bounded(std::io::Cursor::new(vec![0xff, 0xfe]), 5).is_none());
    }

    #[test]
    fn steam_install_directory_must_be_a_single_safe_name() {
        for invalid in ["", ".", "..", "../outside", "..\\outside", "C:", " game "] {
            assert!(!valid_steam_install_dir(invalid), "accepted unsafe install dir: {invalid}");
        }
        assert!(valid_steam_install_dir("Fortnite"));
        assert!(valid_steam_install_dir("Game 2"));
    }

    #[test]
    fn parses_steam_vdf_values() {
        let v = "\"AppState\"\n{\n  \"name\" \"Fortnite Test\"\n  \"installdir\" \"Example\"\n}";
        assert_eq!(vdf_value(v, "name").as_deref(), Some("Fortnite Test"));
        assert_eq!(vdf_value(v, "installdir").as_deref(), Some("Example"));
    }
    #[test]
    fn nonexistent_install_is_not_added() {
        let mut games = Vec::new();
        add_if_valid(&mut games, "Missing".into(), "Test", Path::new("Z:/lio-hub-no-such-game").to_path_buf(), None);
        assert!(games.is_empty());
    }
}
