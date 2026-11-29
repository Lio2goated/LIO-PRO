//! Read-only local PC analysis for the Windows desktop utility.

use serde::Serialize;
use std::sync::OnceLock;
use sysinfo::{Disks, ProcessesToUpdate, System};

#[derive(Serialize, Debug, Clone)]
pub struct DiskInfo {
    pub mount: String,
    pub total_gb: f64,
    pub free_gb: f64,
    pub system: bool,
}

#[derive(Serialize, Debug, Clone)]
pub struct ProcInfo {
    pub name: String,
    pub cpu: f32,
    pub memory_mb: u64,
}

#[derive(Serialize, Debug, Clone)]
pub struct Analysis {
    pub system_manufacturer: String,
    pub system_model: String,
    pub os_name: String,
    pub os_version: String,
    pub cpu_brand: String,
    pub gpu_names: Vec<String>,
    pub cores_physical: Option<usize>,
    pub cores_logical: usize,
    pub cpu_usage: f32,
    pub memory_total_gb: f64,
    pub memory_used_gb: f64,
    pub disks: Vec<DiskInfo>,
    pub uptime_hours: u64,
    pub top_processes: Vec<ProcInfo>,
}

/// Skips virtual, network and system-internal file systems (and impossible sizes), so only the
/// drives a player would recognise are listed.
pub fn is_real_drive(fs: &str, total_bytes: u64) -> bool {
    const VIRTUAL: [&str; 12] = ["tmpfs", "devtmpfs", "overlay", "squashfs", "fuse", "9p", "nfs", "cifs", "smbfs", "autofs", "proc", "sysfs"];
    let fs = fs.to_ascii_lowercase();
    let size_ok = total_bytes > 2 * 1_073_741_824 && total_bytes < 512 * 1_099_511_627_776;   // 2 GB .. 512 TB
    size_ok && !VIRTUAL.iter().any(|v| fs.starts_with(v))
}

fn gb(bytes: u64) -> f64 {
    (bytes as f64 / 1_073_741_824.0 * 10.0).round() / 10.0
}

#[cfg(windows)]
fn detect_gpu_names() -> Vec<String> {
    let output = std::process::Command::new("powershell.exe")
        .args(["-NoProfile", "-NonInteractive", "-Command", "Get-CimInstance -ClassName Win32_VideoController | Select-Object -ExpandProperty Name"])
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .output();
    let Ok(output) = output else { return Vec::new() };
    String::from_utf8_lossy(&output.stdout).lines()
        .map(str::trim).filter(|s| !s.is_empty() && s.len() <= 200)
        .take(8).map(str::to_string).collect()
}

#[cfg(not(windows))]
fn detect_gpu_names() -> Vec<String> { Vec::new() }

#[derive(serde::Deserialize)]
#[serde(rename_all = "PascalCase")]
struct SystemIdentity {
    manufacturer: String,
    model: String,
}

#[cfg(windows)]
fn detect_system_identity() -> (String, String) {
    let output = std::process::Command::new("powershell.exe")
        .args(["-NoProfile", "-NonInteractive", "-Command", "Get-CimInstance -ClassName Win32_ComputerSystem | Select-Object Manufacturer,Model | ConvertTo-Json -Compress"])
        .stdout(std::process::Stdio::piped())
        .stderr(std::process::Stdio::null())
        .output();
    let Ok(output) = output else { return ("Unknown".into(), "Unknown".into()) };
    if !output.status.success() || output.stdout.len() > 4096 {
        return ("Unknown".into(), "Unknown".into());
    }
    let Ok(identity) = serde_json::from_slice::<SystemIdentity>(&output.stdout) else {
        return ("Unknown".into(), "Unknown".into());
    };
    let clean = |value: String| value.chars().filter(|c| !c.is_control()).take(120).collect::<String>();
    (clean(identity.manufacturer), clean(identity.model))
}

#[cfg(not(windows))]
fn detect_system_identity() -> (String, String) { ("Unknown".into(), "Unknown".into()) }

fn cached_gpu_names() -> Vec<String> {
    static GPU_NAMES: OnceLock<Vec<String>> = OnceLock::new();
    GPU_NAMES.get_or_init(detect_gpu_names).clone()
}

fn cached_system_identity() -> (String, String) {
    static SYSTEM_IDENTITY: OnceLock<(String, String)> = OnceLock::new();
    SYSTEM_IDENTITY.get_or_init(detect_system_identity).clone()
}


#[derive(Serialize, Debug, Clone)]
pub struct StreamingStatus {
    pub obs_running: bool,
    pub process_names: Vec<String>,
    pub audio_devices: Vec<String>,
}

fn parse_audio_devices(output: &str) -> Vec<String> {
    let mut devices = Vec::new();
    for name in output.lines().map(str::trim).filter(|s| !s.is_empty() && s.len() <= 200) {
        if !devices.iter().any(|existing| existing == name) {
            devices.push(name.to_string());
        }
        if devices.len() == 24 { break; }
    }
    devices
}

