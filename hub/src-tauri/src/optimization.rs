//! Reversible Windows power-plan selection. No registry edits or elevated commands.
use serde::{Deserialize, Serialize};
use std::{fs, path::Path, process::Command};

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

pub fn apply(guid:&str, backup_path:&Path)->Result<Vec<PowerPlan>,String>{
    let current_plans=plans()?;
    let chosen=current_plans.iter().find(|p|p.guid==guid).ok_or("That power plan is not available on this PC.")?;
    let active=current_plans.iter().find(|p|p.active).ok_or("Couldn't identify the current power plan.")?;
    if chosen.active{return Ok(current_plans);}
    if !backup_path.exists(){save_backup(backup_path,&active.guid)?;}
    run_powercfg(&["/setactive",&chosen.guid])?;
    plans()
}

pub fn restore(backup_path:&Path)->Result<Vec<PowerPlan>,String>{
    let raw=fs::read(backup_path).map_err(|_|"No saved power-plan restore point was found.".to_string())?;
    let backup:Backup=serde_json::from_slice(&raw).map_err(|_|"The saved power-plan restore point is damaged.".to_string())?;
    let current_plans=plans()?;
    let original=current_plans.iter().find(|p|p.guid==backup.original_guid).ok_or("The original power plan is no longer available on this PC.")?;
    run_powercfg(&["/setactive",&original.guid])?;
    fs::remove_file(backup_path).map_err(|e|format!("Restored the plan, but couldn't remove the old restore point: {e}"))?;
    plans()
}

#[cfg(test)]
mod tests{
    use super::*;
    #[test] fn extracts_only_guid_shape(){
        assert_eq!(extract_guid("Power Scheme GUID: 381b4222-f694-41f0-9685-ff5bb260df2e (Balanced)"),Some("381b4222-f694-41f0-9685-ff5bb260df2e".into()));
        assert_eq!(extract_guid("no plan listed"),None);
    }
}
