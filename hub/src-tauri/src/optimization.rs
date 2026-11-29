//! Reversible Windows power-plan and Game Mode controls with local restore points.
use serde::{Deserialize, Serialize};
use std::{fs, io::Read, path::Path, process::Command};

const MAX_BACKUP_BYTES: usize = 64 * 1024;

fn read_bounded_backup(path: &Path) -> Result<Vec<u8>, ()> {
    let file = fs::File::open(path).map_err(|_| ())?;
    let mut bytes = Vec::with_capacity(4096);
    file.take((MAX_BACKUP_BYTES + 1) as u64).read_to_end(&mut bytes).map_err(|_| ())?;
    if bytes.len() > MAX_BACKUP_BYTES { return Err(()); }
    Ok(bytes)
}

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct PowerPlan {
    pub guid: String,
    pub name: String,
    pub active: bool,
}

#[derive(Debug, Serialize, Deserialize)]
struct Backup { original_guid: String }

fn extract_guid(text: &str) -> Option<String> {
    let bytes=text.as_bytes();
    if bytes.len()<36 { return None; }
    for start in 0..=bytes.len()-36 {
        let s=&bytes[start..start+36];
        let valid=s.iter().enumerate().all(|(i,c)| {
            if [8,13,18,23].contains(&i) { *c==b'-' } else { c.is_ascii_hexdigit() }
        });
        if valid { return std::str::from_utf8(s).ok().map(str::to_ascii_lowercase); }
    }
    None
}

fn run_powercfg(args: &[&str]) -> Result<String,String> {
    if !cfg!(windows) { return Err("Power plan controls are available on Windows only.".into()); }
    let out=Command::new("powercfg").args(args).output().map_err(|e|format!("Couldn't run Windows power configuration: {e}"))?;
    if !out.status.success() { return Err(String::from_utf8_lossy(&out.stderr).trim().to_string().if_empty("Windows rejected that power plan operation.")); }
    Ok(String::from_utf8_lossy(&out.stdout).into_owned())
}

trait EmptyFallback { fn if_empty(self, fallback: &str) -> String; }
impl EmptyFallback for String { fn if_empty(self, fallback:&str)->String { if self.is_empty(){fallback.into()}else{self} } }

pub fn plans() -> Result<Vec<PowerPlan>,String> {
    let active_output=run_powercfg(&["/getactivescheme"])?;
    let active=extract_guid(&active_output).ok_or("Couldn't identify the active Windows power plan.")?;
    let list=run_powercfg(&["/list"])?;
    let mut result=Vec::new();
    for line in list.lines() {
        let Some(guid)=extract_guid(line) else { continue };
        let name=line.rsplit_once('(').and_then(|(_,v)|v.split_once(')')).map(|(n,_)|n.trim()).filter(|s|!s.is_empty()).unwrap_or("Windows power plan");
        if !result.iter().any(|p: &PowerPlan|p.guid==guid) {
            result.push(PowerPlan{active:guid==active,guid,name:name.into()});
        }
    }
    Ok(result)
}

fn save_backup(path:&Path, guid:&str)->Result<(),String>{
    if let Some(parent)=path.parent(){fs::create_dir_all(parent).map_err(|e|format!("Couldn't create the local backup folder: {e}"))?;}
    let tmp=path.with_extension("tmp");
    let data=serde_json::to_vec(&Backup{original_guid:guid.into()}).map_err(|e|e.to_string())?;
    fs::write(&tmp,data).map_err(|e|format!("Couldn't save the restore point: {e}"))?;
    fs::rename(&tmp,path).map_err(|e|format!("Couldn't finalize the restore point: {e}"))
}

fn validate_power_backup(backup: &Backup, current_plans: &[PowerPlan]) -> Result<(), String> {
    let normalized = backup.original_guid.to_ascii_lowercase();
    if extract_guid(&backup.original_guid).as_deref() != Some(normalized.as_str())
        || !current_plans.iter().any(|plan| plan.guid == normalized) {
        return Err("The saved power-plan restore point is invalid or its original plan is unavailable. No changes were made.".into());
    }
    Ok(())
}

