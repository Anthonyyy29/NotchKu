//! File Shelf: nyimpen daftar path file yang di-drop ke pulau (paling baru di depan).

use serde::{Deserialize, Serialize};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::Mutex;
use std::time::{SystemTime, UNIX_EPOCH};
use tauri::{AppHandle, Emitter, Manager, State};

#[derive(Serialize, Clone, Debug)]
#[serde(rename_all = "camelCase")]
pub struct ShelfItem {
    pub path: String,
    pub name: String,
    pub ext: String,
    pub is_dir: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
struct Entry {
    path: String,
    /// kapan masuk shelf (detik sejak 1970), buat hapus otomatis
    added: u64,
}

/// shelf.json versi lama cuma daftar path
#[derive(Deserialize)]
#[serde(untagged)]
enum Saved {
    New(Entry),
    Old(String),
}

pub struct ShelfState {
    items: Mutex<Vec<Entry>>,
    file: Option<PathBuf>,
}

fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

impl ShelfState {
    pub fn load(app: &AppHandle) -> Self {
        let file = app.path().app_config_dir().ok().map(|d| d.join("shelf.json"));
        let saved: Vec<Saved> = file
            .as_ref()
            .and_then(|f| fs::read_to_string(f).ok())
            .and_then(|s| serde_json::from_str(&s).ok())
            .unwrap_or_default();
        let t = now();
        let items = saved
            .into_iter()
            .map(|s| match s {
                Saved::New(e) => e,
                Saved::Old(path) => Entry { path, added: t },
            })
            .filter(|e| Path::new(&e.path).exists())
            .collect();
        Self { items: Mutex::new(items), file }
    }

    fn save(&self, items: &[Entry]) {
        let Some(f) = &self.file else { return };
        if let Some(dir) = f.parent() {
            let _ = fs::create_dir_all(dir);
        }
        if let Ok(json) = serde_json::to_string(items) {
            let _ = fs::write(f, json);
        }
    }

    pub fn list(&self) -> Vec<ShelfItem> {
        self.items.lock().unwrap().iter().map(|e| to_item(&e.path)).collect()
    }

    fn changed(&self, app: &AppHandle) {
        let items = self.items.lock().unwrap().clone();
        self.save(&items);
        let _ = app.emit("shelf", self.list());
    }

    /// File baru (atau yang dimasukin lagi) ditaruh paling depan
    pub fn add(&self, app: &AppHandle, paths: Vec<PathBuf>) {
        {
            let mut items = self.items.lock().unwrap();
            let t = now();
            for p in paths.into_iter().rev() {
                let s = p.to_string_lossy().to_string();
                if !p.exists() {
                    continue;
                }
                items.retain(|e| e.path != s);
                items.insert(0, Entry { path: s, added: t });
            }
        }
        self.changed(app);
    }

