use serde::{Deserialize, Serialize};
use std::fs;
use tauri::{AppHandle, Manager};

#[derive(Serialize, Deserialize, Clone, Debug)]
#[serde(rename_all = "camelCase", default)]
pub struct Settings {
    // Fitur
    pub show_media: bool,
    pub show_clock: bool,
    pub show_shelf: bool,
    pub show_mirror: bool,
    // Live activity waktu pulau nutup
    pub music_activity: bool,
    pub charging_activity: bool,
    /// lirik berjalan (LRCLIB) waktu musik main
    pub show_lyrics: bool,
    // Tampilan & perilaku
    pub notch_size: String,  // small | medium | large
    pub default_tab: String, // last | home | shelf | mirror
    pub hover_delay: f64,
    pub collapse_delay: f64,
    pub show_shadow: bool,
    pub show_battery_percent: bool,
    pub hide_idle_island: bool,
    pub mirror_flip: bool,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            show_media: true,
            show_clock: true,
            show_shelf: true,
            show_mirror: true,
            music_activity: true,
            charging_activity: true,
            show_lyrics: true,
            notch_size: "medium".into(),
            default_tab: "last".into(),
            hover_delay: 0.1,
            collapse_delay: 0.3,
            show_shadow: true,
            show_battery_percent: true,
            hide_idle_island: true,
            mirror_flip: true,
        }
    }
}

impl Settings {
    /// Ukuran pulau waktu melebar (CSS px)
    pub fn expanded_size(&self) -> (f64, f64) {
        match self.notch_size.as_str() {
            "small" => (560.0, 180.0),
            "large" => (700.0, 220.0),
            _ => (620.0, 196.0),
        }
    }
}

fn path(app: &AppHandle) -> Option<std::path::PathBuf> {
    app.path().app_config_dir().ok().map(|d| d.join("settings.json"))
}

pub fn load(app: &AppHandle) -> Settings {
    path(app)
        .and_then(|p| fs::read_to_string(p).ok())
        .and_then(|s| serde_json::from_str(&s).ok())
        .unwrap_or_default()
}

pub fn save(app: &AppHandle, settings: &Settings) -> Result<(), String> {
    let p = path(app).ok_or("Folder config nggak ketemu")?;
    if let Some(dir) = p.parent() {
        fs::create_dir_all(dir).map_err(|e| e.to_string())?;
    }
    let json = serde_json::to_string_pretty(settings).map_err(|e| e.to_string())?;
    fs::write(p, json).map_err(|e| e.to_string())
}