fn rollback_power_plan(guid: &str) -> Result<(), String> {
    run_powercfg(&["/setactive", guid])?;
    let verified = plans()?;
    if verified.iter().any(|plan| plan.guid == guid && plan.active) {
        Ok(())
    } else {
        Err("Windows did not confirm that the previous power plan was restored.".into())
    }
}

pub fn apply(guid:&str, backup_path:&Path)->Result<Vec<PowerPlan>,String>{
    let current_plans=plans()?;
    if backup_path.exists() {
        let raw=read_bounded_backup(backup_path).map_err(|_|"The saved power-plan restore point could not be read or is too large.".to_string())?;
        let backup:Backup=serde_json::from_slice(&raw).map_err(|_|"The saved power-plan restore point is damaged.".to_string())?;
        validate_power_backup(&backup,&current_plans)?;
    }
    let chosen=current_plans.iter().find(|p|p.guid==guid).ok_or("That power plan is not available on this PC.")?;
    let active=current_plans.iter().find(|p|p.active).ok_or("Couldn't identify the current power plan.")?;
    if chosen.active{return Ok(current_plans);}
    if !backup_path.exists(){save_backup(backup_path,&active.guid)?;}
    let original_guid=active.guid.clone();
    run_powercfg(&["/setactive",&chosen.guid])?;
    let verified = match plans() {
        Ok(value) => value,
        Err(error) => {
            let rollback = rollback_power_plan(&original_guid);
            return Err(match rollback {
                Ok(()) => format!("Couldn't verify the selected power plan ({error}). The previous plan was restored and verified."),
                Err(rollback_error) => format!("Couldn't verify the selected power plan ({error}) and automatic restore failed ({rollback_error}). Use Restore original power plan."),
            });
        }
    };
    if !verified.iter().any(|p|p.guid==chosen.guid && p.active) {
        let rollback = rollback_power_plan(&original_guid);
        return Err(match rollback {
            Ok(()) => "Windows did not confirm the selected power plan. The previous plan was restored and verified.".into(),
            Err(error) => format!("Windows did not confirm the selected power plan and automatic restore failed: {error}. Use Restore original power plan."),
        });
    }
    Ok(verified)
}

pub fn restore(backup_path:&Path)->Result<Vec<PowerPlan>,String>{
    let raw=read_bounded_backup(backup_path).map_err(|_|"No saved power-plan restore point was found.".to_string())?;
    let backup:Backup=serde_json::from_slice(&raw).map_err(|_|"The saved power-plan restore point is damaged.".to_string())?;
    let current_plans=plans()?;
    let original=current_plans.iter().find(|p|p.guid==backup.original_guid).ok_or("The original power plan is no longer available on this PC.")?;
    run_powercfg(&["/setactive",&original.guid])?;
    let verified=plans()?;
    if !verified.iter().any(|p|p.guid==backup.original_guid && p.active) {
        return Err("Windows did not confirm the original power plan. The restore point was kept.".into());
    }
    fs::remove_file(backup_path).map_err(|e|format!("Restored the plan, but couldn't remove the old restore point: {e}"))?;
    Ok(verified)
}


#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct GameModeStatus {
    pub enabled: bool,
    pub backed_up: bool,
}

#[derive(Debug, Serialize, Deserialize, Clone)]
struct RegistryBackup {
    key: String,
    name: String,
    reg_type: Option<String>,
    data: Option<String>,
}

const GAME_MODE_VALUES: [(&str, &str); 2] = [
    (r"HKCU\Software\Microsoft\GameBar", "AllowAutoGameMode"),
    (r"HKCU\Software\Microsoft\GameBar", "AutoGameModeEnabled"),
];

