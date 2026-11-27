//! Lio Tweaks engine integration (Windows only).
//!
//! The engine (LioEngine.ps1) is NOT shipped with Lio Hub. The interface downloads the user's
//! own pack from the Lio Tweaks download server (which checks ownership), then `install` keeps
//! only the engine file and accepts it only if its fingerprint matches a tested release.
//! `run` starts the hub's bridge script, which loads that engine and answers in JSON.

use serde::Serialize;
use sha2::{Digest, Sha256};
use std::io::Read;
use std::path::Path;
#[cfg(any(windows, test))]
use std::path::PathBuf;

pub const BRIDGE: &str = include_str!("../engine/lio-engine-bridge.ps1");
const HASHES: &str = include_str!("../engine/engine-hashes.json");
pub const MAX_ZIP: usize = 8 * 1024 * 1024;
const MAX_ENGINE: u64 = 2 * 1024 * 1024;
const MAX_RESULT: u64 = 1024 * 1024;
#[cfg(any(windows, test))]
static RESULT_SEQUENCE: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
#[cfg(windows)]
static ENGINE_RUN_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

#[cfg(any(windows, test))]
fn result_path(dir: &Path, action: &str) -> PathBuf {
    let sequence = RESULT_SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
    dir.join(format!("result-{action}-{}-{sequence}.json", std::process::id()))
}


#[derive(Serialize, Debug, PartialEq)]
pub struct EngineStatus {
    pub windows_only: bool,
    pub supported: bool,
    pub installed: bool,
    pub version: String,
}

pub fn accepted_hashes() -> Vec<String> {
    let v: serde_json::Value = serde_json::from_str(HASHES).expect("engine-hashes.json is valid");
    v["sha256"].as_array().map(|a| a.iter().filter_map(|x| x.as_str().map(str::to_string)).collect()).unwrap_or_default()
}
pub fn engine_version() -> String {
    let v: serde_json::Value = serde_json::from_str(HASHES).expect("engine-hashes.json is valid");
    v["version"].as_str().unwrap_or("").to_string()
}

pub fn sha256_hex(bytes: &[u8]) -> String {
    Sha256::digest(bytes).iter().map(|b| format!("{b:02x}")).collect()
}

/// Finds app/LioEngine.ps1 inside a pack zip, checks its fingerprint and returns its bytes.
pub fn extract_engine(zip_bytes: &[u8]) -> Result<Vec<u8>, String> {
    if zip_bytes.len() > MAX_ZIP {
        return Err("That download is too large to be a Lio Tweaks pack.".into());
    }
    let mut archive = zip::ZipArchive::new(std::io::Cursor::new(zip_bytes)).map_err(|_| "That download isn't a valid Lio Tweaks pack.".to_string())?;
    let mut found: Option<Vec<u8>> = None;
    for i in 0..archive.len() {
        let mut f = archive.by_index(i).map_err(|_| "That download isn't a valid Lio Tweaks pack.".to_string())?;
        // Only ever read entries by their exact expected name; nothing is written from the archive's paths.
        let name = match f.name() { Ok(n) => n.replace('\\', "/"), Err(_) => continue };
        let parts: Vec<&str> = name.split('/').collect();
        let is_engine = parts.len() == 3 && parts[1] == "app" && parts[2] == "LioEngine.ps1" && !parts[0].is_empty() && parts[0] != ".." && parts[0] != ".";
        if !is_engine {
            continue;
        }
        if found.is_some() {
            return Err("That download has more than one engine file.".into());
        }
        if f.size() > MAX_ENGINE {
            return Err("The engine file in that download is too large.".into());
        }
        let mut buf = Vec::new();
        f.by_ref().take(MAX_ENGINE + 1).read_to_end(&mut buf).map_err(|_| "Couldn't read the engine file.".to_string())?;
        found = Some(buf);
    }
    let engine = found.ok_or_else(|| "That download doesn't contain the Lio Tweaks engine.".to_string())?;
    let hash = sha256_hex(&engine);
    if !accepted_hashes().contains(&hash) {
        return Err("The engine's fingerprint doesn't match a tested Lio Tweaks release, so it wasn't installed.".into());
    }
    Ok(engine)
}

