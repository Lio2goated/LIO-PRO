//! Reversible per-game Windows graphics preference.
//!
//! Uses the documented per-application UserGpuPreferences registry location. The original
//! REG_SZ value (or absence of a value) is backed up locally before changing anything.
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{fs, path::{Path, PathBuf}, process::Command};

const REGISTRY_KEY: &str = r"HKCU\Software\Microsoft\DirectX\UserGpuPreferences";
const HIGH_PERFORMANCE: &str = "GpuPreference=2;";
const MAX_PATH_BYTES: usize = 4096;
const MAX_BACKUP_BYTES: usize = 64 * 1024;

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct GameGpuStatus {
    pub executable: String,
    pub preference: Option<String>,
    pub high_performance: bool,
    pub backed_up: bool,
}

#[derive(Debug, Serialize, Deserialize)]
struct Backup {
    executable: String,
    reg_type: Option<String>,
    data: Option<String>,
}

fn validate_executable_path(input: &str) -> Result<String, String> {
    if input.is_empty() || input.len() > MAX_PATH_BYTES || input.trim() != input
        || input.chars().any(char::is_control) {
        return Err("Choose a valid Windows game executable path.".into());
    }
    let path = Path::new(input);
    if !path.is_absolute() || !path.extension().is_some_and(|ext| ext.to_string_lossy().eq_ignore_ascii_case("exe")) {
        return Err("Choose an existing .exe file using its full path.".into());
    }
    if !path.is_file() {
        return Err("That executable could not be found. Scan the game library again and choose an installed game.".into());
    }
    let canonical = path.canonicalize().map_err(|e| format!("Couldn't verify the game executable: {e}"))?;
    let value = normalized_path(&canonical);
    if value.len() > MAX_PATH_BYTES || !value.to_ascii_lowercase().ends_with(".exe") {
        return Err("The selected executable path is not supported.".into());
    }
    Ok(value)
}

fn normalized_path(path: &Path) -> String {
    let value = path.to_string_lossy().into_owned();
    #[cfg(windows)]
    {
        if let Some(rest) = value.strip_prefix(r"\\?\UNC\") {
            return format!(r"\\{rest}");
        }
        if let Some(rest) = value.strip_prefix(r"\\?\") {
            return rest.to_string();
        }
    }
    value
}

pub fn validate_game_executable(input: &str, install_directory: &str) -> Result<String, String> {
    let executable = validate_executable_path(input)?;
    let root = Path::new(install_directory).canonicalize()
        .map_err(|e| format!("Couldn't verify the game's install folder: {e}"))?;
    if !root.is_dir() || !Path::new(&executable).starts_with(Path::new(&normalized_path(&root))) {
        return Err("Choose an .exe located inside this game's install folder.".into());
    }
    Ok(executable)
}

fn backup_path(directory: &Path, executable: &str) -> PathBuf {
    let digest = Sha256::digest(executable.to_lowercase().as_bytes());
    let name = digest.iter().map(|byte| format!("{byte:02x}")).collect::<String>();
    directory.join(format!("{name}.json"))
}

fn parse_registry_value(output: &str, executable: &str) -> Result<Option<(String, String)>, String> {
    for line in output.lines() {
        let line = line.trim_start();
        let Some(rest) = line.strip_prefix(executable) else { continue };
        let rest = rest.trim_start();
        let Some((kind, data)) = rest.split_once("REG_SZ") else {
            return Err("Windows returned an unsupported graphics preference value type.".into());
        };
        if !kind.trim().is_empty() {
            return Err("Windows returned an unreadable graphics preference value.".into());
        }
        let data = data.trim_start().trim_end_matches('\r').trim_end().to_string();
        if data.len() > 4096 || data.chars().any(char::is_control) {
            return Err("The existing graphics preference value is too large or invalid.".into());
        }
        return Ok(Some(("REG_SZ".into(), data)));
    }
    Ok(None)
}

fn system_registry_executable() -> Result<PathBuf, String> {
    let root = std::env::var_os("WINDIR")
        .or_else(|| std::env::var_os("SystemRoot"))
        .ok_or("Windows system directory could not be located.")?;
    let executable = PathBuf::from(root).join("System32").join("reg.exe");
    if !executable.is_file() {
        return Err("Windows Registry helper was not found in System32.".into());
    }
    Ok(executable)
}

