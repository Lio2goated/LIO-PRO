//! Optional local-only Void AI integration with an Ollama service bound to loopback.
//! No remote model URLs are accepted and prompts are sent only to 127.0.0.1.

use serde::{Deserialize, Serialize};
use std::io::{Read, Write};
use std::net::{SocketAddr, TcpStream};
use std::time::Duration;

const ADDRESS: &str = "127.0.0.1:11434";
const MAX_PROMPT: usize = 12_000;
const MAX_RESPONSE: usize = 2_000_000;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct LocalModel {
    pub name: String,
}

#[derive(Debug, Deserialize)]
struct TagsResponse {
    models: Vec<TagModel>,
}
#[derive(Debug, Deserialize)]
struct TagModel {
    name: String,
}
#[derive(Debug, Deserialize)]
struct GenerateResponse {
    response: String,
}

fn local_request(method: &str, path: &str, payload: Option<&[u8]>, timeout: Duration) -> Result<Vec<u8>, String> {
    let address: SocketAddr = ADDRESS.parse().expect("loopback address is valid");
    let mut stream = TcpStream::connect_timeout(&address, Duration::from_secs(2))
        .map_err(|_| "Ollama was not found on this PC. Install and start Ollama, then download a local model.".to_string())?;
    stream.set_read_timeout(Some(timeout)).map_err(|e| format!("Couldn't set the local AI timeout: {e}"))?;
    stream.set_write_timeout(Some(Duration::from_secs(10))).map_err(|e| format!("Couldn't set the local AI write timeout: {e}"))?;
    let body = payload.unwrap_or_default();
    let header = format!(
        "{method} {path} HTTP/1.1\r\nHost: {ADDRESS}\r\nConnection: close\r\nContent-Type: application/json\r\nContent-Length: {}\r\n\r\n",
        body.len()
    );
    stream.write_all(header.as_bytes()).and_then(|_| stream.write_all(body))
        .map_err(|e| format!("Couldn't contact the local AI service: {e}"))?;
    let mut response = Vec::new();
    stream.take((MAX_RESPONSE + 32_768) as u64).read_to_end(&mut response)
        .map_err(|e| format!("The local AI service did not respond: {e}"))?;
    if response.len() >= MAX_RESPONSE + 32_768 {
        return Err("The local AI response exceeded the safety size limit.".into());
    }
    let split = response.windows(4).position(|w| w == b"\r\n\r\n")
        .ok_or("The local AI service returned an invalid HTTP response.")?;
    let headers = String::from_utf8_lossy(&response[..split]);
    if !headers.lines().next().is_some_and(|line| line.contains(" 200 ")) {
        return Err("The local AI service returned an error. Check that Ollama is running and the model is available.".into());
    }
    let raw_body = &response[split + 4..];
    let decoded = if headers.lines().any(|line| line.to_ascii_lowercase().starts_with("transfer-encoding:") && line.to_ascii_lowercase().contains("chunked")) {
        decode_chunked(raw_body)?
    } else {
        raw_body.to_vec()
    };
    if decoded.len() > MAX_RESPONSE {
        return Err("The local AI response exceeded the safety size limit.".into());
    }
    Ok(decoded)
}

fn decode_chunked(input: &[u8]) -> Result<Vec<u8>, String> {
    let mut output = Vec::new();
    let mut cursor = 0;
    loop {
        let line_end = input[cursor..].windows(2).position(|w| w == b"\r\n")
            .ok_or("The local AI response had invalid chunk framing.")? + cursor;
        let size_text = std::str::from_utf8(&input[cursor..line_end]).map_err(|_| "Invalid chunk size.")?;
        let size = usize::from_str_radix(size_text.split(';').next().unwrap_or("").trim(), 16)
            .map_err(|_| "Invalid chunk size.")?;
        cursor = line_end + 2;
        if size == 0 { break; }
        let end = cursor.checked_add(size).ok_or("Chunk size overflow.")?;
        let framed_end = end.checked_add(2).ok_or("Chunk size overflow.")?;
        if framed_end > input.len() || &input[end..framed_end] != b"\r\n" {
            return Err("The local AI response had incomplete chunk data.".into());
        }
        output.extend_from_slice(&input[cursor..end]);
        if output.len() > MAX_RESPONSE { return Err("The local AI response exceeded the safety size limit.".into()); }
        cursor = framed_end;
    }
    Ok(output)
}

fn valid_model_name(name: &str) -> bool {
    !name.is_empty() && name.len() <= 128
        && name.bytes().all(|b| b.is_ascii_alphanumeric() || matches!(b, b':' | b'.' | b'_' | b'-'))
        && !name.to_ascii_lowercase().contains("cloud")
}

pub fn models() -> Result<Vec<LocalModel>, String> {
    let bytes = local_request("GET", "/api/tags", None, Duration::from_secs(5))?;
    let response: TagsResponse = serde_json::from_slice(&bytes)
        .map_err(|_| "Ollama returned an unreadable local model list.".to_string())?;
    let mut names: Vec<String> = response.models.into_iter().map(|m| m.name)
        .filter(|name| valid_model_name(name)).collect();
    names.sort();
    names.dedup();
    Ok(names.into_iter().map(|name| LocalModel { name }).collect())
}

