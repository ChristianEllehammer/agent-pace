mod commands;

use std::time::Duration;

use tauri::menu::{Menu, MenuItem, PredefinedMenuItem};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{Emitter, Manager, PhysicalPosition, WindowEvent};

fn show_main(app: &tauri::AppHandle) {
    if let Some(win) = app.get_webview_window("main") {
        let _ = win.show();
        let _ = win.unminimize();
        let _ = win.set_focus();
    }
}

fn toggle_tray(app: &tauri::AppHandle, position: Option<PhysicalPosition<f64>>) {
    let Some(win) = app.get_webview_window("tray") else {
        return;
    };
    let visible = win.is_visible().unwrap_or(false);
    if visible {
        let _ = win.hide();
        return;
    }
    if let Some(pos) = position {
        let width = win.outer_size().map(|s| s.width as f64).unwrap_or(392.0) / win.scale_factor().unwrap_or(1.0);
        let x = (pos.x - width / 2.0).max(8.0);
        let y = (pos.y + 8.0).max(8.0);
        let _ = win.set_position(PhysicalPosition::new(x as i32, y as i32));
    }
    let _ = win.show();
    let _ = win.set_focus();
    let _ = win.emit("agentpace-tray-open", ());
}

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
            commands::update_tray,
            commands::show_main_window,
            commands::open_widget_window,
        ])
        .setup(|app| {
            let show_item = MenuItem::with_id(app, "open", "Open AgentPace", true, None::<&str>)?;
            let refresh_item = MenuItem::with_id(app, "refresh", "Refresh quotas", true, None::<&str>)?;
            let quit_item = MenuItem::with_id(app, "quit", "Quit AgentPace", true, None::<&str>)?;
            let menu = Menu::with_items(
                app,
                &[
                    &show_item,
                    &refresh_item,
                    &PredefinedMenuItem::separator(app)?,
                    &quit_item,
                ],
            )?;

            let mut tray = TrayIconBuilder::with_id("main")
                .menu(&menu)
                .show_menu_on_left_click(false)
                .tooltip("AgentPace")
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "open" => show_main(app),
                    "refresh" => {
                        let _ = app.emit("agentpace-refresh", ());
                    }
                    "quit" => app.exit(0),
                    _ => {}
                })
                .on_tray_icon_event(|tray, event| {
                    if let TrayIconEvent::Click {
                        button: MouseButton::Left,
                        button_state: MouseButtonState::Up,
                        position,
                        ..
                    } = event
                    {
                        toggle_tray(tray.app_handle(), Some(position));
                    }
                });
            if let Some(icon) = app.default_window_icon().cloned() {
                tray = tray.icon(icon);
            }
            tray.build(app)?;

            // Keep running in the tray when the main window is closed.
            if let Some(main) = app.get_webview_window("main") {
                let handle = app.handle().clone();
                main.on_window_event(move |event| {
                    if let WindowEvent::CloseRequested { api, .. } = event {
                        api.prevent_close();
                        if let Some(win) = handle.get_webview_window("main") {
                            let _ = win.hide();
                        }
                    }
                });
            }

            // Hide the tray popover when it loses focus.
            if let Some(tray_win) = app.get_webview_window("tray") {
                let handle = app.handle().clone();
                tray_win.on_window_event(move |event| {
                    if let WindowEvent::Focused(false) = event {
                        std::thread::sleep(Duration::from_millis(30));
                        if let Some(win) = handle.get_webview_window("tray") {
                            let _ = win.hide();
                        }
                    }
                });
            }

            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running AgentPace");
}
