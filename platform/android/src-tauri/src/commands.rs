use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::Serialize;
use tauri::{AppHandle, Manager};

const ALLOWED_HOSTS: &[&str] = &["api.anthropic.com", "api.github.com", "openrouter.ai"];
const ALLOWED_BINARIES: &[&str] = &["codex", "agy", "gh"];
const ALLOWED_ENV_KEYS: &[&str] = &["CODEX_HOME", "GH_CONFIG_DIR"];

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FileReadResult {
    pub text: String,
    pub mtime_ms: f64,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct FileStatResult {
    pub path: String,
    pub mtime_ms: f64,
}

#[derive(Serialize)]
pub struct HttpResponse {
    pub status: u16,
    pub body: String,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct CommandResult {
    pub stdout: String,
    pub code: i32,
}

fn home_dir_string() -> String {
    std::env::var("HOME")
        .or_else(|_| std::env::var("USERPROFILE"))
        .unwrap_or_else(|_| ".".to_string())
}

fn expand_tilde(path: &str) -> String {
    let trimmed = path.trim();
    let home = home_dir_string();
    if trimmed == "~" {
        return home;
    }
    if let Some(rest) = trimmed.strip_prefix("~/").or_else(|| trimmed.strip_prefix("~\\")) {
        return format!("{}/{}", home.trim_end_matches(['/', '\\']), rest);
    }
    trimmed.to_string()
}

fn mtime_ms(meta: &fs::Metadata) -> f64 {
    meta.modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_secs_f64() * 1000.0)
        .unwrap_or(0.0)
}

#[cfg(unix)]
fn trusted_metadata(meta: &fs::Metadata) -> bool {
    use std::os::unix::fs::MetadataExt;
    let mode = meta.mode();
    if mode & 0o022 != 0 {
        return false;
    }
    let uid = meta.uid();
    uid == 0 || uid == unsafe { libc::geteuid() }
}

#[cfg(not(unix))]
fn trusted_metadata(_meta: &fs::Metadata) -> bool {
    true
}

fn read_limited_string(path: &Path, max_bytes: usize, tail: bool) -> Option<FileReadResult> {
    let meta = fs::symlink_metadata(path).ok()?;
    if !meta.file_type().is_file() || !trusted_metadata(&meta) {
        return None;
    }
    let len = meta.len();
    if !tail && len > max_bytes as u64 {
        return None;
    }
    let mut file = File::open(path).ok()?;
    if tail && len > max_bytes as u64 {
        file.seek(SeekFrom::Start(len - max_bytes as u64)).ok()?;
    }
    let mut buf = Vec::new();
    file.take(max_bytes as u64).read_to_end(&mut buf).ok()?;
    let text = String::from_utf8_lossy(&buf).to_string();
    Some(FileReadResult {
        text,
        mtime_ms: mtime_ms(&meta),
    })
}

#[tauri::command]
pub fn home_dir() -> String {
    home_dir_string()
}

#[tauri::command]
pub fn platform_name() -> String {
    std::env::consts::OS.to_string()
}

#[tauri::command]
pub fn read_file(path: String, max_bytes: Option<usize>, tail: Option<bool>) -> Result<Option<FileReadResult>, String> {
    let resolved = PathBuf::from(expand_tilde(&path));
    if !resolved.is_absolute() {
        return Ok(None);
    }
    let max = max_bytes.unwrap_or(1_048_576).clamp(1, 4_194_304);
    Ok(read_limited_string(&resolved, max, tail.unwrap_or(false)))
}

fn walk_jsonl(dir: &Path, depth: usize, counter: &mut usize, best: &mut Option<FileStatResult>, min_mtime: Option<f64>) {
    if depth > 6 || *counter > 20_000 {
        return;
    }
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    for entry in entries.flatten() {
        *counter += 1;
        if *counter > 20_000 {
            break;
        }
        let name = entry.file_name();
        let name_str = name.to_string_lossy();
        if name_str.starts_with('.') {
            continue;
        }
        let path = entry.path();
        let Ok(meta) = fs::symlink_metadata(&path) else {
            continue;
        };
        if meta.file_type().is_symlink() {
            continue;
        }
        if meta.is_dir() {
            walk_jsonl(&path, depth + 1, counter, best, min_mtime);
            continue;
        }
        if path.extension().and_then(|e| e.to_str()) != Some("jsonl") {
            continue;
        }
        if !trusted_metadata(&meta) {
            continue;
        }
        let mt = mtime_ms(&meta);
        if let Some(min) = min_mtime {
            if mt < min {
                continue;
            }
        }
        let better = best.as_ref().map(|b| mt > b.mtime_ms).unwrap_or(true);
        if better {
            *best = Some(FileStatResult {
                path: path.to_string_lossy().to_string(),
                mtime_ms: mt,
            });
        }
    }
}

#[tauri::command]
pub fn list_newest_jsonl(
    root: String,
    recent_days: Option<u32>,
    now_ms: Option<f64>,
    max_age_ms: Option<f64>,
) -> Result<Option<FileStatResult>, String> {
    use chrono::{Datelike, Duration as ChronoDuration, Local, TimeZone};
    let root_path = PathBuf::from(expand_tilde(&root));
    if !root_path.is_absolute() {
        return Ok(None);
    }
    let now = now_ms.unwrap_or_else(|| {
        SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_secs_f64() * 1000.0)
            .unwrap_or(0.0)
    });
    let min_mtime = max_age_ms.map(|age| now - age);
    let mut best: Option<FileStatResult> = None;
    let mut counter = 0usize;

    if let Some(days) = recent_days {
        let local_now = Local
            .timestamp_millis_opt(now as i64)
            .single()
            .unwrap_or_else(Local::now);
        for offset in 0..days.min(14) {
            let day = local_now - ChronoDuration::days(offset as i64);
            let path = root_path
                .join(format!("{:04}", day.year()))
                .join(format!("{:02}", day.month()))
                .join(format!("{:02}", day.day()));
            if path.is_dir() {
                walk_jsonl(&path, 0, &mut counter, &mut best, min_mtime);
            }
        }
    } else if root_path.is_dir() {
        walk_jsonl(&root_path, 0, &mut counter, &mut best, min_mtime);
    }
    Ok(best)
}