fn registry_read(key: &str, name: &str) -> Result<RegistryBackup,String> {
    let output = Command::new("reg.exe").args(["query", key, "/v", name]).output();
    let mut backup = RegistryBackup { key:key.into(), name:name.into(), reg_type:None, data:None };
    let output=output.map_err(|e|format!("Couldn't read the Windows gaming setting: {e}"))?;
    if !output.status.success() {
        let message=format!("{} {}",String::from_utf8_lossy(&output.stdout),String::from_utf8_lossy(&output.stderr)).to_lowercase();
        if message.contains("unable to find") || message.contains("cannot find") {
            return Ok(backup);
        }
        return Err(format!("Couldn't safely read the original Windows setting {name}. No changes were made."));
    }
    let text = String::from_utf8_lossy(&output.stdout);
    for line in text.lines() {
        let fields: Vec<&str> = line.split_whitespace().collect();
        if fields.len() >= 3 && fields[0].eq_ignore_ascii_case(name) {
            backup.reg_type = Some(fields[1].to_string());
            backup.data = Some(fields[2..].join(" "));
            return Ok(backup);
        }
    }
    Err(format!("Windows returned an unreadable value for {name}. No changes were made."))
}

fn registry_write(key: &str, name: &str, reg_type: &str, data: &str) -> Result<(),String> {
    let output = Command::new("reg.exe").args(["add",key,"/v",name,"/t",reg_type,"/d",data,"/f"]).output()
        .map_err(|e|format!("Couldn't update the Windows gaming setting: {e}"))?;
    if !output.status.success() { return Err(String::from_utf8_lossy(&output.stderr).trim().to_string().if_empty("Windows rejected the gaming setting change.")); }
    Ok(())
}

fn rollback_message(error: String, rollback: Result<(), String>) -> String {
    match rollback {
        Ok(()) => format!("{error} The original settings were restored."),
        Err(restore_error) => format!("{error} Automatic restore also failed: {restore_error}. Use the Restore original settings action."),
    }
}

fn validate_registry_backup(values: &[RegistryBackup], expected: &[(&str, &str)]) -> Result<(), String> {
    if values.len() != expected.len() {
        return Err("The saved Windows settings backup has an unexpected format.".into());
    }
    for (item, (key, name)) in values.iter().zip(expected.iter()) {
        if item.key != *key || item.name != *name {
            return Err("The saved Windows settings backup does not match the settings managed by Lio Hub.".into());
        }
        match (&item.reg_type, &item.data) {
            (Some(kind), Some(data))
                if kind == "REG_DWORD"
                    && data.strip_prefix("0x")
                        .and_then(|hex| u32::from_str_radix(hex, 16).ok())
                        .is_some() => {},
            (None, None) => {},
            _ => return Err("The saved Windows settings backup contains an invalid registry value.".into()),
        }
    }
    Ok(())
}

fn registry_restore(item: &RegistryBackup) -> Result<(),String> {
    if let (Some(kind),Some(data)) = (&item.reg_type,&item.data) {
        registry_write(&item.key,&item.name,kind,data)
    } else {
        let output=Command::new("reg.exe").args(["delete",&item.key,"/v",&item.name,"/f"]).output()
            .map_err(|e|format!("Couldn't restore a Windows gaming setting: {e}"))?;
        if !output.status.success() {
            let message=format!("{} {}", String::from_utf8_lossy(&output.stdout), String::from_utf8_lossy(&output.stderr));
            let lower=message.to_lowercase();
            if lower.contains("unable to find") || lower.contains("cannot find") { return Ok(()); }
            return Err(message.trim().to_string());
        }
        Ok(())
    }
}

pub fn game_mode_status(backup_path:&Path)->Result<GameModeStatus,String>{
    if !cfg!(windows){return Err("Windows Game Mode controls are available on Windows only.".into());}
    let values:Vec<_>=GAME_MODE_VALUES.iter().map(|(k,n)|registry_read(k,n)).collect::<Result<_,_>>()?;
    let enabled=values.len()==GAME_MODE_VALUES.len() && values.iter().all(|v|v.data.as_deref().is_some_and(|d|d=="0x1"||d=="1"));
    Ok(GameModeStatus{enabled,backed_up:backup_path.exists()})
}

