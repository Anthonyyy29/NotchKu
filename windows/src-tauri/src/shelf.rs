//! File Shelf: nyimpen daftar path file yang di-drop ke pulau.

use serde::Serialize;
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Mutex;
use tauri::{AppHandle, Emitter, Manager, State};

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct ShelfItem {
    pub path: String,
    pub name: String,
    pub ext: String,
    pub is_dir: bool,
}

pub struct ShelfState {
    items: Mutex<Vec<String>>,
    file: Option<PathBuf>,
}

impl ShelfState {
    pub fn load(app: &AppHandle) -> Self {
        let file = app.path().app_config_dir().ok().map(|d| d.join("shelf.json"));
        let items: Vec<String> = file
            .as_ref()
            .and_then(|f| fs::read_to_string(f).ok())
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        let items = items.into_iter().filter(|p| Path::new(p).exists()).collect();
        Self { items: Mutex::new(items), file }
    }

    fn save(&self, items: &[String]) {
        let Some(f) = &self.file else { return };
        if let Some(dir) = f.parent() {
            let _ = fs::create_dir_all(dir);
        }
        if let Ok(json) = serde_json::to_string(items) {
            let _ = fs::write(f, json);
        }
    }

    pub fn list(&self) -> Vec<ShelfItem> {
        self.items.lock().unwrap().iter().map(|p| to_item(p)).collect()
    }

    fn changed(&self, app: &AppHandle) {
        let items = self.items.lock().unwrap().clone();
        self.save(&items);
        let _ = app.emit("shelf", self.list());
    }

    pub fn add(&self, app: &AppHandle, paths: Vec<PathBuf>) {
        {
            let mut items = self.items.lock().unwrap();
            for p in paths {
                let s = p.to_string_lossy().to_string();
                if p.exists() && !items.contains(&s) {
                    items.push(s);
                }
            }
        }
        self.changed(app);
    }
}

fn to_item(path: &str) -> ShelfItem {
    let p = Path::new(path);
    ShelfItem {
        path: path.to_string(),
        name: p
            .file_name()
            .map(|n| n.to_string_lossy().to_string())
            .unwrap_or_else(|| path.to_string()),
        ext: p
            .extension()
            .map(|e| e.to_string_lossy().to_lowercase())
            .unwrap_or_default(),
        is_dir: p.is_dir(),
    }
}

#[tauri::command]
pub fn shelf_list(state: State<ShelfState>) -> Vec<ShelfItem> {
    state.list()
}

#[tauri::command]
pub fn shelf_remove(app: AppHandle, state: State<ShelfState>, path: String) {
    state.items.lock().unwrap().retain(|p| *p != path);
    state.changed(&app);
}

#[tauri::command]
pub fn shelf_clear(app: AppHandle, state: State<ShelfState>) {
    state.items.lock().unwrap().clear();
    state.changed(&app);
}

/// Buka file pakai aplikasi default
#[tauri::command]
pub fn shelf_open(path: String) {
    #[cfg(windows)]
    let _ = Command::new("explorer").arg(&path).spawn();
    #[cfg(target_os = "macos")]
    let _ = Command::new("open").arg(&path).spawn();
    #[cfg(all(unix, not(target_os = "macos")))]
    let _ = Command::new("xdg-open").arg(&path).spawn();
}

/// Tampilin file di File Explorer (file-nya ke-select)
#[tauri::command]
pub fn shelf_reveal(path: String) {
    #[cfg(windows)]
    let _ = Command::new("explorer").args(["/select,", &path]).spawn();
    #[cfg(target_os = "macos")]
    let _ = Command::new("open").args(["-R", &path]).spawn();
    #[cfg(all(unix, not(target_os = "macos")))]
    let _ = Command::new("xdg-open")
        .arg(Path::new(&path).parent().unwrap_or(Path::new("/")))
        .spawn();
}
