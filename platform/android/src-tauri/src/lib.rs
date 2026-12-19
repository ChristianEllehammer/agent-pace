mod android_bridge;
mod commands;

#[cfg_attr(mobile, tauri::mobile_entry_point)]
pub fn run() {
    tauri::Builder::default()
        .invoke_handler(tauri::generate_handler![
            commands::home_dir,
            commands::platform_name,
            commands::read_file,
            commands::list_newest_jsonl,
            commands::run_command,
            commands::http_get,
            commands::get_secret,
            commands::set_secret,
            commands::delete_secret,
            commands::keychain_read,
            commands::read_app_state,
            commands::write_app_state,
        ])
        .run(tauri::generate_context!())
        .expect("error while running AgentPace");
}