#[cfg(unix)]
fn binary_trusted(path: &Path) -> bool {
    use std::os::unix::fs::PermissionsExt;
    let Ok(real) = fs::canonicalize(path) else {
        return false;
    };
    let Ok(meta) = fs::metadata(&real) else {
        return false;
    };
    meta.is_file() && meta.permissions().mode() & 0o111 != 0 && trusted_metadata(&meta)
}

fn resolve_binary(name: &str) -> Option<PathBuf> {
    if !ALLOWED_BINARIES.contains(&name) {
        return None;
    }
    let path_var = std::env::var_os("PATH").unwrap_or_default();
    let mut dirs: Vec<PathBuf> = std::env::split_paths(&path_var).collect();
    if cfg!(unix) {
        for extra in ["/usr/local/bin", "/opt/homebrew/bin", "/usr/bin", "/bin"] {
            dirs.push(PathBuf::from(extra));
        }
    }
    let exts: &[&str] = if cfg!(windows) { &["exe", "cmd", "bat", ""] } else { &[""] };
    for dir in dirs {
        for ext in exts {
            let candidate = if ext.is_empty() {
                dir.join(name)
            } else {
                dir.join(format!("{name}.{ext}"))
            };
            if !candidate.is_file() {
                continue;
            }
            #[cfg(unix)]
            if !binary_trusted(&candidate) {
                continue;
            }
            return Some(candidate);
        }
    }
    None
}

