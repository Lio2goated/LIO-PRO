//! Lio Hub - native shell.
//!
//! Native commands:
//!   * `app_info`      - name, version and which platform the hub is running on
//!   * `open_lio_link` - opens a Lio Tweaks web page in the user's browser (Lio Tweaks sites only)
//!   * `pc_analysis`   - basic, read-only PC readings (analyzer.rs)
//!   * `engine_*`      - the Lio Tweaks Optimizer engine, Windows only (engine.rs)
//!   * `macro_*_file`  - Macro Studio export / import through Save and Open dialogs (macros.rs)
//!
//! Each area lives in its own module, so later phases (macro engine, devices) add modules.

use serde::Serialize;

pub mod analyzer;
pub mod engine;
pub mod games;
pub mod links;
pub mod macros;
pub mod network;
pub mod optimization;
pub mod platform;

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct AppInfo {
    pub name: String,
    pub version: String,
    /// "windows" | "macos" | "linux" | "ios" | "android"
    pub os: String,
    pub arch: String,
    /// true when this platform is one Lio Hub is built for (Windows, macOS, iOS, Android)
    pub supported: bool,
    pub debug: bool,
}

pub fn app_info_for(name: &str, version: &str, os: &str, arch: &str) -> AppInfo {
    AppInfo {
        name: name.to_string(),
        version: version.to_string(),
        os: platform::normalize_os(os).to_string(),
        arch: arch.to_string(),
        supported: platform::is_supported(os),
        debug: cfg!(debug_assertions),
    }
}

#[tauri::command]
fn app_info(app: tauri::AppHandle) -> AppInfo {
    let pkg = app.package_info();
    app_info_for(&pkg.name, &pkg.version.to_string(), std::env::consts::OS, std::env::consts::ARCH)
}

#[tauri::command]
fn open_lio_link(app: tauri::AppHandle, url: String) -> Result<(), String> {
    let safe = links::check_lio_link(&url)?;
    use tauri_plugin_opener::OpenerExt;
    app.opener().open_url(safe, None::<&str>).map_err(|e| format!("Couldn't open the link: {e}"))
}