pub fn game_mode_enable(backup_path:&Path)->Result<GameModeStatus,String>{
    if !cfg!(windows){return Err("Windows Game Mode controls are available on Windows only.".into());}
    if backup_path.exists() {
        let raw=read_bounded_backup(backup_path).map_err(|_|"The saved Game Mode backup could not be read or too large. No changes were made.".to_string())?;
        let existing:RegistryBackupSet=serde_json::from_slice(&raw).map_err(|_|"The saved Game Mode backup is damaged. No changes were made.".to_string())?;
        validate_registry_backup(&existing.values,&GAME_MODE_VALUES)?;
    } else {
        let values=GAME_MODE_VALUES.iter().map(|(k,n)|registry_read(k,n)).collect::<Result<Vec<_>,_>>()?;
        let backup=RegistryBackupSet{values};
        if let Some(parent)=backup_path.parent(){fs::create_dir_all(parent).map_err(|e|format!("Couldn't create the restore folder: {e}"))?;}
        let tmp=backup_path.with_extension("tmp");
        fs::write(&tmp,serde_json::to_vec(&backup).map_err(|e|e.to_string())?).map_err(|e|format!("Couldn't save the gaming settings backup: {e}"))?;
        fs::rename(tmp,backup_path).map_err(|e|format!("Couldn't finalize the gaming settings backup: {e}"))?;
    }
    for (key,name) in GAME_MODE_VALUES {
        if let Err(error)=registry_write(key,name,"REG_DWORD","1"){
            let rollback=game_mode_restore(backup_path).map(|_|());
            return Err(rollback_message(error,rollback));
        }
    }
    let verified=match game_mode_status(backup_path) {
        Ok(status) => status,
        Err(error) => {
            let rollback=game_mode_restore(backup_path).map(|_|());
            return Err(rollback_message(error,rollback));
        }
    };
    if !verified.enabled {
        let rollback=game_mode_restore(backup_path).map(|_|());
        return Err(rollback_message("Windows did not confirm that Game Mode was enabled.".into(),rollback));
    }
    Ok(verified)
}

#[derive(Debug, Serialize, Deserialize)]
struct RegistryBackupSet { values: Vec<RegistryBackup> }

pub fn game_mode_restore(backup_path:&Path)->Result<GameModeStatus,String>{
    let raw=read_bounded_backup(backup_path).map_err(|_|"No saved Game Mode settings backup was found.".to_string())?;
    let backup:RegistryBackupSet=serde_json::from_slice(&raw).map_err(|_|"The Game Mode backup is damaged.".to_string())?;
    validate_registry_backup(&backup.values, &GAME_MODE_VALUES)?;
    for item in &backup.values { registry_restore(item)?; }
    let verified: Vec<_> = GAME_MODE_VALUES.iter().map(|(k,n)|registry_read(k,n)).collect::<Result<_,_>>()?;
    for (saved,current) in backup.values.iter().zip(verified.iter()) {
        if saved.reg_type != current.reg_type || saved.data != current.data {
            return Err("Windows did not confirm the original Game Mode settings. The restore point was kept.".into());
        }
    }
    fs::remove_file(backup_path).map_err(|e|format!("Settings restored, but the backup could not be removed: {e}"))?;
    game_mode_status(backup_path)
}


const GAME_CAPTURE_VALUES: [(&str, &str); 2] = [
    (r"HKCU\System\GameConfigStore", "GameDVR_Enabled"),
    (r"HKCU\Software\Microsoft\Windows\CurrentVersion\GameDVR", "AppCaptureEnabled"),
];

#[derive(Debug, Clone, Serialize, PartialEq, Eq)]
pub struct CaptureStatus {
    pub background_capture_enabled: bool,
    pub backed_up: bool,
}