#[tauri::command]
pub fn run_command(
    binary: String,
    args: Vec<String>,
    stdin: Option<String>,
    timeout_ms: Option<u64>,
    env: Option<HashMap<String, String>>,
    stop_when_needle: Option<String>,
) -> Result<Option<CommandResult>, String> {
    let Some(resolved) = resolve_binary(&binary) else {
        return Ok(None);
    };
    // Arguments are fixed by the fetcher, but reject control characters defensively.
    if args.iter().any(|a| a.chars().any(|c| c.is_control())) {
        return Ok(None);
    }
    let timeout = Duration::from_millis(timeout_ms.unwrap_or(6000).clamp(500, 15_000));
    let needle = stop_when_needle.filter(|n| !n.is_empty() && n.len() < 128);

    let mut cmd = if cfg!(windows)
        && matches!(
            resolved.extension().and_then(|e| e.to_str()),
            Some("cmd") | Some("bat")
        )
    {
        let mut c = Command::new("cmd");
        c.arg("/C").arg(&resolved);
        c.args(&args);
        c
    } else {
        let mut c = Command::new(&resolved);
        c.args(&args);
        c
    };
    cmd.stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null());
    if let Some(envs) = env {
        for (key, value) in envs {
            if ALLOWED_ENV_KEYS.contains(&key.as_str()) && !value.chars().any(|c| c.is_control()) {
                cmd.env(key, expand_tilde(&value));
            }
        }
    }

    let mut child = match cmd.spawn() {
        Ok(c) => c,
        Err(_) => return Ok(None),
    };
    if let Some(input) = stdin {
        if input.len() <= 16_384 {
            if let Some(mut si) = child.stdin.take() {
                let _ = si.write_all(input.as_bytes());
                let _ = si.flush();
            }
        }
    } else {
        drop(child.stdin.take());
    }
    let Some(stdout) = child.stdout.take() else {
        let _ = child.kill();
        return Ok(None);
    };

    let (tx, rx) = mpsc::channel::<(String, bool)>();
    thread::spawn(move || {
        let reader = BufReader::new(stdout);
        for line in reader.lines().map_while(Result::ok) {
            let stop = needle
                .as_ref()
                .map(|n| line.contains(n.as_str()))
                .unwrap_or(false);
            let failed = tx.send((line, stop)).is_err();
            if stop || failed {
                break;
            }
        }
    });

    let deadline = Instant::now() + timeout;
    let mut out = String::new();
    let mut stopped = false;
    let mut timed_out = false;
    loop {
        let remaining = deadline.saturating_duration_since(Instant::now());
        if remaining.is_zero() {
            timed_out = true;
            break;
        }
        match rx.recv_timeout(remaining) {
            Ok((line, stop)) => {
                if out.len() + line.len() > 524_288 {
                    break;
                }
                out.push_str(&line);
                out.push('\n');
                if stop {
                    stopped = true;
                    break;
                }
            }
            Err(mpsc::RecvTimeoutError::Timeout) => {
                timed_out = true;
                break;
            }
            Err(mpsc::RecvTimeoutError::Disconnected) => break,
        }
    }
    if stopped || timed_out {
        let _ = child.kill();
    }
    let code = child.wait().ok().and_then(|s| s.code()).unwrap_or(-1);
    Ok(Some(CommandResult { stdout: out, code }))
}

fn valid_header(name: &str, value: &str) -> bool {
    if name.is_empty() || name.len() > 128 || value.len() > 8192 {
        return false;
    }
    let name_ok = name.bytes().all(|b| {
        b.is_ascii_alphanumeric()
            || matches!(
                b,
                b'!' | b'#' | b'$' | b'%' | b'&' | b'\'' | b'*' | b'+' | b'-' | b'.' | b'^' | b'_' | b'`' | b'|' | b'~'
            )
    });
    let value_ok = value
        .chars()
        .all(|c| c == '\t' || (' '..='~').contains(&c));
    name_ok && value_ok
}

#[tauri::command]
pub fn http_get(
    url: String,
    headers: HashMap<String, String>,
    timeout_ms: Option<u64>,
    bearer_token: Option<String>,
    max_bytes: Option<usize>,
) -> Result<Option<HttpResponse>, String> {
    let parsed = match url::Url::parse(&url) {
        Ok(u) => u,
        Err(_) => return Ok(None),
    };
    if parsed.scheme() != "https" {
        return Ok(None);
    }
    if parsed.port().is_some() && parsed.port() != Some(443) {
        return Ok(None);
    }
    if !parsed.username().is_empty() || parsed.password().is_some() {
        return Ok(None);
    }
    let Some(host) = parsed.host_str() else {
        return Ok(None);
    };
    if !ALLOWED_HOSTS.contains(&host) {
        return Ok(None);
    }
    let max = max_bytes.unwrap_or(131_072).clamp(1, 2_097_152);
    let timeout = Duration::from_millis(timeout_ms.unwrap_or(8000).clamp(500, 30_000));
    let client = match reqwest::blocking::Client::builder()
        .timeout(timeout)
        .redirect(reqwest::redirect::Policy::none())
        .build()
    {
        Ok(c) => c,
        Err(_) => return Ok(None),
    };
    let mut req = client.get(parsed);
    for (k, v) in headers {
        if valid_header(&k, &v) {
            req = req.header(k, v);
        }
    }
    if let Some(token) = bearer_token {
        if token.len() <= 8192 && !token.chars().any(|c| c == '\r' || c == '\n') {
            req = req.header(reqwest::header::AUTHORIZATION, format!("Bearer {token}"));
        }
    }
    let resp = match req.send() {
        Ok(r) => r,
        Err(_) => return Ok(None),
    };
    let status = resp.status().as_u16();
    if let Some(len) = resp.content_length() {
        if len as usize > max {
            return Ok(None);
        }
    }
    let mut buf = Vec::new();
    if resp.take((max + 1) as u64).read_to_end(&mut buf).is_err() || buf.len() > max {
        return Ok(None);
    }
    Ok(Some(HttpResponse {
        status,
        body: String::from_utf8_lossy(&buf).to_string(),
    }))
}