pub fn install_to(dir: &Path, zip_bytes: &[u8]) -> Result<EngineStatus, String> {
    let engine = extract_engine(zip_bytes)?;
    std::fs::create_dir_all(dir).map_err(|e| format!("Couldn't create the engine folder: {e}"))?;
    std::fs::write(dir.join("LioEngine.ps1"), &engine).map_err(|e| format!("Couldn't save the engine: {e}"))?;
    Ok(status_of(dir))
}

/// Installed = the engine file is present AND still matches a tested fingerprint.
/// Reads the engine's JSON response with a hard byte limit before parsing it.
#[cfg(any(windows, test))]
fn read_result_file(path: &Path, expected_action: &str) -> Result<serde_json::Value, String> {
    let result = std::fs::File::open(path)
        .map_err(|_| "The engine didn't return a result. Nothing may have been changed - scan again to check.".to_string())
        .and_then(|file| read_result_reader(file, expected_action));
    // Remove the per-run response even when opening or parsing it fails.
    let _ = std::fs::remove_file(path);
    result
}

fn read_result_reader<R: Read>(reader: R, expected_action: &str) -> Result<serde_json::Value, String> {
    let mut bytes = Vec::with_capacity(MAX_RESULT as usize + 1);
    reader.take(MAX_RESULT + 1).read_to_end(&mut bytes)
        .map_err(|_| "Couldn't read the engine result.".to_string())?;
    if bytes.len() as u64 > MAX_RESULT {
        return Err("The engine result is too large to read safely.".into());
    }
    let text = std::str::from_utf8(&bytes)
        .map_err(|_| "The engine returned text that isn't valid UTF-8.".to_string())?;
    let value: serde_json::Value = serde_json::from_str(text.trim_start_matches('\u{feff}'))
        .map_err(|_| "The engine returned an unreadable result.".to_string())?;
    let object = value.as_object().ok_or_else(|| "The engine returned an invalid result shape.".to_string())?;
    if !object.get("ok").is_some_and(serde_json::Value::is_boolean)
        || object.get("action").and_then(serde_json::Value::as_str) != Some(expected_action) {
        return Err("The engine returned an incomplete or mismatched result.".into());
    }
    Ok(value)
}

pub fn status_of(dir: &Path) -> EngineStatus {
    // The engine file is normally tiny, but the app-local folder is writable by
    // the current user. Bound the read even if that file was replaced or grew.
    let installed = std::fs::File::open(dir.join("LioEngine.ps1"))
        .ok()
        .and_then(|file| {
            let mut bytes = Vec::with_capacity(MAX_ENGINE as usize + 1);
            file.take(MAX_ENGINE + 1).read_to_end(&mut bytes).ok()?;
            if bytes.len() as u64 > MAX_ENGINE { return None; }
            Some(accepted_hashes().contains(&sha256_hex(&bytes)))
        })
        .unwrap_or(false);
    EngineStatus { windows_only: true, supported: cfg!(windows), installed, version: engine_version() }
}

pub fn remove_from(dir: &Path) -> Result<(), String> {
    for f in ["LioEngine.ps1", "lio-engine-bridge.ps1"] {
        let p = dir.join(f);
        if p.exists() {
            std::fs::remove_file(&p).map_err(|e| format!("Couldn't remove {f}: {e}"))?;
        }
    }
    Ok(())
}

#[derive(Debug, Clone, PartialEq)]
pub struct RunRequest {
    pub action: String,
    pub packs: Vec<String>,
    pub ids: Vec<String>,
    pub fortnite: String,
}