/// Reads OBS process presence and available Windows audio endpoints. This does not inspect stream keys, scenes, recordings, microphone content or other private OBS data.
fn task_manager_executable_path(windows_dir: &std::path::Path) -> std::path::PathBuf {
    windows_dir.join("System32").join("Taskmgr.exe")
}

/// Opens the built-in Windows Task Manager from the fixed System32 location.
pub fn launch_task_manager() -> Result<(), String> {
    if !cfg!(windows) {
        return Err("Task Manager launch is supported on Windows only.".into());
    }
    let windows_dir = std::env::var_os("WINDIR")
        .or_else(|| std::env::var_os("SystemRoot"))
        .map(std::path::PathBuf::from)
        .ok_or_else(|| "Windows system directory was not found.".to_string())?;
    let system_dir = windows_dir.join("System32").canonicalize()
        .map_err(|_| "Windows system directory could not be verified.".to_string())?;
    let executable = task_manager_executable_path(&windows_dir).canonicalize()
        .map_err(|_| "Windows Task Manager could not be located.".to_string())?;
    if executable.parent() != Some(system_dir.as_path()) {
        return Err("Task Manager path did not match the verified Windows system folder.".into());
    }
    std::process::Command::new(&executable)
        .spawn()
        .map_err(|_| "Windows could not open Task Manager.".to_string())?;
    Ok(())
}

fn obs_executable_candidates(roots: &[std::path::PathBuf]) -> Vec<std::path::PathBuf> {
    roots.iter()
        .map(|root| root.join("obs-studio").join("bin").join("64bit").join("obs64.exe"))
        .collect()
}

/// Launches OBS only from its standard Windows installation locations. No shell or user-supplied path is used.
pub fn launch_obs() -> Result<(), String> {
    if !cfg!(windows) {
        return Err("Launching OBS from Lio Hub is supported on Windows only.".into());
    }
    let roots: Vec<std::path::PathBuf> = [
        "ProgramFiles",
        "ProgramFiles(x86)",
        "ProgramW6432",
        "LOCALAPPDATA",
    ]
    .iter()
    .filter_map(|key| std::env::var_os(key).map(std::path::PathBuf::from))
    .collect();
    let executable = obs_executable_candidates(&roots)
        .into_iter()
        .find(|path| path.is_file())
        .ok_or_else(|| {
            "OBS was not found in its standard install locations. Use Get OBS to install it from the official site."
                .to_string()
        })?;
    let executable = executable
        .canonicalize()
        .map_err(|_| "Couldn't verify the OBS installation path.".to_string())?;
    let working_dir = executable
        .parent()
        .ok_or_else(|| "Couldn't determine the OBS installation folder.".to_string())?;
    std::process::Command::new(&executable)
        .current_dir(working_dir)
        .spawn()
        .map_err(|_| "Windows couldn't start OBS. Check the installation and try again.".to_string())?;
    Ok(())
}

pub fn streaming_status() -> Result<StreamingStatus, String> {
    let mut sys = System::new().map_err(|e| format!("Couldn't inspect running applications: {e}"))?;
    sys.refresh_processes(ProcessesToUpdate::All, true);
    let process_names: Vec<String> = sys.processes().values()
        .map(|p| p.name().to_string_lossy().into_owned())
        .filter(|name| matches!(name.to_ascii_lowercase().as_str(), "obs64.exe" | "obs.exe"))
        .take(8)
        .collect();
    #[cfg(windows)]
    let audio_devices = {
        let output = std::process::Command::new("powershell.exe")
            .args(["-NoProfile", "-NonInteractive", "-Command", "Get-PnpDevice -Class AudioEndpoint -Status OK | Select-Object -ExpandProperty FriendlyName"])
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::null())
            .output();
        output.ok().map(|o| parse_audio_devices(&String::from_utf8_lossy(&o.stdout))).unwrap_or_default()
    };
    #[cfg(not(windows))]
    let audio_devices: Vec<String> = Vec::new();
    Ok(StreamingStatus { obs_running: !process_names.is_empty(), process_names, audio_devices })
}

