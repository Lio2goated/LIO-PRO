//! Lio Hub - native shell.
//!
//! Native commands:
//!   * `app_info`      - application version and Windows support status
//!   * `pc_analysis`   - read-only local hardware and process readings
//!   * `game_scan`     - read-only discovery of installed games
//!   * `network_*`     - ping and DNS diagnostics
//!   * optimizer commands - backed-up, verified Windows settings
//!   * `macro_*`       - local productivity workflow import, export and execution

use serde::Serialize;

pub mod analyzer;
pub mod games;
pub mod game_graphics;
pub mod macros;
pub mod network;
pub mod optimization;
pub mod platform;
pub mod void_ai;

#[derive(Serialize, Debug, Clone, PartialEq)]
pub struct AppInfo {
    pub name: String,
    pub version: String,
    /// "windows" | "macos" | "linux" | "ios" | "android"
    pub os: String,
    pub arch: String,
    /// true when this platform has the full supported Windows desktop feature set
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
async fn void_ai_models() -> Result<Vec<void_ai::LocalModel>, String> {
    tauri::async_runtime::spawn_blocking(void_ai::models).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn void_ai_ask(model: String, prompt: String, mode: String) -> Result<String, String> {
    tauri::async_runtime::spawn_blocking(move || void_ai::ask(&model, &prompt, &mode)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn network_adapters() -> Result<Vec<network::NetworkAdapterInfo>, String> {
    tauri::async_runtime::spawn_blocking(network::adapters).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn network_dns(host: String) -> Result<network::DnsResult, String> {
    tauri::async_runtime::spawn_blocking(move || network::dns_lookup(&host)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn network_trace(host: String) -> Result<network::TraceResult, String> {
    tauri::async_runtime::spawn_blocking(move || network::trace_route(&host)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn network_ping(host: String) -> Result<network::PingResult, String> {
    tauri::async_runtime::spawn_blocking(move || network::ping(&host)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
fn game_scan() -> Vec<games::GameEntry> {
    games::scan()
}

fn game_gpu_backup_dir(app: &tauri::AppHandle) -> Result<std::path::PathBuf, String> {
    use tauri::Manager;
    app.path().app_local_data_dir().map(|d| d.join("restore").join("game-gpu"))
        .map_err(|e| format!("Couldn't find Lio Hub's local backup folder: {e}"))
}

#[tauri::command]
async fn game_gpu_pick_executable(app: tauri::AppHandle, install_directory: String) -> Result<Option<String>, String> {
    use tauri_plugin_dialog::DialogExt;
    tauri::async_runtime::spawn_blocking(move || {
        let root = std::path::Path::new(&install_directory).canonicalize()
            .map_err(|e| format!("Couldn't verify the game's install folder: {e}"))?;
        if !root.is_dir() {
            return Err("The game's install folder is no longer available. Scan the library again.".into());
        }
        let Some(selected) = app.dialog().file().set_title("Choose this game's executable")
            .add_filter("Windows game executable", &["exe"]).blocking_pick_file() else {
            return Ok(None);
        };
        let selected = selected.into_path().map_err(|_| "Choose an executable stored on this PC.".to_string())?;
        game_graphics::validate_game_executable(&selected.to_string_lossy(), &install_directory).map(Some)
    }).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn game_gpu_status(app: tauri::AppHandle, executable: String, install_directory: String) -> Result<game_graphics::GameGpuStatus, String> {
    let directory = game_gpu_backup_dir(&app)?;
    tauri::async_runtime::spawn_blocking(move || game_graphics::status(&executable, &install_directory, &directory)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn game_gpu_high_performance(app: tauri::AppHandle, executable: String, install_directory: String) -> Result<game_graphics::GameGpuStatus, String> {
    let directory = game_gpu_backup_dir(&app)?;
    tauri::async_runtime::spawn_blocking(move || game_graphics::set_high_performance(&executable, &install_directory, &directory)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn game_gpu_restore(app: tauri::AppHandle, executable: String, install_directory: String) -> Result<game_graphics::GameGpuStatus, String> {
    let directory = game_gpu_backup_dir(&app)?;
    tauri::async_runtime::spawn_blocking(move || game_graphics::restore(&executable, &install_directory, &directory)).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn launch_task_manager() -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(analyzer::launch_task_manager).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn launch_obs() -> Result<(), String> {
    tauri::async_runtime::spawn_blocking(analyzer::launch_obs).await.map_err(|e| e.to_string())?
}

#[tauri::command]
async fn streaming_status() -> Result<analyzer::StreamingStatus, String> {
    tauri::async_runtime::spawn_blocking(analyzer::streaming_status).await.map_err(|e| e.to_string())?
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

fn windows_system_executable_path(windows_dir: &std::path::Path, name: &str) -> Result<std::path::PathBuf, String> {
    if !["clip.exe", "notepad.exe", "calc.exe", "explorer.exe", "taskmgr.exe", "mspaint.exe", "SnippingTool.exe"].contains(&name) {
        return Err("That Windows helper is not in the safe launch list.".into());
    }
    Ok(windows_dir.join("System32").join(name))
}

fn windows_directory() -> Result<std::path::PathBuf, String> {
    let root = std::env::var_os("WINDIR")
        .or_else(|| std::env::var_os("SystemRoot"))
        .ok_or("Windows system directory could not be located.")?;
    Ok(std::path::PathBuf::from(root))
}

fn official_download_url(resource_id: &str) -> Result<&'static str, String> {
    match resource_id {
        "nvidia-drivers" => Ok("https://www.nvidia.com/en-us/drivers/"),
        "amd-drivers" => Ok("https://www.amd.com/en/support.html"),
        "intel-downloads" => Ok("https://www.intel.com/content/www/us/en/download-center/home.html"),
        "intel-dsa" => Ok("https://www.intel.com/content/www/us/en/support/detect.html"),
        "obs-download" => Ok("https://obsproject.com/download"),
        "ollama-download" => Ok("https://ollama.com/download"),
        "windows-drivers" => Ok("https://support.microsoft.com/en-us/windows"),
        "hp-drivers" => Ok("https://support.hp.com/us-en/drivers"),
        "dell-drivers" => Ok("https://www.dell.com/support/home/en-us?app=drivers"),
        "lenovo-drivers" => Ok("https://pcsupport.lenovo.com/us/en/"),
        "asus-drivers" => Ok("https://www.asus.com/support/download-center/"),
        "acer-drivers" => Ok("https://www.acer.com/us-en/support/drivers-and-manuals"),
        "msi-drivers" => Ok("https://www.msi.com/support/download/"),
        _ => Err("That download resource is not in Lio Hub's official-source list.".into()),
    }
}

#[tauri::command]
async fn open_download_resource(app: tauri::AppHandle, resource_id: String) -> Result<(), String> {
    use tauri_plugin_opener::OpenerExt;
    let url = official_download_url(&resource_id)?;
    app.opener().open_url(url, None::<&str>)
        .map_err(|e| format!("Couldn't open the official download page: {e}"))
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
                    let clip = windows_system_executable_path(&windows_directory()?, "clip.exe")?;
                    if !clip.is_file() { return Err("Windows clipboard helper was not found in System32.".into()); }
                    let mut child = std::process::Command::new(clip)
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
                        "task_manager" => "taskmgr.exe",
                        "paint" => "mspaint.exe",
                        "snipping_tool" => "SnippingTool.exe",
                        _ => return Err("That app is not in the safe launch list.".into()),
                    };
                    let system_executable = windows_system_executable_path(&windows_directory()?, executable)?;
                    if !system_executable.is_file() {
                        return Err(format!("{executable} was not found in the Windows System32 folder."));
                    }
                    std::process::Command::new(system_executable).spawn()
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
        .invoke_handler(tauri::generate_handler![app_info, pc_analysis, launch_task_manager, launch_obs, streaming_status, game_scan, game_gpu_pick_executable, game_gpu_status, game_gpu_high_performance, game_gpu_restore, network_ping, network_dns, network_trace, network_adapters, void_ai_models, void_ai_ask, power_plans, power_plan_apply, power_plan_restore, game_mode_status, game_mode_enable, game_mode_restore, capture_status, capture_disable, capture_restore, macro_run, macro_save_file, macro_open_file, open_download_resource])
        .run(tauri::generate_context!())
        .expect("error while running Lio Hub");
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn macro_system_helpers_are_resolved_only_from_windows_system32() {
        let root = std::path::Path::new(r"C:\Windows");
        assert_eq!(
            windows_system_executable_path(root, "notepad.exe").unwrap(),
            root.join("System32").join("notepad.exe")
        );
        assert_eq!(
            windows_system_executable_path(root, "clip.exe").unwrap(),
            root.join("System32").join("clip.exe")
        );
        assert!(windows_system_executable_path(root, "taskmgr.exe").is_ok());
        assert!(windows_system_executable_path(root, "mspaint.exe").is_ok());
        assert!(windows_system_executable_path(root, "SnippingTool.exe").is_ok());
        assert!(windows_system_executable_path(root, "evil.exe").is_err());
        assert!(windows_system_executable_path(root, "..\\evil.exe").is_err());
    }

    #[test]
    fn download_resource_allowlist_contains_only_known_ids() {
        assert!(official_download_url("nvidia-drivers").unwrap().starts_with("https://www.nvidia.com/"));
        assert!(official_download_url("intel-dsa").unwrap().starts_with("https://www.intel.com/"));
        assert!(official_download_url("obs-download").unwrap().starts_with("https://obsproject.com/"));
        assert!(official_download_url("https://evil.example").is_err());
        assert!(official_download_url("unknown").is_err());
    }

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