/// Every value that reaches PowerShell is checked here first (fixed words or [a-z0-9-] ids only).
pub fn validate(action: &str, packs: &[String], ids: &[String], fortnite: &str) -> Result<RunRequest, String> {
    if !matches!(action, "health" | "scan" | "apply" | "undo") {
        return Err("Unknown engine action.".into());
    }
    if packs.len() > 3 || packs.iter().any(|p| !matches!(p.as_str(), "fps" | "input" | "network")) {
        return Err("Unknown pack.".into());
    }
    if ids.len() > 60 || ids.iter().any(|i| i.is_empty() || i.len() > 40 || !i.chars().all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')) {
        return Err("Unknown change id.".into());
    }
    if !matches!(fortnite, "" | "keep" | "smooth" | "maxfps") {
        return Err("Unknown Fortnite option.".into());
    }
    if matches!(action, "scan" | "apply") && packs.is_empty() {
        return Err("You don't own a Lio Tweaks pack that includes these changes.".into());
    }
    if action == "apply" && ids.is_empty() {
        return Err("Choose at least one change.".into());
    }
    Ok(RunRequest { action: action.into(), packs: packs.to_vec(), ids: ids.to_vec(), fortnite: fortnite.into() })
}

pub fn needs_admin(action: &str) -> bool {
    matches!(action, "apply" | "undo")
}

fn validate_request(req: &RunRequest) -> Result<RunRequest, String> {
    validate(&req.action, &req.packs, &req.ids, &req.fortnite)
}

/// Arguments for powershell.exe -File <bridge> ...
pub fn bridge_args(req: &RunRequest, dir: &Path, out: &Path) -> Vec<String> {
    vec![
        "-Action".into(), req.action.clone(),
        "-EngineDir".into(), dir.display().to_string(),
        "-OutFile".into(), out.display().to_string(),
        "-Packs".into(), req.packs.join(","),
        "-Ids".into(), req.ids.join(","),
        "-Fortnite".into(), req.fortnite.clone(),
    ]
}

#[cfg(windows)]
pub fn run_in(dir: &Path, req: &RunRequest) -> Result<serde_json::Value, String> {
    // Keep this boundary safe even if a future native caller skips the Tauri
    // command's validation step and constructs RunRequest directly.
    let req = validate_request(req)?;

    // The bridge file and machine-level changes are shared across invocations.
    // Serialize runs so concurrent UI requests cannot overwrite the bridge or
    // apply conflicting optimizer actions at the same time.
    let _run_guard = ENGINE_RUN_LOCK.lock()
        .map_err(|_| "The optimizer is busy because a previous run ended unexpectedly. Restart Lio Hub and try again.".to_string())?;
    use std::os::windows::process::CommandExt;
    use std::process::Command;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;

    if !status_of(dir).installed {
        return Err("The Lio Tweaks engine isn't installed (or failed its fingerprint check). Install it again.".into());
    }
    let bridge = dir.join("lio-engine-bridge.ps1");
    // Always rewrite the bridge from the copy inside Lio Hub, so an edited file is never run
    let mut bom = vec![0xEF, 0xBB, 0xBF];
    bom.extend_from_slice(BRIDGE.replace("\r\n", "\n").replace('\n', "\r\n").as_bytes());
    std::fs::write(&bridge, bom).map_err(|e| format!("Couldn't prepare the engine: {e}"))?;
    let out = result_path(dir, &req.action);
    let _ = std::fs::remove_file(&out);
    let args = bridge_args(&req, dir, &out);

    let status = if needs_admin(&req.action) {
        // Windows shows its permission prompt; nothing changes if the user says No
        let quoted: Vec<String> = std::iter::once(bridge.display().to_string()).chain(args.iter().cloned())
            .map(|a| format!("'\"{}\"'", a.replace('\'', "''").replace('"', ""))).collect();
        let script = format!(
            "$ErrorActionPreference='Stop'; try {{ $p = Start-Process -FilePath powershell.exe -Verb RunAs -Wait -PassThru -WindowStyle Hidden -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-File',{}); exit $p.ExitCode }} catch {{ exit 1223 }}",
            quoted.join(",")
        );
        Command::new("powershell.exe").args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-Command", &script]).creation_flags(CREATE_NO_WINDOW).status()
    } else {
        Command::new("powershell.exe").args(["-NoProfile", "-ExecutionPolicy", "Bypass", "-File"]).arg(&bridge).args(&args).creation_flags(CREATE_NO_WINDOW).status()
    };
    let status = match status {
        Ok(status) => status,
        Err(error) => {
            let _ = std::fs::remove_file(&out);
            return Err(format!("Couldn't start Windows PowerShell: {error}"));
        }
    };

    if status.code() == Some(1223) {
        let _ = std::fs::remove_file(&out);
        return Err("Windows permission was not given, so nothing was changed.".into());
    }

    if !status.success() {
        let _ = std::fs::remove_file(&out);
        return Err(format!(
            "Windows PowerShell stopped with exit code {} before returning a result.",
            status.code().map_or_else(|| "unknown".to_string(), |code| code.to_string())
        ));
    }
    read_result_file(&out, &req.action)
}