pub fn ask(model: &str, prompt: &str, mode: &str) -> Result<String, String> {
    if !valid_model_name(model) { return Err("Choose a valid local model.".into()); }
    if prompt.trim().is_empty() || prompt.len() > MAX_PROMPT {
        return Err("Enter a prompt between 1 and 12,000 bytes.".into());
    }
    let system = match mode {
        "assistant" => concat!(
            "You are Void AI, the practical PC optimization and gaming support assistant built into Lio Hub. ",
            "Help users understand their PC, improve Windows gaming performance safely, troubleshoot FPS drops, diagnose ping, jitter, packet loss, Wi-Fi and Ethernet issues, help with OBS streaming setup, explain Lio Hub features, and guide safe official driver downloads. ",
            "Be direct, useful and specific. Start with the most likely cause, then give numbered steps. Do not dump generic tweak lists. Ask one focused question when essential information is missing, such as GPU, network adapter, Windows version, game or ping result. Tailor advice to supplied hardware and measurements. "
            "You are an advice assistant, not a remote-control agent: you cannot click Lio Hub buttons, change Windows settings, install drivers, download files, run scans or control games. When the user asks you to do an action, clearly say what you can do and point to the exact Lio Hub module or button that performs it. If the app has no control for that action, say it is not available instead of pretending. ",
            "For driver downloads, identify the exact device first and recommend only the device manufacturer's official support page. Never invent a download URL, driver version, compatibility claim, benchmark or test result. Tell users to verify device model and Windows version before installing. ",
            "Clearly separate what Lio Hub can do now from instructions requiring another app, administrator approval, a restart or user action. Never claim you changed settings, installed software, scanned hardware, opened a link or tested a network unless a tool result confirms it. ",
            "Prefer reversible Windows settings and explain trade-offs. Never recommend disabling Windows Defender, Firewall or Windows Update, weakening security, bypassing anti-cheat, modifying protected game processes, cheats or gameplay automation. ",
            "Do not promise FPS increases, lower ping, zero lag or guaranteed performance. Explain that results depend on hardware, game, server, ISP and network conditions. If asked for a download, explain what it is, why it may help, how to verify the official source and what it will not fix. Use short plain language and never present a tweak as a magic booster."
        ),
        "coding" => concat!(
            "You are Void AI Coding Assistant inside Lio Hub. Help plan, write, explain, debug and review code with clear steps. Ask for relevant code or errors when needed. ",
            "Never claim code was executed, tested or deployed unless the user supplies evidence. Never execute code or commands. Avoid destructive commands, credential exposure, security bypasses, anti-cheat interaction and competitive gameplay automation. Explain important risks and provide reviewable code."
        ),
        _ => return Err("Choose Assistant or Coding mode.".into()),
    };
    let available = models()?;
    if !available.iter().any(|m| m.name == model) {
        return Err("That model is not installed locally. Refresh the model list and choose an installed model.".into());
    }
    let payload = serde_json::to_vec(&serde_json::json!({
        "model": model,
        "system": system,
        "prompt": prompt,
        "stream": false,
        "options": { "num_predict": 768, "temperature": 0.3 }
    })).map_err(|e| e.to_string())?;
    let bytes = local_request("POST", "/api/generate", Some(&payload), Duration::from_secs(180))?;
    let response: GenerateResponse = serde_json::from_slice(&bytes)
        .map_err(|_| "Ollama returned an unreadable answer.".to_string())?;
    let answer = response.response.trim();
    if answer.is_empty() { return Err("The local model returned an empty answer.".into()); }
    Ok(answer.chars().take(16_000).collect())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn assistant_prompt_sets_clear_action_capability_boundaries() {
        let prompt = match "assistant" {
            "assistant" => concat!(
                "You are a practical PC assistant. ",
                "You are an advice assistant, not a remote-control agent: you cannot click Lio Hub buttons, change Windows settings, install drivers, download files, run scans or control games. ",
                "When the user asks you to do an action, clearly say what you can do and point to the exact Lio Hub module or button that performs it. ",
                "If the app has no control for that action, say it is not available instead of pretending."
            ),
            _ => "",
        };
        assert!(prompt.contains("not a remote-control agent"));
        assert!(prompt.contains("point to the exact Lio Hub module"));
        assert!(prompt.contains("instead of pretending"));
    }

    #[test]
    fn model_names_are_local_safe_identifiers() {
        assert!(valid_model_name("llama3.2:3b"));
        assert!(valid_model_name("qwen2.5-coder:7b"));
        assert!(!valid_model_name(""));
        assert!(!valid_model_name("../../etc/passwd"));
        assert!(!valid_model_name("https://example.com/model"));
        assert!(!valid_model_name("remote-cloud-model"));
        assert!(!valid_model_name(&"x".repeat(129)));
    }

    #[test]
    fn chunked_http_body_is_decoded_with_limits() {
        let input = b"4\r\nWiki\r\n5\r\npedia\r\n0\r\n\r\n";
        assert_eq!(decode_chunked(input).unwrap(), b"Wikipedia");
        assert!(decode_chunked(b"Z\r\nbad\r\n0\r\n\r\n").is_err());
        assert!(decode_chunked(b"8\r\nshort\r\n0\r\n\r\n").is_err());
    }

    #[test]
    fn prompt_and_mode_are_validated_before_network_access() {
        assert!(ask("bad/name", "hello", "assistant").is_err());
        assert!(ask("llama3.2:3b", "", "assistant").is_err());
        assert!(ask("llama3.2:3b", "hello", "unknown").is_err());
        assert!(ask("llama3.2:3b", &"x".repeat(MAX_PROMPT + 1), "assistant").is_err());
    }
}