    /// Buang file yang udah kelamaan di shelf (atau udah dihapus dari disk)
    pub fn remove_expired(&self, app: &AppHandle, hours: u32) {
        let before;
        {
            let mut items = self.items.lock().unwrap();
            before = items.len();
            items.retain(|e| !expired(e, hours, now()) && Path::new(&e.path).exists());
            if items.len() == before {
                return;
            }
        }
        self.changed(app);
    }
}

fn expired(e: &Entry, hours: u32, now: u64) -> bool {
    hours > 0 && now.saturating_sub(e.added) > hours as u64 * 3600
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

/// Path dari frontend cuma boleh yang emang ada di shelf
fn in_shelf(state: &ShelfState, path: &str) -> Result<PathBuf, String> {
    if state.items.lock().unwrap().iter().any(|e| e.path == path) {
        Ok(PathBuf::from(path))
    } else {
        Err("File-nya nggak ada di shelf".into())
    }
}

#[tauri::command]
pub fn shelf_list(state: State<ShelfState>) -> Vec<ShelfItem> {
    state.list()
}

#[tauri::command]
pub fn shelf_remove(app: AppHandle, state: State<ShelfState>, path: String) {
    state.items.lock().unwrap().retain(|e| e.path != path);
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
    let _ = Command::new("explorer").arg(&path).spawn();
}

/// Tampilin file di File Explorer (file-nya ke-select)
#[tauri::command]
pub fn shelf_reveal(path: String) {
    let _ = Command::new("explorer").args(["/select,", &path]).spawn();
}

#[tauri::command]
pub fn shelf_copy_path(state: State<ShelfState>, path: String) -> Result<(), String> {
    in_shelf(&state, &path)?;
    crate::clipboard::set_text(&path).map_err(|e| e.to_string())
}

/// "foto.jpg" udah ada → "foto 2.jpg", dst.
fn unique(dir: &Path, stem: &str, ext: &str) -> PathBuf {
    let mut p = dir.join(format!("{stem}.{ext}"));
    let mut n = 2;
    while p.exists() {
        p = dir.join(format!("{stem} {n}.{ext}"));
        n += 1;
    }
    p
}

/// Folder hasil: di sebelah file aslinya, kalau nggak bisa ditulis → Downloads
fn output_dirs(app: &AppHandle, src: &Path) -> Vec<PathBuf> {
    let mut dirs: Vec<PathBuf> = src.parent().map(Path::to_path_buf).into_iter().collect();
    dirs.extend(app.path().download_dir().ok());
    dirs
}

#[cfg(windows)]
fn hidden(cmd: &mut Command) -> &mut Command {
    use std::os::windows::process::CommandExt;
    cmd.creation_flags(0x0800_0000) // CREATE_NO_WINDOW
}

/// Kompres jadi ZIP (pakai tar bawaan Windows 10+)
#[tauri::command]
pub async fn shelf_zip(app: AppHandle, path: String) -> Result<(), String> {
    let src = in_shelf(&app.state::<ShelfState>(), &path)?;
    let (Some(parent), Some(name)) = (src.parent(), src.file_name()) else {
        return Err("Path-nya aneh".into());
    };
    let stem = name.to_string_lossy().to_string();
    for dir in output_dirs(&app, &src) {
        let dest = unique(&dir, &stem, "zip");
        let ok = hidden(Command::new("tar").arg("-a").arg("-c").arg("-f").arg(&dest).arg("-C").arg(parent).arg(name))
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if ok && dest.exists() {
            app.state::<ShelfState>().add(&app, vec![dest]);
            return Ok(());
        }
        let _ = fs::remove_file(&dest);
    }
    Err("Gagal bikin ZIP".into())
}

/// Ubah gambar ke JPG / PNG (file asli nggak diubah, hasilnya file baru di sebelahnya).
/// shortcut: pakai System.Drawing lewat PowerShell → cuma BMP/GIF/JPG/PNG/TIFF; WebP/HEIC belum bisa.
#[tauri::command]
pub async fn shelf_convert(app: AppHandle, path: String, to: String) -> Result<(), String> {
    let src = in_shelf(&app.state::<ShelfState>(), &path)?;
    let ext = match to.as_str() {
        "jpg" => "jpg",
        "png" => "png",
        _ => return Err("Format nggak dikenal".into()),
    };
    let stem = src.file_stem().map(|s| s.to_string_lossy().to_string()).unwrap_or_default();
    const SCRIPT: &str = "$ErrorActionPreference='Stop';Add-Type -AssemblyName System.Drawing;\
        $s=[System.Drawing.Image]::FromFile($env:NK_SRC);\
        if($env:NK_FMT -eq 'jpg'){$b=New-Object System.Drawing.Bitmap $s.Width,$s.Height;\
        $g=[System.Drawing.Graphics]::FromImage($b);$g.Clear([System.Drawing.Color]::White);\
        $g.DrawImage($s,0,0,$s.Width,$s.Height);$g.Dispose();\
        $e=[System.Drawing.Imaging.ImageCodecInfo]::GetImageEncoders()|?{$_.MimeType -eq 'image/jpeg'};\
        $p=New-Object System.Drawing.Imaging.EncoderParameters 1;\
        $p.Param[0]=New-Object System.Drawing.Imaging.EncoderParameter ([System.Drawing.Imaging.Encoder]::Quality),([long]90);\
        $b.Save($env:NK_DST,$e,$p)}else{$s.Save($env:NK_DST,[System.Drawing.Imaging.ImageFormat]::Png)}";
    for dir in output_dirs(&app, &src) {
        let dest = unique(&dir, &stem, ext);
        // path lewat env var, bukan disambung ke script → aman dari nama file aneh
        let ok = hidden(Command::new("powershell").args(["-NoProfile", "-NonInteractive", "-Command", SCRIPT]))
            .env("NK_SRC", &src)
            .env("NK_DST", &dest)
            .env("NK_FMT", ext)
            .status()
            .map(|s| s.success())
            .unwrap_or(false);
        if ok && dest.exists() {
            app.state::<ShelfState>().add(&app, vec![dest]);
            return Ok(());
        }
        let _ = fs::remove_file(&dest);
    }
    Err("Gambar ini nggak bisa diubah (format belum didukung)".into())
}

/// Drag file dari shelf ke app lain (Explorer, Chrome, WhatsApp, dll.)
#[tauri::command]
pub fn shelf_drag(app: AppHandle, paths: Vec<String>) -> Result<(), String> {
    let state = app.state::<ShelfState>();
    let files = paths.iter().map(|p| in_shelf(&state, p)).collect::<Result<Vec<_>, _>>()?;
    let Some(win) = app.get_webview_window("notch") else { return Ok(()) };
    // DoDragDrop harus jalan di thread UI. Tanpa gambar preview (gambar asli bisa segede layar).
    app.run_on_main_thread(move || {
        let image = drag::Image::Raw(Vec::new());
        let _ = drag::start_drag(&win, drag::DragItem::Files(files), image, |_, _| {}, drag::Options::default());
    })
    .map_err(|e| e.to_string())
}

/// Pengganti AirDrop: jendela Share Windows (Nearby Share, Phone Link, email, dll.)
#[tauri::command]
pub fn shelf_share(app: AppHandle, paths: Vec<String>) -> Result<(), String> {
    let state = app.state::<ShelfState>();
    let files = paths.iter().map(|p| in_shelf(&state, p)).collect::<Result<Vec<_>, _>>()?;
    if files.is_empty() {
        return Ok(());
    }
    let Some(win) = app.get_webview_window("notch") else { return Ok(()) };
    let hwnd = win.hwnd().map_err(|e| e.to_string())?.0 as isize;
    *share::PENDING.lock().unwrap() = files;
    app.run_on_main_thread(move || {
        if let Err(e) = share::show(hwnd) {
            eprintln!("share gagal: {e}");
        }
    })
    .map_err(|e| e.to_string())
}

#[cfg(windows)]
mod share {
    use std::cell::Cell;
    use std::path::PathBuf;
    use std::sync::Mutex;
    use windows::core::{factory, Interface, HSTRING};
    use windows::ApplicationModel::DataTransfer::{DataRequestedEventArgs, DataTransferManager};
    use windows::Foundation::Collections::IIterable;
    use windows::Foundation::TypedEventHandler;
    use windows::Storage::{IStorageItem, StorageFile};
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::Shell::IDataTransferManagerInterop;

    pub static PENDING: Mutex<Vec<PathBuf>> = Mutex::new(Vec::new());

    thread_local! {
        static REGISTERED: Cell<bool> = const { Cell::new(false) };
    }

    pub fn show(hwnd: isize) -> windows::core::Result<()> {
        let hwnd = HWND(hwnd as _);
        let interop = factory::<DataTransferManager, IDataTransferManagerInterop>()?;
        if !REGISTERED.get() {
            let dtm: DataTransferManager = unsafe { interop.GetForWindow(hwnd)? };
            dtm.DataRequested(&TypedEventHandler::new(
                |_, args: &Option<DataRequestedEventArgs>| {
                    let Some(args) = args else { return Ok(()) };
                    let req = args.Request()?;
                    let deferral = req.GetDeferral()?;
                    let data = req.Data()?;
                    let files = PENDING.lock().unwrap().clone();
                    let title = match files.as_slice() {
                        [one] => one.file_name().map(|n| n.to_string_lossy().to_string()).unwrap_or_default(),
                        many => format!("{} file", many.len()),
                    };
                    data.Properties()?.SetTitle(&HSTRING::from(title))?;
                    // buka file-nya di thread lain biar thread UI nggak nunggu
                    std::thread::spawn(move || {
                        let items: Vec<Option<IStorageItem>> = files
                            .iter()
                            .filter_map(|p| {
                                StorageFile::GetFileFromPathAsync(&HSTRING::from(p.as_os_str())).ok()?.get().ok()
                            })
                            .filter_map(|f| f.cast::<IStorageItem>().ok().map(Some))
                            .collect();
                        if let Ok(list) = IIterable::<IStorageItem>::try_from(items) {
                            let _ = data.SetStorageItemsReadOnly(&list);
                        }
                        let _ = deferral.Complete();
                    });
                    Ok(())
                },
            ))?;
            REGISTERED.set(true);
        }
        unsafe { interop.ShowShareUIForWindow(hwnd) }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn auto_clear_hours() {
        let e = Entry { path: "x".into(), added: 1_000 };
        assert!(!expired(&e, 0, 1_000_000), "0 = nggak pernah");
        assert!(!expired(&e, 1, 1_000 + 3600));
        assert!(expired(&e, 1, 1_000 + 3601));
    }

    #[test]
    fn old_shelf_json_still_loads() {
        let v: Vec<Saved> = serde_json::from_str(r#"["C:\\a.txt", {"path":"C:\\b.txt","added":5}]"#).unwrap();
        assert!(matches!(&v[0], Saved::Old(p) if p == "C:\\a.txt"));
        assert!(matches!(&v[1], Saved::New(e) if e.added == 5));
    }
}