pub fn capture_status(backup_path: &Path) -> Result<CaptureStatus, String> {
    if !cfg!(windows) { return Err("Windows background capture controls are available on Windows only.".into()); }
    let values: Vec<_> = GAME_CAPTURE_VALUES.iter().map(|(k,n)| registry_read(k,n)).collect::<Result<_,_>>()?;
    let enabled = values.iter().any(|v| v.data.as_deref().is_some_and(|d| d == "0x1" || d == "1"));
    Ok(CaptureStatus { background_capture_enabled: enabled, backed_up: backup_path.exists() })
}

pub fn capture_disable(backup_path: &Path) -> Result<CaptureStatus, String> {
    if !cfg!(windows) { return Err("Windows background capture controls are available on Windows only.".into()); }
    if backup_path.exists() {
        let raw=read_bounded_backup(backup_path).map_err(|_|"The saved background capture backup could not be read or too large. No changes were made.".to_string())?;
        let existing:RegistryBackupSet=serde_json::from_slice(&raw).map_err(|_|"The saved background capture backup is damaged. No changes were made.".to_string())?;
        validate_registry_backup(&existing.values,&GAME_CAPTURE_VALUES)?;
    } else {
        let values = GAME_CAPTURE_VALUES.iter().map(|(k,n)| registry_read(k,n)).collect::<Result<Vec<_>,_>>()?;
        let backup = RegistryBackupSet { values };
        if let Some(parent) = backup_path.parent() { fs::create_dir_all(parent).map_err(|e| format!("Couldn't create the restore folder: {e}"))?; }
        let tmp = backup_path.with_extension("tmp");
        fs::write(&tmp, serde_json::to_vec(&backup).map_err(|e| e.to_string())?).map_err(|e| format!("Couldn't save the capture settings backup: {e}"))?;
        fs::rename(tmp, backup_path).map_err(|e| format!("Couldn't finalize the capture settings backup: {e}"))?;
    }
    for (key,name) in GAME_CAPTURE_VALUES {
        if let Err(error) = registry_write(key,name,"REG_DWORD","0") {
            let rollback = capture_restore(backup_path).map(|_|());
            return Err(rollback_message(error, rollback));
        }
    }
    let verified = match capture_status(backup_path) {
        Ok(status) => status,
        Err(error) => {
            let rollback = capture_restore(backup_path).map(|_|());
            return Err(rollback_message(error, rollback));
        }
    };
    if verified.background_capture_enabled {
        let rollback = capture_restore(backup_path).map(|_|());
        return Err(rollback_message("Windows did not confirm that background capture was disabled.".into(), rollback));
    }
    Ok(verified)
}