fn registry_read(executable: &str) -> Result<Option<(String, String)>, String> {
    if !cfg!(windows) {
        return Err("Per-game graphics preferences are available on Windows only.".into());
    }
    let output = Command::new(system_registry_executable()?)
        .args(["query", REGISTRY_KEY, "/v", executable])
        .output()
        .map_err(|e| format!("Couldn't read the Windows graphics preference: {e}"))?;
    if !output.status.success() {
        let message = format!("{} {}", String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr)).to_lowercase();
        if message.contains("unable to find") || message.contains("cannot find") {
            return Ok(None);
        }
        return Err("Couldn't safely read the current Windows graphics preference. No changes were made.".into());
    }
    parse_registry_value(&String::from_utf8_lossy(&output.stdout), executable)
}

fn registry_write(executable: &str, data: &str) -> Result<(), String> {
    let output = Command::new(system_registry_executable()?)
        .args(["add", REGISTRY_KEY, "/v", executable, "/t", "REG_SZ", "/d", data, "/f"])
        .output()
        .map_err(|e| format!("Couldn't update the Windows graphics preference: {e}"))?;
    if !output.status.success() {
        return Err("Windows rejected the per-game graphics preference change.".into());
    }
    Ok(())
}

fn registry_delete(executable: &str) -> Result<(), String> {
    let output = Command::new(system_registry_executable()?)
        .args(["delete", REGISTRY_KEY, "/v", executable, "/f"])
        .output()
        .map_err(|e| format!("Couldn't restore the Windows graphics preference: {e}"))?;
    if output.status.success() {
        return Ok(());
    }
    let message = format!("{} {}", String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr)).to_lowercase();
    if message.contains("unable to find") || message.contains("cannot find") {
        Ok(())
    } else {
        Err("Windows couldn't restore the original graphics preference.".into())
    }
}

fn read_backup(path: &Path) -> Result<Backup, String> {
    use std::io::Read;
    let file = fs::File::open(path).map_err(|_| "No saved per-game graphics restore point was found.".to_string())?;
    let mut bytes = Vec::with_capacity(1024);
    file.take((MAX_BACKUP_BYTES + 1) as u64).read_to_end(&mut bytes)
        .map_err(|_| "Couldn't read the saved graphics restore point.".to_string())?;
    if bytes.len() > MAX_BACKUP_BYTES {
        return Err("The saved graphics restore point is too large and was not used.".into());
    }
    serde_json::from_slice(&bytes).map_err(|_| "The saved graphics restore point is damaged.".into())
}

fn validate_backup(backup: &Backup, executable: &str) -> Result<(), String> {
    if !backup.executable.eq_ignore_ascii_case(executable) {
        return Err("The saved graphics restore point belongs to a different executable. No changes were made.".into());
    }
    match (&backup.reg_type, &backup.data) {
        (Some(kind), Some(data)) if kind == "REG_SZ" && data.len() <= 4096 && !data.chars().any(char::is_control) => Ok(()),
        (None, None) => Ok(()),
        _ => Err("The saved graphics restore point contains an invalid registry value.".into()),
    }
}

fn save_backup(path: &Path, executable: &str, current: Option<(String, String)>) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| format!("Couldn't create the local restore folder: {e}"))?;
    }
    let (reg_type, data) = current.map(|(kind, value)| (Some(kind), Some(value))).unwrap_or((None, None));
    let backup = Backup { executable: executable.into(), reg_type, data };
    let bytes = serde_json::to_vec(&backup).map_err(|e| e.to_string())?;
    if bytes.len() > MAX_BACKUP_BYTES {
        return Err("The graphics restore point is too large to save.".into());
    }
    let temporary = path.with_extension("tmp");
    fs::write(&temporary, bytes).map_err(|e| format!("Couldn't save the graphics restore point: {e}"))?;
    fs::rename(&temporary, path).map_err(|e| format!("Couldn't finalize the graphics restore point: {e}"))
}

