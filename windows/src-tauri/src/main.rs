// Sembunyiin jendela console di build release
#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod battery;
mod calendar;
mod capture;
mod clipboard;
mod hover;
mod media;
mod memory;
mod settings;
mod shelf;
mod watch;

use std::sync::{Arc, Mutex};
use tauri::{
    menu::{Menu, MenuItem, PredefinedMenuItem},
    tray::TrayIconBuilder,
    AppHandle, DragDropEvent, Emitter, Manager, WebviewUrl, WebviewWindowBuilder, WindowEvent,
};
use tauri_plugin_autostart::{MacosLauncher, ManagerExt};

/// State yang dibagi antara thread hover, command, dan event window
pub struct Shared {
    pub expanded: bool,
    /// ukuran "pulau" waktu nutup (CSS px), dikirim dari frontend
    pub closed_w: f64,
    pub closed_h: f64,
    /// pulau lagi disembunyiin (idle) → area hover cuma garis tipis di paling atas
    pub closed_hidden: bool,
    /// lagi ada file di-drag di atas notch
    pub drop_hover: bool,
    pub settings: settings::Settings,
}

pub type SharedState = Arc<Mutex<Shared>>;

/// Argumen WebView2 biar lebih hemat RAM.
/// HARUS sama persis dengan `additionalBrowserArgs` di tauri.conf.json
/// (semua jendela pakai mesin WebView2 yang sama).
const BROWSER_ARGS: &str = "--disable-features=msWebOOUI,msPdfOOUI,msSmartScreenProtection --disable-extensions --disable-background-networking --disable-component-update --disable-sync --no-pings --renderer-process-limit=1";

// ---------- commands ----------

#[tauri::command]
fn get_settings(state: tauri::State<SharedState>) -> settings::Settings {
    state.lock().unwrap().settings.clone()
}

#[tauri::command]
fn save_settings(
    app: AppHandle,
    state: tauri::State<SharedState>,
    settings: settings::Settings,
) -> Result<(), String> {
    settings::save(&app, &settings)?;
    state.lock().unwrap().settings = settings.clone();
    app.emit("settings", &settings).map_err(|e| e.to_string())
}

#[tauri::command]
fn set_closed_size(state: tauri::State<SharedState>, width: f64, height: f64, hidden: bool) {
    let mut s = state.lock().unwrap();
    s.closed_w = width;
    s.closed_h = height;
    s.closed_hidden = hidden;
}

#[tauri::command]
async fn open_settings(app: AppHandle) {
    show_settings(&app);
}

#[tauri::command]
fn get_autostart(app: AppHandle) -> bool {
    app.autolaunch().is_enabled().unwrap_or(false)
}

#[tauri::command]
fn set_autostart(app: AppHandle, enabled: bool) -> Result<bool, String> {
    let launcher = app.autolaunch();
    let res = if enabled { launcher.enable() } else { launcher.disable() };
    res.map_err(|e| e.to_string())?;
    Ok(launcher.is_enabled().unwrap_or(false))
}

#[tauri::command]
fn quit_app(app: AppHandle) {
    app.exit(0);
}

// ---------- jendela pengaturan ----------

fn show_settings(app: &AppHandle) {
    if let Some(w) = app.get_webview_window("settings") {
        let _ = w.show();
        let _ = w.unminimize();
        let _ = w.set_focus();
        return;
    }
    let _ = WebviewWindowBuilder::new(app, "settings", WebviewUrl::App("settings.html".into()))
        .title("Pengaturan NotchKu")
        .additional_browser_args(BROWSER_ARGS)
        .inner_size(520.0, 720.0)
        .resizable(false)
        .maximizable(false)
        .center()
        .build();
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_autostart::init(MacosLauncher::LaunchAgent, None))
        .invoke_handler(tauri::generate_handler![
            get_settings,
            save_settings,
            set_closed_size,
            open_settings,
            get_autostart,
            set_autostart,
            quit_app,
            media::media_control,
            battery::get_battery,
            shelf::shelf_list,
            shelf::shelf_remove,
            shelf::shelf_clear,
            shelf::shelf_open,
            shelf::shelf_reveal,
            shelf::shelf_copy_path,
            shelf::shelf_zip,
            shelf::shelf_convert,
            shelf::shelf_drag,
            shelf::shelf_share,
            clipboard::clipboard_list,
            clipboard::clipboard_copy,
            clipboard::clipboard_pin,
            clipboard::clipboard_remove,
            clipboard::clipboard_clear,
            calendar::calendar_fetch,
            capture::save_capture,
            capture::save_gif,
        ])
        .setup(|app| {
            let handle = app.handle().clone();

            let loaded = settings::load(&handle);
            let shared: SharedState = Arc::new(Mutex::new(Shared {
                expanded: false,
                closed_w: 200.0,
                closed_h: 34.0,
                closed_hidden: loaded.hide_idle_island,
                drop_hover: false,
                settings: loaded,
            }));
            app.manage(shared.clone());
            app.manage(shelf::ShelfState::load(&handle));
            app.manage(clipboard::ClipState::load(&handle));
            app.manage(media::start(handle.clone()));
            battery::start(handle.clone());

            // Ikon di system tray (pojok kanan bawah)
            let settings_item = MenuItem::with_id(app, "settings", "Pengaturan…", true, None::<&str>)?;
            let separator = PredefinedMenuItem::separator(app)?;
            let quit_item = MenuItem::with_id(app, "quit", "Keluar NotchKu", true, None::<&str>)?;
            let menu = Menu::with_items(app, &[&settings_item, &separator, &quit_item])?;

            let mut tray = TrayIconBuilder::with_id("main")
                .tooltip("NotchKu")
                .menu(&menu)
                .on_menu_event(|app, event| match event.id.as_ref() {
                    "settings" => show_settings(app),
                    "quit" => app.exit(0),
                    _ => {}
                });
            if let Some(icon) = app.default_window_icon() {
                tray = tray.icon(icon.clone());
            }
            tray.build(app)?;

            if let Some(win) = app.get_webview_window("notch") {
                if let Ok(h) = win.hwnd() {
                    clipboard::OWNER.store(h.0 as isize, std::sync::atomic::Ordering::Relaxed);
                }
                hover::position_window(&win);
                let _ = win.set_ignore_cursor_events(true);
                let _ = win.show();
            }

            clipboard::start(handle.clone(), shared.clone());
            watch::start(handle.clone(), shared.clone());
            hover::start(handle, shared);
            Ok(())
        })
        .on_window_event(|window, event| {
            if window.label() != "notch" {
                return;
            }
            let WindowEvent::DragDrop(dd) = event else { return };
            let app = window.app_handle();
            let shared = app.state::<SharedState>();
            match dd {
                DragDropEvent::Enter { .. } | DragDropEvent::Over { .. } => {
                    let mut s = shared.lock().unwrap();
                    if !s.drop_hover && s.settings.show_shelf {
                        s.drop_hover = true;
                        drop(s);
                        let _ = app.emit("drop-hover", true);
                    }
                }
                DragDropEvent::Drop { paths, .. } => {
                    let show_shelf = {
                        let mut s = shared.lock().unwrap();
                        s.drop_hover = false;
                        s.settings.show_shelf
                    };
                    let _ = app.emit("drop-hover", false);
                    if show_shelf {
                        app.state::<shelf::ShelfState>().add(app, paths.clone());
                    }
                }
                DragDropEvent::Leave => {
                    shared.lock().unwrap().drop_hover = false;
                    let _ = app.emit("drop-hover", false);
                }
                _ => {}
            }
        })
        .run(tauri::generate_context!())
        .expect("NotchKu gagal jalan");
}