#[tauri::command]
async fn network_ping(host: String) -> Result<network::PingResult, String> {
    tauri::async_runtime::spawn_blocking(move || network::ping(&host)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
fn game_scan() -> Vec<games::GameEntry> {
    games::scan()
}

#[tauri::command]
async fn pc_analysis() -> Result<analyzer::Analysis, String> {
    tauri::async_runtime::spawn_blocking(analyzer::analyze).await.map_err(|e| e.to_string())?
}

fn power_backup_path(app: &tauri::AppHandle) -> Result<std::path::PathBuf, String> {
    use tauri::Manager;
    app.path().app_local_data_dir().map(|d| d.join("restore").join("power-plan.json"))
        .map_err(|e| format!("Couldn't find Lio Hub's local backup folder: {e}"))
}


fn game_mode_backup_path(app:&tauri::AppHandle)->Result<std::path::PathBuf,String>{
    use tauri::Manager;
    app.path().app_local_data_dir().map(|d|d.join("restore").join("game-mode.json"))
        .map_err(|e|format!("Couldn't find Lio Hub's local backup folder: {e}"))
}
#[tauri::command]
fn game_mode_status(app:tauri::AppHandle)->Result<optimization::GameModeStatus,String>{
    optimization::game_mode_status(&game_mode_backup_path(&app)?)
}
#[tauri::command]
fn game_mode_enable(app:tauri::AppHandle)->Result<optimization::GameModeStatus,String>{
    optimization::game_mode_enable(&game_mode_backup_path(&app)?)
}
#[tauri::command]
fn game_mode_restore(app:tauri::AppHandle)->Result<optimization::GameModeStatus,String>{
    optimization::game_mode_restore(&game_mode_backup_path(&app)?)
}


fn capture_backup_path(app:&tauri::AppHandle)->Result<std::path::PathBuf,String>{
    use tauri::Manager;
    app.path().app_local_data_dir().map(|d|d.join("restore").join("game-capture.json"))
        .map_err(|e|format!("Couldn't find Lio Hub's local backup folder: {e}"))
}
#[tauri::command]
fn capture_status(app:tauri::AppHandle)->Result<optimization::CaptureStatus,String>{
    optimization::capture_status(&capture_backup_path(&app)?)
}
#[tauri::command]
fn capture_disable(app:tauri::AppHandle)->Result<optimization::CaptureStatus,String>{
    optimization::capture_disable(&capture_backup_path(&app)?)
}
#[tauri::command]
fn capture_restore(app:tauri::AppHandle)->Result<optimization::CaptureStatus,String>{
    optimization::capture_restore(&capture_backup_path(&app)?)
}

#[tauri::command]
fn power_plans() -> Result<Vec<optimization::PowerPlan>, String> {
    optimization::plans()
}

#[tauri::command]
fn power_plan_apply(app: tauri::AppHandle, guid: String) -> Result<Vec<optimization::PowerPlan>, String> {
    if guid.len() != 36 { return Err("Invalid power plan selection.".into()); }
    optimization::apply(&guid, &power_backup_path(&app)?)
}

#[tauri::command]
fn power_plan_restore(app: tauri::AppHandle) -> Result<Vec<optimization::PowerPlan>, String> {
    optimization::restore(&power_backup_path(&app)?)
}

fn engine_dir(app: &tauri::AppHandle) -> Result<std::path::PathBuf, String> {
    use tauri::Manager;
    app.path().app_local_data_dir().map(|d| d.join("engine")).map_err(|e| format!("Couldn't find Lio Hub's data folder: {e}"))
}

#[tauri::command]
fn engine_status(app: tauri::AppHandle) -> Result<engine::EngineStatus, String> {
    Ok(engine::status_of(&engine_dir(&app)?))
}

#[tauri::command]
fn engine_install(app: tauri::AppHandle, zip_base64: String) -> Result<engine::EngineStatus, String> {
    use base64::Engine as _;
    if !cfg!(windows) {
        return Err("The Lio Tweaks Optimizer works on Windows only.".into());
    }
    if zip_base64.len() > engine::MAX_ZIP * 4 / 3 + 8 {
        return Err("That download is too large to be a Lio Tweaks pack.".into());
    }
    let bytes = base64::engine::general_purpose::STANDARD.decode(zip_base64.as_bytes()).map_err(|_| "That download was damaged.".to_string())?;
    engine::install_to(&engine_dir(&app)?, &bytes)
}

#[tauri::command]
fn engine_remove(app: tauri::AppHandle) -> Result<engine::EngineStatus, String> {
    let d = engine_dir(&app)?;
    engine::remove_from(&d)?;
    Ok(engine::status_of(&d))
}

#[tauri::command]
async fn engine_run(app: tauri::AppHandle, action: String, packs: Vec<String>, ids: Vec<String>, fortnite: String) -> Result<serde_json::Value, String> {
    let req = engine::validate(&action, &packs, &ids, &fortnite)?;
    let dir = engine_dir(&app)?;
    tauri::async_runtime::spawn_blocking(move || engine::run_in(&dir, &req)).await.map_err(|e| e.to_string())?
}


#[tauri::command]
async fn macro_run(app: tauri::AppHandle, steps: Vec<macros::MacroStep>) -> Result<(), String> {
    macros::validate_steps(&steps)?;
    tauri::async_runtime::spawn_blocking(move || {
        use std::io::Write;
        use tauri_plugin_opener::OpenerExt;
        for step in steps {
            match step {
                macros::MacroStep::CopyText { text } => {
                    if !cfg!(windows) { return Err("Clipboard macro steps are currently supported on Windows only.".into()); }
                    let mut child = std::process::Command::new("clip.exe")
                        .stdin(std::process::Stdio::piped()).stdout(std::process::Stdio::null())
                        .stderr(std::process::Stdio::null()).spawn()
                        .map_err(|e| format!("Couldn't start the Windows clipboard helper: {e}"))?;
                    if let Some(mut input) = child.stdin.take() {
                        input.write_all(text.as_bytes()).map_err(|e| format!("Couldn't copy the text: {e}"))?;
                    }
                    let status = child.wait().map_err(|e| format!("Couldn't finish copying the text: {e}"))?;
                    if !status.success() { return Err("Windows couldn't copy that text to the clipboard.".into()); }
                }
                macros::MacroStep::LaunchApp { app: target } => {
                    if !cfg!(windows) { return Err("App launch macro steps are currently supported on Windows only.".into()); }
                    let executable = match target.as_str() {
                        "notepad" => "notepad.exe",
                        "calculator" => "calc.exe",
                        "file_explorer" => "explorer.exe",
                        _ => return Err("That app is not in the safe launch list.".into()),
                    };
                    std::process::Command::new(executable).spawn()
                        .map_err(|e| format!("Couldn't launch {executable}: {e}"))?;
                }
                macros::MacroStep::OpenUrl { url } => {
                    app.opener().open_url(url, None::<&str>)
                        .map_err(|e| format!("Couldn't open the macro link: {e}"))?;
                }
                macros::MacroStep::Wait { milliseconds } => {
                    std::thread::sleep(std::time::Duration::from_millis(milliseconds));
                }
            }
        }
        Ok(())
    }).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn macro_save_file(app: tauri::AppHandle, contents: String, file_name: String) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;
    macros::check_export(&contents)?;
    let name = macros::safe_file_name(&file_name);
    tauri::async_runtime::spawn_blocking(move || {
        let Some(path) = app.dialog().file().set_title("Export macros").set_file_name(&name).add_filter("Lio Macro Studio", &["json"]).blocking_save_file() else { return Ok(None) };
        let path = path.into_path().map_err(|_| "Choose a folder on this computer.".to_string())?;
        std::fs::write(&path, contents).map_err(|e| format!("Couldn't save the file: {e}"))?;
        Ok(Some(path.file_name().map(|n| n.to_string_lossy().into_owned()).unwrap_or(name)))
    }).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn macro_open_file(app: tauri::AppHandle) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;
    tauri::async_runtime::spawn_blocking(move || {
        let Some(path) = app.dialog().file().set_title("Import macros").add_filter("Lio Macro Studio", &["json"]).blocking_pick_file() else { return Ok(None) };
        let path = path.into_path().map_err(|_| "Choose a file on this computer.".to_string())?;
        let meta = std::fs::metadata(&path).map_err(|e| format!("Couldn't open the file: {e}"))?;
        if meta.len() > macros::MAX_FILE as u64 { return Err("That file is too large to be a Lio Macro Studio export.".into()); }
        // Bound the read itself as well as checking metadata: the file may
        // grow or be replaced after the metadata check.
        let file = std::fs::File::open(&path).map_err(|e| format!("Couldn't open the file: {e}"))?;
        macros::read_import_reader(file).map(Some)
    }).await.map_err(|e| e.to_string())?
}

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_dialog::init())
        .invoke_handler(tauri::generate_handler![app_info, open_lio_link, pc_analysis, game_scan, network_ping, power_plans, power_plan_apply, power_plan_restore, game_mode_status, game_mode_enable, game_mode_restore, capture_status, capture_disable, capture_restore, macro_run, engine_status, engine_install, engine_remove, engine_run, macro_save_file, macro_open_file])
        .run(tauri::generate_context!())
        .expect("error while running Lio Hub");
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn app_info_reports_platform() {
        let i = app_info_for("Lio Hub", "0.1.0", "windows", "x86_64");
        assert_eq!(i.os, "windows");
        assert!(i.supported);
        assert_eq!(i.version, "0.1.0");
        let l = app_info_for("Lio Hub", "0.1.0", "linux", "x86_64");
        assert_eq!(l.os, "linux");
        assert!(!l.supported, "Linux is a developer build only");
    }
}