fn verify_backup_value(executable: &str, backup: &Backup) -> Result<(), String> {
    let current = registry_read(executable)?;
    let matches = match (&backup.reg_type, &backup.data, current) {
        (Some(expected_kind), Some(expected), Some((kind, actual))) => {
            expected_kind == "REG_SZ" && kind == "REG_SZ" && actual == expected.as_str()
        }
        (None, None, None) => true,
        _ => false,
    };
    if matches {
        Ok(())
    } else {
        Err("Windows did not confirm the original graphics preference.".into())
    }
}

fn restore_from_backup(executable: &str, path: &Path) -> Result<(), String> {
    let backup = read_backup(path)?;
    validate_backup(&backup, executable)?;
    restore_value(executable, &backup)?;
    verify_backup_value(executable, &backup)
}

fn restore_value(executable: &str, backup: &Backup) -> Result<(), String> {
    match (&backup.reg_type, &backup.data) {
        (Some(_), Some(data)) => registry_write(executable, data),
        (None, None) => registry_delete(executable),
        _ => Err("The saved graphics restore point is invalid.".into()),
    }
}

pub fn status(input: &str, install_directory: &str, directory: &Path) -> Result<GameGpuStatus, String> {
    if !cfg!(windows) {
        return Err("Per-game graphics preferences are available on Windows only.".into());
    }
    let executable = validate_game_executable(input, install_directory)?;
    let current = registry_read(&executable)?;
    let path = backup_path(directory, &executable);
    let backed_up = if path.exists() {
        let backup = read_backup(&path)?;
        validate_backup(&backup, &executable)?;
        true
    } else {
        false
    };
    Ok(GameGpuStatus {
        executable,
        high_performance: current.as_ref().is_some_and(|(_, value)| value == HIGH_PERFORMANCE),
        preference: current.map(|(_, value)| value),
        backed_up,
    })
}

pub fn set_high_performance(input: &str, install_directory: &str, directory: &Path) -> Result<GameGpuStatus, String> {
    if !cfg!(windows) {
        return Err("Per-game graphics preferences are available on Windows only.".into());
    }
    let executable = validate_game_executable(input, install_directory)?;
    let path = backup_path(directory, &executable);
    let current = registry_read(&executable)?;
    if path.exists() {
        let backup = read_backup(&path)?;
        validate_backup(&backup, &executable)?;
    } else if current.as_ref().is_none_or(|(_, value)| value != HIGH_PERFORMANCE) {
        save_backup(&path, &executable, current.clone())?;
    }
    if current.as_ref().is_some_and(|(_, value)| value == HIGH_PERFORMANCE) {
        return status(&executable, install_directory, directory);
    }
    if let Err(write_error) = registry_write(&executable, HIGH_PERFORMANCE) {
        let rollback = if path.exists() { restore_from_backup(&executable, &path) } else { Ok(()) };
        return match rollback {
            Ok(()) => Err(format!("Windows rejected the high-performance GPU preference ({write_error}). The previous setting was restored and verified.")),
            Err(restore_error) => Err(format!("Windows rejected the high-performance GPU preference ({write_error}) and automatic restore failed: {restore_error}. Use Restore original preference.")),
        };
    }
    let verified = registry_read(&executable);
    if verified.as_ref().is_ok_and(|value| value.as_ref().is_some_and(|(_, value)| value == HIGH_PERFORMANCE)) {
        return status(&executable, install_directory, directory);
    }
    let verification_error = verified.err().unwrap_or_else(|| "Windows returned a different graphics preference.".into());
    let rollback = if path.exists() {
        restore_from_backup(&executable, &path)
    } else {
        Ok(())
    };
    match rollback {
        Ok(()) => Err(format!("Windows did not confirm the high-performance GPU preference ({verification_error}). The previous setting was restored.")),
        Err(error) => Err(format!("Windows did not confirm the high-performance GPU preference ({verification_error}) and automatic restore failed: {error}. Use Restore original preference.")),
    }
}