pub fn capture_restore(backup_path: &Path) -> Result<CaptureStatus, String> {
    let raw = read_bounded_backup(backup_path).map_err(|_| "No saved background capture backup was found or it is too large.".to_string())?;
    let backup: RegistryBackupSet = serde_json::from_slice(&raw).map_err(|_| "The background capture backup is damaged.".to_string())?;
    validate_registry_backup(&backup.values, &GAME_CAPTURE_VALUES)?;
    for item in &backup.values { registry_restore(item)?; }
    let verified_values: Vec<_> = GAME_CAPTURE_VALUES.iter().map(|(k,n)| registry_read(k,n)).collect::<Result<_,_>>()?;
    for (saved, current) in backup.values.iter().zip(verified_values.iter()) {
        if saved.reg_type != current.reg_type || saved.data != current.data {
            return Err("Windows did not confirm the original background capture settings. The restore point was kept.".into());
        }
    }
    fs::remove_file(backup_path).map_err(|e| format!("Settings restored, but the backup could not be removed: {e}"))?;
    capture_status(backup_path)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn bounded_backup_reader_rejects_oversized_data() {
        use std::io::Write;
        let path = std::env::temp_dir().join(format!("lio-hub-backup-test-{}.json", std::process::id()));
        let mut file = fs::File::create(&path).unwrap();
        file.write_all(&vec![b'x'; MAX_BACKUP_BYTES + 1]).unwrap();
        drop(file);
        assert!(read_bounded_backup(&path).is_err());
        fs::remove_file(path).unwrap();
    }

    #[test]
    fn power_plan_backup_must_reference_an_available_valid_plan() {
        let plans = vec![PowerPlan {
            guid: "381b4222-f694-41f0-9685-ff5bb260df2e".into(),
            name: "Balanced".into(),
            active: true,
        }];
        let valid = Backup { original_guid: plans[0].guid.clone() };
        assert!(validate_power_backup(&valid, &plans).is_ok());
        assert!(validate_power_backup(&Backup { original_guid: "not-a-guid".into() }, &plans).is_err());
        assert!(validate_power_backup(&Backup { original_guid: "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa".into() }, &plans).is_err());
        assert!(validate_power_backup(&Backup { original_guid: format!("x{}", plans[0].guid) }, &plans).is_err());
    }

    #[test]
    fn extracts_only_guid_shape_without_unicode_boundary_panics() {
        assert_eq!(extract_guid("Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e (Balanced)"), Some("381b4222-f694-41f0-9685-ff5bb260df2e".into()));
        assert_eq!(extract_guid("no plan listed"), None);
        assert_eq!(extract_guid("😀 scheme 381b4222-f694-41f0-9685-ff5bb260df2e"), Some("381b4222-f694-41f0-9685-ff5bb260df2e".into()));
    }

    #[test]
    fn registry_restore_rejects_tampered_targets_and_types() {
        let valid = RegistryBackup {
            key: GAME_MODE_VALUES[0].0.into(),
            name: GAME_MODE_VALUES[0].1.into(),
            reg_type: Some("REG_DWORD".into()),
            data: Some("0x1".into()),
        };
        assert!(validate_registry_backup(&[valid.clone(), RegistryBackup {
            key: GAME_MODE_VALUES[1].0.into(),
            name: GAME_MODE_VALUES[1].1.into(),
            reg_type: None,
            data: None,
        }], &GAME_MODE_VALUES).is_ok());

        let mut tampered = valid.clone();
        tampered.key = r"HKCU\\Software\\Microsoft\\Windows\\CurrentVersion\\Run".into();
        assert!(validate_registry_backup(&[tampered, valid.clone()], &GAME_MODE_VALUES).is_err());

        let mut bad_type = valid;
        bad_type.reg_type = Some("REG_SZ".into());
        assert!(validate_registry_backup(&[bad_type, RegistryBackup {
            key: GAME_MODE_VALUES[1].0.into(),
            name: GAME_MODE_VALUES[1].1.into(),
            reg_type: None,
            data: None,
        }], &GAME_MODE_VALUES).is_err());

        for malformed in ["", "x", "0x", "0x1x", "0x100000000", "0x-1"] {
            let invalid = RegistryBackup {
                key: GAME_MODE_VALUES[0].0.into(),
                name: GAME_MODE_VALUES[0].1.into(),
                reg_type: Some("REG_DWORD".into()),
                data: Some(malformed.into()),
            };
            let missing = RegistryBackup {
                key: GAME_MODE_VALUES[1].0.into(),
                name: GAME_MODE_VALUES[1].1.into(),
                reg_type: None,
                data: None,
            };
            assert!(validate_registry_backup(&[invalid, missing], &GAME_MODE_VALUES).is_err(),
                "malformed DWORD {malformed} must be rejected");
        }
    }

    #[test]
    fn registry_backup_round_trips_existing_and_missing_values() {
        let backup = RegistryBackupSet { values: vec![
            RegistryBackup { key: r"HKCU\Software\Example".into(), name: "Enabled".into(), reg_type: Some("REG_DWORD".into()), data: Some("0x1".into()) },
            RegistryBackup { key: r"HKCU\Software\Example".into(), name: "Missing".into(), reg_type: None, data: None },
        ] };
        let encoded = serde_json::to_vec(&backup).unwrap();
        let decoded: RegistryBackupSet = serde_json::from_slice(&encoded).unwrap();
        assert_eq!(decoded.values.len(), 2);
        assert_eq!(decoded.values[0].data.as_deref(), Some("0x1"));
        assert_eq!(decoded.values[1].reg_type, None);
    }
}
