use std::collections::HashMap;
use std::fs::{self, File};
use std::io::{BufRead, BufReader, Read, Seek, SeekFrom, Write};
use std::path::{Path, PathBuf};
use std::process::{Command, Stdio};
use std::sync::mpsc;
use std::thread;
use std::time::{Duration, Instant, SystemTime, UNIX_EPOCH};

use serde::Serialize;
use tauri::{AppHandle, Emitter, Manager, WebviewUrl, WebviewWindowBuilder};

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

fn keyring_entry(key: &str) -> Result<keyring::Entry, String> {
    if key.is_empty() || key.len() > 256 {
        return Err("invalid secret key".to_string());
    }
    keyring::Entry::new("AgentPace", key).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn get_secret(key: String) -> Result<Option<String>, String> {
    let entry = keyring_entry(&key)?;
    match entry.get_password() {
        Ok(value) => Ok(Some(value)),
        Err(_) => Ok(None),
    }
}

#[tauri::command]
pub fn set_secret(key: String, value: String) -> Result<(), String> {
    if value.len() > 16_384 {
        return Err("secret too large".to_string());
    }
    let entry = keyring_entry(&key)?;
    entry.set_password(&value).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn delete_secret(key: String) -> Result<(), String> {
    let entry = keyring_entry(&key)?;
    let _ = entry.delete_credential();
    Ok(())
}

#[tauri::command]
pub fn keychain_read(service: String) -> Result<Option<String>, String> {
    if service != "Claude Code-credentials" {
        return Ok(None);
    }
    #[cfg(target_os = "macos")]
    {
        // Read-only lookup of Claude Code's generic password item, bounded by a timeout.
        let Ok(mut child) = Command::new("/usr/bin/security")
            .args(["find-generic-password", "-s", &service, "-w"])
            .stdin(Stdio::null())
            .stderr(Stdio::null())
            .stdout(Stdio::piped())
            .spawn()
        else {
            return Ok(None);
        };
        let deadline = Instant::now() + Duration::from_millis(2500);
        let mut done = false;
        loop {
            if let Ok(Some(_)) = child.try_wait() {
                done = true;
                break;
            }
            if Instant::now() >= deadline {
                break;
            }
            thread::sleep(Duration::from_millis(40));
        }
        if !done {
            let _ = child.kill();
            let _ = child.wait();
            return Ok(None);
        }
        let mut out = String::new();
        if let Some(mut stdout) = child.stdout.take() {
            let _ = stdout.read_to_string(&mut out);
        }
        let trimmed = out.trim().to_string();
        if trimmed.is_empty() {
            return Ok(None);
        }
        return Ok(Some(trimmed));
    }
    #[cfg(not(target_os = "macos"))]
    {
        let _ = service;
        Ok(None)
    }
}

fn state_path(app: &AppHandle) -> Result<PathBuf, String> {
    let dir = app.path().app_config_dir().map_err(|e| e.to_string())?;
    Ok(dir.join("agentpace-state.json"))
}

#[tauri::command]
pub fn read_app_state(app: AppHandle) -> Result<Option<String>, String> {
    let path = state_path(&app)?;
    if !path.exists() {
        return Ok(None);
    }
    let meta = fs::symlink_metadata(&path).map_err(|e| e.to_string())?;
    if !meta.file_type().is_file() || meta.len() > 2_097_152 {
        return Ok(None);
    }
    let bytes = fs::read(&path).map_err(|e| e.to_string())?;
    Ok(Some(String::from_utf8_lossy(&bytes).to_string()))
}

#[tauri::command]
pub fn write_app_state(app: AppHandle, data: String) -> Result<(), String> {
    if data.len() > 2_097_152 {
        return Err("app state too large".to_string());
    }
    let path = state_path(&app)?;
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
    if fs::rename(&tmp, &path).is_err() {
        let _ = fs::remove_file(&path);
        fs::rename(&tmp, &path).map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[tauri::command]
pub fn update_tray(app: AppHandle, title: String, tooltip: String) -> Result<(), String> {
    if let Some(tray) = app.tray_by_id("main") {
        let short_title: String = title.chars().take(64).collect();
        let short_tip: String = tooltip.chars().take(240).collect();
        let _ = tray.set_title(Some(short_title));
        let _ = tray.set_tooltip(Some(short_tip));
    }
    Ok(())
}

#[tauri::command]
pub fn show_main_window(app: AppHandle) -> Result<(), String> {
    if let Some(win) = app.get_webview_window("main") {
        let _ = win.show();
        let _ = win.unminimize();
        let _ = win.set_focus();
    }
    Ok(())
}

#[tauri::command]
pub fn open_widget_window(app: AppHandle, layout: String, account_id: Option<String>) -> Result<(), String> {
    let allowed_layouts = [
        "pace-bars",
        "dual-tiles",
        "twin-rings",
        "countdown-timeline",
        "compact-stack",
        "all-in-one",
    ];
    if !allowed_layouts.contains(&layout.as_str()) {
        return Err("unknown layout".to_string());
    }
    let account: String = account_id
        .unwrap_or_default()
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || *c == '-' || *c == '_')
        .take(64)
        .collect();
    let label = if account.is_empty() {
        format!("widget-{layout}")
    } else {
        format!("widget-{layout}-{account}")
    };
    if let Some(existing) = app.get_webview_window(&label) {
        let _ = existing.show();
        let _ = existing.unminimize();
        let _ = existing.set_focus();
        return Ok(());
    }
    let query = if account.is_empty() {
        format!("index.html?surface=widget&layout={layout}")
    } else {
        format!("index.html?surface=widget&layout={layout}&account={account}")
    };
    let window = WebviewWindowBuilder::new(&app, label, WebviewUrl::App(query.into()))
        .title("AgentPace Widget")
        .inner_size(500.0, 380.0)
        .min_inner_size(260.0, 140.0)
        .resizable(true)
        .decorations(false)
        .transparent(true)
        .always_on_top(true)
        .skip_taskbar(true)
        .shadow(false)
        .build()
        .map_err(|e| e.to_string())?;
    let _ = window.set_focus();
    let _ = app.emit("agentpace-widget-opened", ());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(name: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!("agentpace-test-{}-{}-{}", name, std::process::id(), mtime_ms(&fs::metadata(".").unwrap()) as u64));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn expands_tilde_paths() {
        let home = home_dir_string();
        assert_eq!(expand_tilde("~"), home);
        assert_eq!(expand_tilde("~/.codex"), format!("{}/.codex", home.trim_end_matches('/')));
        assert_eq!(expand_tilde("/tmp/x"), "/tmp/x");
    }

    #[test]
    fn reads_bounded_files_and_tails() {
        let dir = temp_dir("read");
        let path = dir.join("sample.jsonl");
        fs::write(&path, "0123456789").unwrap();
        let full = read_limited_string(&path, 100, false).unwrap();
        assert_eq!(full.text, "0123456789");
        assert!(full.mtime_ms > 0.0);
        assert!(read_limited_string(&path, 5, false).is_none());
        let tail = read_limited_string(&path, 4, true).unwrap();
        assert_eq!(tail.text, "6789");
        fs::remove_dir_all(&dir).unwrap();
    }

    #[cfg(unix)]
    #[test]
    fn rejects_symlinks_and_group_writable_files() {
        use std::os::unix::fs::{symlink, PermissionsExt};
        let dir = temp_dir("trust");
        let real = dir.join("real.jsonl");
        fs::write(&real, "ok").unwrap();
        let link = dir.join("link.jsonl");
        symlink(&real, &link).unwrap();
        assert!(read_limited_string(&link, 100, false).is_none());

        let loose = dir.join("loose.jsonl");
        fs::write(&loose, "ok").unwrap();
        fs::set_permissions(&loose, fs::Permissions::from_mode(0o666)).unwrap();
        assert!(read_limited_string(&loose, 100, false).is_none());
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn picks_newest_jsonl_and_respects_age() {
        let dir = temp_dir("newest");
        let nested = dir.join("2026").join("12").join("19");
        fs::create_dir_all(&nested).unwrap();
        let older = nested.join("a.jsonl");
        let newer = nested.join("b.jsonl");
        fs::write(&older, "{}").unwrap();
        fs::write(&newer, "{}").unwrap();
        fs::write(nested.join("ignored.txt"), "{}").unwrap();
        let now = SystemTime::now().duration_since(UNIX_EPOCH).unwrap().as_millis() as f64;
        let old_time = UNIX_EPOCH + Duration::from_millis((now - 60_000.0) as u64);
        // Set explicit modification times so the assertion is deterministic.
        let f = fs::OpenOptions::new().write(true).open(&older).unwrap();
        f.set_modified(old_time).unwrap();
        let result = list_newest_jsonl(dir.to_string_lossy().to_string(), None, Some(now), None).unwrap().unwrap();
        assert!(result.path.ends_with("b.jsonl"), "got {}", result.path);
        let fresh_only = list_newest_jsonl(
            dir.to_string_lossy().to_string(),
            None,
            Some(now),
            Some(30_000.0),
        )
        .unwrap()
        .unwrap();
        assert!(fresh_only.path.ends_with("b.jsonl"));
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn rejects_dangerous_http_inputs_without_network() {
        let none = |url: &str| http_get(url.to_string(), HashMap::new(), Some(500), None, None).unwrap().is_none();
        assert!(none("http://api.github.com/copilot_internal/user"));
        assert!(none("https://evil.example/steal"));
        assert!(none("https://user:pass@api.github.com/x"));
        assert!(none("https://api.github.com:8443/x"));
        assert!(none("not a url"));
    }

    #[test]
    fn validates_headers_and_binaries() {
        assert!(valid_header("User-Agent", "AgentPace/1.0"));
        assert!(!valid_header("Bad Header", "x"));
        assert!(!valid_header("X-Test", "bad\r\nvalue"));
        assert!(resolve_binary("not-a-real-binary").is_none());
        assert!(resolve_binary("sh").is_none());
    }
}