pub fn restore(input: &str, install_directory: &str, directory: &Path) -> Result<GameGpuStatus, String> {
    if !cfg!(windows) {
        return Err("Per-game graphics preferences are available on Windows only.".into());
    }
    let executable = validate_game_executable(input, install_directory)?;
    let path = backup_path(directory, &executable);
    restore_from_backup(&executable, &path)
        .map_err(|error| format!("{error} The restore point was kept."))?;
    fs::remove_file(&path).map_err(|e| format!("Restored the original preference, but couldn't remove its restore point: {e}"))?;
    status(&executable, install_directory, directory)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_registry_values_with_paths_containing_spaces() {
        let exe = r"C:\Program Files\Epic Games\Fortnite\FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe";
        let output = format!("{exe}    REG_SZ    GpuPreference=2;\r\n");
        assert_eq!(parse_registry_value(&output, exe).unwrap(), Some(("REG_SZ".into(), HIGH_PERFORMANCE.into())));
    }

    #[test]
    fn missing_registry_value_is_reported_as_none() {
        assert_eq!(parse_registry_value("HKEY_CURRENT_USER\\Software\\Example\r\n", r"C:\Game.exe").unwrap(), None);
    }

    #[test]
    fn rejects_unsupported_registry_types() {
        let exe = r"C:\Game.exe";
        assert!(parse_registry_value(&format!("{exe}    REG_DWORD    0x2"), exe).is_err());
    }

    #[test]
    fn backup_validation_requires_exact_executable_and_valid_value_pair() {
        let valid = Backup { executable: r"C:\Game.exe".into(), reg_type: Some("REG_SZ".into()), data: Some("GpuPreference=1;".into()) };
        assert!(validate_backup(&valid, r"C:\Game.exe").is_ok());
        assert!(validate_backup(&valid, r"C:\Other.exe").is_err());
        let malformed = Backup { executable: r"C:\Game.exe".into(), reg_type: Some("REG_DWORD".into()), data: Some("2".into()) };
        assert!(validate_backup(&malformed, r"C:\Game.exe").is_err());
        let incomplete = Backup { executable: r"C:\Game.exe".into(), reg_type: None, data: Some("x".into()) };
        assert!(validate_backup(&incomplete, r"C:\Game.exe").is_err());
    }

    #[test]
    fn executable_paths_must_be_existing_absolute_exe_files() {
        let path = std::env::temp_dir().join(format!("lio-hub-gpu-test-{}.exe", std::process::id()));
        fs::write(&path, b"test executable placeholder").unwrap();
        let selected = validate_executable_path(&path.to_string_lossy()).unwrap();
        assert!(selected.to_ascii_lowercase().ends_with(".exe"));
        assert!(validate_executable_path("relative\\Game.exe").is_err());
        assert!(validate_executable_path("C:\\missing\\Game.exe").is_err());
        let wrong_extension = std::env::temp_dir().join(format!("lio-hub-gpu-test-{}.txt", std::process::id()));
        fs::write(&wrong_extension, b"not an exe").unwrap();
        assert!(validate_executable_path(&wrong_extension.to_string_lossy()).is_err());
        let _ = fs::remove_file(path);
        let _ = fs::remove_file(wrong_extension);
    }

    #[test]
    fn manually_selected_executable_must_be_inside_the_game_folder() {
        let root = std::env::temp_dir().join(format!("lio-hub-game-root-{}", std::process::id()));
        let outside = std::env::temp_dir().join(format!("lio-hub-game-outside-{}.exe", std::process::id()));
        fs::create_dir_all(&root).unwrap();
        let inside = root.join("Game.exe");
        fs::write(&inside, b"game executable placeholder").unwrap();
        fs::write(&outside, b"outside executable placeholder").unwrap();
        assert!(validate_game_executable(&inside.to_string_lossy(), &root.to_string_lossy()).is_ok());
        assert!(validate_game_executable(&outside.to_string_lossy(), &root.to_string_lossy()).is_err());
        let _ = fs::remove_file(inside);
        let _ = fs::remove_file(outside);
        let _ = fs::remove_dir(root);
    }

    #[test]
    fn registry_backup_path_is_stable_and_does_not_expose_game_name() {
        let a = backup_path(Path::new("restore"), r"C:\Games\Game.exe");
        let b = backup_path(Path::new("restore"), r"c:\games\game.EXE");
        assert_eq!(a, b);
        assert!(a.file_name().unwrap().to_string_lossy().ends_with(".json"));
        assert!(!a.to_string_lossy().contains("Game.exe"));
    }
}