pub fn analyze() -> Result<Analysis, String> {
    let mut sys = System::new().map_err(|e| format!("Couldn't read this computer's information: {e}"))?;
    sys.refresh_cpu_usage();
    sys.refresh_memory();
    sys.refresh_processes(ProcessesToUpdate::All, true);
    std::thread::sleep(sysinfo::MINIMUM_CPU_UPDATE_INTERVAL.max(std::time::Duration::from_millis(500)));
    sys.refresh_cpu_usage();
    sys.refresh_processes(ProcessesToUpdate::All, true);

    let cpus = sys.cpus();
    let logical = cpus.len().max(1);
    let mut procs: Vec<ProcInfo> = sys
        .processes()
        .values()
        .map(|p| ProcInfo { name: p.name().to_string_lossy().into_owned(), cpu: p.cpu_usage() / logical as f32, memory_mb: p.memory() / 1_048_576 })
        .filter(|p| !p.name.is_empty())
        .collect();
    procs.sort_by(|a, b| b.cpu.partial_cmp(&a.cpu).unwrap_or(std::cmp::Ordering::Equal).then(b.memory_mb.cmp(&a.memory_mb)));
    procs.truncate(5);

    let system_mount = if cfg!(windows) { "C:\\" } else { "/" };
    let disk_list = Disks::new_with_refreshed_list().ok();
    let disks = disk_list
        .as_ref()
        .map(|d| d.iter().collect::<Vec<_>>())
        .unwrap_or_default()
        .into_iter()
        .filter(|d| is_real_drive(&d.file_system().to_string_lossy(), d.total_space()))
        .map(|d| {
            let mount = d.mount_point().display().to_string();
            DiskInfo { system: mount.eq_ignore_ascii_case(system_mount), mount, total_gb: gb(d.total_space()), free_gb: gb(d.available_space()) }
        })
        .collect();

    let (system_manufacturer, system_model) = cached_system_identity();
    Ok(Analysis {
        system_manufacturer,
        system_model,
        os_name: System::name().unwrap_or_else(|_| "Unknown".into()),
        os_version: System::long_os_version().or_else(|_| System::os_version()).unwrap_or_default(),
        gpu_names: cached_gpu_names(),
        cpu_brand: cpus.first().map(|c| c.brand().trim().to_string()).filter(|s| !s.is_empty()).unwrap_or_else(|| "Unknown processor".into()),
        cores_physical: System::physical_core_count().ok(),
        cores_logical: logical,
        cpu_usage: (sys.global_cpu_usage() * 10.0).round() / 10.0,
        memory_total_gb: gb(sys.total_memory()),
        memory_used_gb: gb(sys.used_memory()),
        disks,
        uptime_hours: System::uptime().unwrap_or(0) / 3600,
        top_processes: procs,
    })
}

#[cfg(test)]
mod tests {
    #[test]
    fn cached_hardware_metadata_matches_detection_helpers() {
        assert_eq!(super::cached_gpu_names(), super::detect_gpu_names());
        assert_eq!(super::cached_system_identity(), super::detect_system_identity());
    }

    #[test]
    fn task_manager_uses_fixed_system32_executable_path() {
        let root = std::path::Path::new(r"C:\Windows");
        assert_eq!(
            super::task_manager_executable_path(root),
            root.join("System32").join("Taskmgr.exe")
        );
    }

    #[test]
    fn obs_candidates_use_only_standard_install_folders() {
        let roots = vec![std::path::PathBuf::from(r"C:\Program Files")];
        let paths = super::obs_executable_candidates(&roots);
        assert_eq!(
            paths,
            vec![std::path::PathBuf::from(
                r"C:\Program Files\obs-studio\bin\64bit\obs64.exe"
            )]
        );
    }

    #[test]
    fn parses_pc_manufacturer_and_model_metadata() {
        let value: super::SystemIdentity = serde_json::from_str(r#"{"Manufacturer":"HP","Model":"EliteDesk 800 G2"}"#).unwrap();
        assert_eq!(value.manufacturer, "HP");
        assert_eq!(value.model, "EliteDesk 800 G2");
    }

    #[test]
    fn reads_this_computer() {
        let a = super::analyze().expect("readable");
        assert!(a.cores_logical >= 1);
        assert!(a.memory_total_gb > 0.0);
        assert!(a.memory_used_gb <= a.memory_total_gb + 0.1);
        assert!((0.0..=100.0).contains(&a.cpu_usage));
        assert!(a.top_processes.len() <= 5);
        assert!(!a.cpu_brand.is_empty());
        assert!(a.disks.iter().all(|d| d.total_gb < 512.0 * 1024.0), "no impossible drive sizes");
    }
    #[test]
    fn audio_endpoint_names_are_trimmed_deduplicated_and_bounded() {
        let parsed = super::parse_audio_devices("  Speakers (USB)  \n\nMicrophone (USB)\nSpeakers (USB)\n");
        assert_eq!(parsed, vec!["Speakers (USB)", "Microphone (USB)"]);
        let long = "x".repeat(201);
        assert!(super::parse_audio_devices(&long).is_empty());
        let many = (0..30).map(|i| format!("Device {i}")).collect::<Vec<_>>().join("\n");
        assert_eq!(super::parse_audio_devices(&many).len(), 24);
    }

    #[test]
    fn only_real_drives_are_listed() {
        let gb = 1_073_741_824u64;
        assert!(super::is_real_drive("NTFS", 500 * gb));
        assert!(super::is_real_drive("apfs", 250 * gb));
        assert!(super::is_real_drive("ext4", 100 * gb));
        assert!(!super::is_real_drive("NTFS", gb), "tiny recovery partitions skipped");
        assert!(!super::is_real_drive("fuse.gcsfuse", 1_048_576 * gb), "virtual cloud drives skipped");
        assert!(!super::is_real_drive("tmpfs", 8 * gb));
        assert!(!super::is_real_drive("overlay", 250 * gb));
        assert!(!super::is_real_drive("ext4", 2048 * 1024 * gb), "impossible size skipped");
    }
}