#[cfg(not(windows))]
pub fn run_in(_dir: &Path, _req: &RunRequest) -> Result<serde_json::Value, String> {
    Err("The Lio Tweaks Optimizer works on Windows only.".into())
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn pack_zip(entries: &[(&str, &[u8])]) -> Vec<u8> {
        let mut w = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
        for (name, data) in entries {
            w.start_file(*name, zip::write::SimpleFileOptions::default()).unwrap();
            w.write_all(data).unwrap();
        }
        w.finish().unwrap().into_inner()
    }
    fn real_pack() -> Vec<u8> {
        std::fs::read(concat!(env!("CARGO_MANIFEST_DIR"), "/../../packs-src/dist/Lio-FPS-Boost.zip")).expect("packs-src/dist/Lio-FPS-Boost.zip")
    }
    fn tmp(name: &str) -> PathBuf {
        let d = std::env::temp_dir().join(format!("lio-hub-test-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&d);
        d
    }

    #[test]
    fn installs_the_engine_from_a_real_pack() {
        let d = tmp("real");
        let st = install_to(&d, &real_pack()).expect("real pack installs");
        assert!(st.installed);
        assert_eq!(st.version, "2.1.0");
        assert!(d.join("LioEngine.ps1").exists());
        assert_eq!(std::fs::read_dir(&d).unwrap().count(), 1, "only the engine file is written");
        remove_from(&d).unwrap();
        assert!(!status_of(&d).installed);
    }
    #[test]
    fn every_real_pack_has_a_tested_engine() {
        for p in ["Lio-FPS-Boost", "Lio-Ping-Reducer", "Lio-Ultimate-Tweaks", "Lio-Tweaks-Input-Delay-Pack"] {
            let z = std::fs::read(format!("{}/../../packs-src/dist/{p}.zip", env!("CARGO_MANIFEST_DIR"))).unwrap();
            assert!(extract_engine(&z).is_ok(), "{p}");
        }
    }
    #[test]
    fn refuses_a_changed_engine() {
        let z = pack_zip(&[("Lio FPS Boost/app/LioEngine.ps1", b"Write-Host 'not the real engine'")]);
        assert!(extract_engine(&z).unwrap_err().contains("fingerprint"));
        let d = tmp("tampered");
        assert!(install_to(&d, &z).is_err());
        assert!(!d.join("LioEngine.ps1").exists(), "nothing written for a bad engine");
    }
    #[test]
    fn edited_engine_on_disk_counts_as_not_installed() {
        let d = tmp("edited");
        install_to(&d, &real_pack()).unwrap();
        std::fs::write(d.join("LioEngine.ps1"), b"changed").unwrap();
        assert!(!status_of(&d).installed);
        let _ = std::fs::remove_dir_all(&d);
    }
    #[test]
    fn oversized_engine_on_disk_is_not_loaded_or_trusted() {
        let d = tmp("oversized");
        std::fs::create_dir_all(&d).unwrap();
        std::fs::write(d.join("LioEngine.ps1"), vec![0u8; MAX_ENGINE as usize + 1]).unwrap();
        assert!(!status_of(&d).installed);
        let _ = std::fs::remove_dir_all(&d);
    }
    #[test]
    fn parallel_engine_runs_get_distinct_result_files() {
        let dir = Path::new("test-engine-dir");
        let first = result_path(dir, "scan");
        let second = result_path(dir, "scan");
        assert_ne!(first, second);
        assert!(first.file_name().unwrap().to_string_lossy().starts_with("result-scan-"));
    }

    #[test]
    fn engine_result_file_is_removed_after_success_and_parse_failure() {
        let good_dir = tmp("result-good");
        std::fs::create_dir_all(&good_dir).unwrap();
        let good = good_dir.join("result.json");
        std::fs::write(&good, br#"{"ok":true,"action":"health"}"#).unwrap();
        assert!(read_result_file(&good, "health").is_ok());
        assert!(!good.exists(), "successful result files are removed");

        let bad_dir = tmp("result-bad");
        std::fs::create_dir_all(&bad_dir).unwrap();
        let bad = bad_dir.join("result.json");
        std::fs::write(&bad, b"not json").unwrap();
        assert!(read_result_file(&bad, "health").is_err());
        assert!(!bad.exists(), "invalid result files are removed");
        let _ = std::fs::remove_dir_all(good_dir);
        let _ = std::fs::remove_dir_all(bad_dir);
    }

    #[test]
    fn missing_engine_result_returns_error() {
        let dir = tmp("result-missing");
        std::fs::create_dir_all(&dir).unwrap();
        assert!(read_result_file(&dir.join("missing.json"), "health").unwrap_err().contains("didn't return"));
        let _ = std::fs::remove_dir_all(dir);
    }

    #[test]
    fn engine_result_reader_accepts_valid_json_and_utf8_bom() {
        let result = read_result_reader(std::io::Cursor::new(b"\xEF\xBB\xBF{\"ok\":true,\"action\":\"health\"}"), "health")
            .expect("valid JSON response");
        assert_eq!(result["ok"], true);
    }
    #[test]
    fn engine_result_reader_requires_a_complete_result_object() {
        assert!(read_result_reader(std::io::Cursor::new(b"null"), "health").unwrap_err().contains("shape"));
        assert!(read_result_reader(std::io::Cursor::new(b"{}"), "health").unwrap_err().contains("incomplete"));
        assert!(read_result_reader(std::io::Cursor::new(b"{\"ok\":true,\"action\":\"health\"}"), "health").is_ok());
        assert!(read_result_reader(std::io::Cursor::new(b"{\"ok\":true,\"action\":\"scan\"}"), "health").unwrap_err().contains("mismatched"));
    }
    #[test]
    fn engine_result_reader_rejects_invalid_utf8_json_and_oversize() {
        assert!(read_result_reader(std::io::Cursor::new(vec![0xff]), "health").unwrap_err().contains("UTF-8"));
        assert!(read_result_reader(std::io::Cursor::new(b"not json"), "health").unwrap_err().contains("unreadable"));
        assert!(read_result_reader(std::io::Cursor::new(vec![b' '; MAX_RESULT as usize + 1]), "health").unwrap_err().contains("too large"));
    }
    #[test]
    fn ignores_paths_that_try_to_escape() {
        let real = extract_engine(&real_pack()).unwrap();
        for evil in ["../app/LioEngine.ps1", "a/b/app/LioEngine.ps1", "app/LioEngine.ps1", "../../app/LioEngine.ps1", "./app/LioEngine.ps1"] {
            let z = pack_zip(&[(evil, &real)]);
            assert!(extract_engine(&z).is_err(), "{evil}");
        }
    }
    #[test]
    fn refuses_junk_duplicates_and_oversize() {
        assert!(extract_engine(b"not a zip").is_err());
        assert!(extract_engine(&pack_zip(&[("x/readme.txt", b"hi")])).unwrap_err().contains("doesn't contain"));
        let real = extract_engine(&real_pack()).unwrap();
        assert!(extract_engine(&pack_zip(&[("a/app/LioEngine.ps1", &real), ("b/app/LioEngine.ps1", &real)])).unwrap_err().contains("more than one"));
        assert!(extract_engine(&vec![0u8; MAX_ZIP + 1]).unwrap_err().contains("too large"));
    }
    #[test]
    fn validates_everything_sent_to_powershell() {
        let s = |v: &[&str]| v.iter().map(|x| x.to_string()).collect::<Vec<_>>();
        assert!(validate("scan", &s(&["fps"]), &[], "").is_ok());
        assert!(validate("apply", &s(&["fps", "network"]), &s(&["game-mode", "power-plan"]), "smooth").is_ok());
        assert!(validate("undo", &[], &[], "").is_ok());
        assert!(validate("health", &[], &[], "").is_ok());
        assert!(validate("format-c", &[], &[], "").is_err());
        assert!(validate("scan", &[], &[], "").is_err(), "scan needs an owned pack");
        assert!(validate("scan", &s(&["ultimate"]), &[], "").is_err());
        assert!(validate("apply", &s(&["fps"]), &[], "").is_err(), "apply needs ids");
        for bad in ["Game-Mode", "a;b", "a b", "x'y", "$(calc)", "", "a\"b", "../x"] {
            assert!(validate("apply", &s(&["fps"]), &s(&[bad]), "").is_err(), "{bad}");
        }
        assert!(validate("apply", &s(&["fps"]), &s(&["game-mode"]), "ultra").is_err());
        assert!(needs_admin("apply") && needs_admin("undo") && !needs_admin("scan") && !needs_admin("health"));
    }
    #[test]
    fn execution_boundary_revalidates_manually_constructed_requests() {
        let valid = RunRequest {
            action: "health".into(),
            packs: vec![],
            ids: vec![],
            fortnite: "".into(),
        };
        assert!(validate_request(&valid).is_ok());

        let invalid_requests = [
            RunRequest {
                action: "scan; remove-item *".into(),
                packs: vec!["fps".into()],
                ids: vec![],
                fortnite: "".into(),
            },
            RunRequest {
                action: "scan".into(),
                packs: vec!["unowned-pack".into()],
                ids: vec![],
                fortnite: "".into(),
            },
            RunRequest {
                action: "apply".into(),
                packs: vec!["fps".into()],
                ids: vec!["$(malicious)".into()],
                fortnite: "".into(),
            },
            RunRequest {
                action: "health".into(),
                packs: vec![],
                ids: vec![],
                fortnite: "unrecognized-preset".into(),
            },
        ];
        for request in invalid_requests {
            assert!(validate_request(&request).is_err(), "rejected invalid request: {request:?}");
        }
    }

    #[test]
    fn bridge_args_are_separate_values() {
        let r = validate("apply", &["fps".into()], &["game-mode".into(), "game-dvr".into()], "keep").unwrap();
        let a = bridge_args(&r, Path::new("C:/x"), Path::new("C:/x/out.json"));
        assert_eq!(a[0..2], ["-Action".to_string(), "apply".into()]);
        assert!(a.contains(&"game-mode,game-dvr".to_string()));
        assert!(a.contains(&"keep".to_string()));
    }
    #[cfg(not(windows))]
    #[test]
    fn non_windows_says_windows_only() {
        let r = validate("health", &[], &[], "").unwrap();
        assert!(run_in(Path::new("/tmp"), &r).unwrap_err().contains("Windows only"));
        assert!(!status_of(Path::new("/nonexistent")).supported);
    }
}