#[tauri::command]
pub fn get_secret(key: String) -> Result<Option<String>, String> {
    if key.is_empty() || key.len() > 256 {
        return Err("invalid secret key".to_string());
    }
    crate::android_bridge::secret_call("get", &key, None)
}

#[tauri::command]
pub fn set_secret(key: String, value: String) -> Result<(), String> {
    if key.is_empty() || key.len() > 256 || value.len() > 16_384 {
        return Err("invalid secret".to_string());
    }
    crate::android_bridge::secret_call("set", &key, Some(&value)).map(|_| ())
}

#[tauri::command]
pub fn delete_secret(key: String) -> Result<(), String> {
    if key.is_empty() || key.len() > 256 {
        return Err("invalid secret key".to_string());
    }
    crate::android_bridge::secret_call("delete", &key, None).map(|_| ())
}

#[tauri::command]
pub fn keychain_read(_service: String) -> Result<Option<String>, String> {
    Ok(None)
}

fn state_paths(app: &AppHandle) -> Vec<PathBuf> {
    let mut paths: Vec<PathBuf> = Vec::new();
    let candidates = [
        app.path().app_data_dir().ok(),
        app.path().app_config_dir().ok(),
        app.path().app_local_data_dir().ok(),
    ];
    for dir in candidates.into_iter().flatten() {
        let path = dir.join("agentpace-state.json");
        if !paths.contains(&path) {
            paths.push(path);
        }
    }
    paths
}

#[tauri::command]
pub fn read_app_state(app: AppHandle) -> Result<Option<String>, String> {
    for path in state_paths(&app) {
        if !path.exists() {
            continue;
        }
        let Ok(meta) = fs::symlink_metadata(&path) else {
            continue;
        };
        if !meta.file_type().is_file() || meta.len() > 2_097_152 {
            continue;
        }
        if let Ok(bytes) = fs::read(&path) {
            return Ok(Some(String::from_utf8_lossy(&bytes).to_string()));
        }
    }
    Ok(None)
}

fn write_one_state(path: &Path, data: &str) -> Result<(), String> {
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).map_err(|e| e.to_string())?;
    }
    let tmp = path.with_extension("json.tmp");
    {
        let mut options = fs::OpenOptions::new();
        options.create(true).truncate(true).write(true);
        #[cfg(unix)]
        {
            use std::os::unix::fs::OpenOptionsExt;
            options.mode(0o600);
        }
        let mut file = options.open(&tmp).map_err(|e| e.to_string())?;
        file.write_all(data.as_bytes()).map_err(|e| e.to_string())?;
        file.sync_all().map_err(|e| e.to_string())?;
    }
    if fs::rename(&tmp, path).is_err() {
        let _ = fs::remove_file(path);
        fs::rename(&tmp, path).map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[tauri::command]
pub fn write_app_state(app: AppHandle, data: String) -> Result<(), String> {
    if data.len() > 2_097_152 {
        return Err("app state too large".to_string());
    }
    let mut wrote = false;
    let mut last_err: Option<String> = None;
    for path in state_paths(&app) {
        match write_one_state(&path, &data) {
            Ok(()) => wrote = true,
            Err(err) => last_err = Some(err),
        }
    }
    if !wrote {
        return Err(last_err.unwrap_or_else(|| "could not write app state".to_string()));
    }
    let _ = crate::android_bridge::refresh_widgets();
    Ok(())
}
