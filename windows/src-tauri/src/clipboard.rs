//! Riwayat clipboard (teks & gambar), kayak versi Mac.
//! - Item biasa: cuma di memori, jumlahnya dibatasi `clipboardLimit`.
//! - Item yang di-pin: nggak ikut kehapus & disimpen ke disk (tetap ada setelah restart).
//! - Isi yang ditandain rahasia (password manager) nggak direkam.

use crate::SharedState;
use base64::Engine;
use serde::{Deserialize, Serialize};
use std::fs;
use std::path::PathBuf;
use std::sync::atomic::{AtomicIsize, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tauri::{AppHandle, Emitter, Manager, State};

/// Jendela notch jadi "pemilik" clipboard waktu NotchKu nyalin (SetClipboardData butuh jendela)
pub static OWNER: AtomicIsize = AtomicIsize::new(0);
static NEXT_ID: AtomicU64 = AtomicU64::new(1);
/// Teks yang dikirim ke tampilan dipotong segini (teks aslinya tetap utuh)
const PREVIEW_CHARS: usize = 300;

#[derive(Clone, PartialEq)]
enum Data {
    Text(String),
    /// isi CF_DIB apa adanya, biar bisa ditaruh balik persis
    Image(Arc<Vec<u8>>),
}

#[derive(Clone)]
struct Item {
    id: u64,
    data: Data,
    thumb: Option<String>,
    pinned: bool,
}

#[derive(Serialize, Clone)]
#[serde(rename_all = "camelCase")]
pub struct ClipView {
    id: u64,
    kind: &'static str,
    text: String,
    thumb: Option<String>,
    pinned: bool,
}

/// Format clipboard-pinned.json (gambar disimpen di file .dib terpisah)
#[derive(Serialize, Deserialize)]
struct Saved {
    text: Option<String>,
    image: Option<String>,
}

pub struct ClipState {
    items: Mutex<Vec<Item>>,
    dir: Option<PathBuf>,
}

impl ClipState {
    pub fn load(app: &AppHandle) -> Self {
        let dir = app.path().app_config_dir().ok().map(|d| d.join("clipboard"));
        let mut items = Vec::new();
        if let Some(d) = &dir {
            let saved: Vec<Saved> = fs::read_to_string(d.join("pinned.json"))
                .ok()
                .and_then(|s| serde_json::from_str(&s).ok())
                .unwrap_or_default();
            for s in saved {
                let data = match (s.text, s.image) {
                    (Some(t), _) => Data::Text(t),
                    (None, Some(f)) => match fs::read(d.join(f)) {
                        Ok(b) => Data::Image(Arc::new(b)),
                        Err(_) => continue,
                    },
                    _ => continue,
                };
                items.push(new_item(data, true));
            }
        }
        Self { items: Mutex::new(items), dir }
    }

    fn views(&self) -> Vec<ClipView> {
        self.items.lock().unwrap().iter().map(view).collect()
    }

    fn changed(&self, app: &AppHandle, pins_changed: bool) {
        if pins_changed {
            self.save_pinned();
        }
        let _ = app.emit("clipboard", self.views());
    }

    fn save_pinned(&self) {
        let Some(d) = &self.dir else { return };
        let _ = fs::create_dir_all(d);
        let items = self.items.lock().unwrap().clone();
        let mut saved = Vec::new();
        let mut keep = Vec::new();
        for it in items.iter().filter(|i| i.pinned) {
            match &it.data {
                Data::Text(t) => saved.push(Saved { text: Some(t.clone()), image: None }),
                Data::Image(b) => {
                    let name = format!("{}.dib", hash(b));
                    if !d.join(&name).exists() {
                        let _ = fs::write(d.join(&name), b.as_slice());
                    }
                    keep.push(name.clone());
                    saved.push(Saved { text: None, image: Some(name) });
                }
            }
        }
        // buang file gambar yang udah nggak di-pin
        if let Ok(rd) = fs::read_dir(d) {
            for f in rd.flatten() {
                let n = f.file_name().to_string_lossy().to_string();
                if n.ends_with(".dib") && !keep.contains(&n) {
                    let _ = fs::remove_file(f.path());
                }
            }
        }
        if let Ok(json) = serde_json::to_string(&saved) {
            let _ = fs::write(d.join("pinned.json"), json);
        }
    }

    /// Item baru masuk tepat setelah item-item yang di-pin; yang sama dipindah ke depan
    fn add(&self, data: Data, limit: usize) -> bool {
        let mut items = self.items.lock().unwrap();
        if items.iter().any(|i| i.pinned && i.data == data) {
            return false;
        }
        items.retain(|i| i.pinned || i.data != data);
        let at = items.iter().position(|i| !i.pinned).unwrap_or(items.len());
        items.insert(at, new_item(data, false));
        trim(&mut items, limit);
        true
    }
}

fn new_item(data: Data, pinned: bool) -> Item {
    let thumb = match &data {
        Data::Image(b) => thumbnail(b, 240, 120).map(|bmp| {
            format!("data:image/bmp;base64,{}", base64::engine::general_purpose::STANDARD.encode(bmp))
        }),
        Data::Text(_) => None,
    };
    Item { id: NEXT_ID.fetch_add(1, Ordering::Relaxed), data, thumb, pinned }
}

fn view(i: &Item) -> ClipView {
    let (kind, text) = match &i.data {
        Data::Text(t) => ("text", t.chars().take(PREVIEW_CHARS).collect()),
        Data::Image(_) => ("image", String::new()),
    };
    ClipView { id: i.id, kind, text, thumb: i.thumb.clone(), pinned: i.pinned }
}

/// Simpen semua yang di-pin + `limit` item biasa paling baru
fn trim(items: &mut Vec<Item>, limit: usize) {
    let mut unpinned = 0;
    items.retain(|i| {
        if i.pinned {
            return true;
        }
        unpinned += 1;
        unpinned <= limit
    });
}

fn hash(b: &[u8]) -> u64 {
    use std::hash::{Hash, Hasher};
    let mut h = std::collections::hash_map::DefaultHasher::new();
    b.hash(&mut h);
    h.finish()
}

/// Kecilin gambar CF_DIB (24/32-bit) jadi file BMP 24-bit buat thumbnail.
/// shortcut: format DIB lain (8-bit, kompresi) nggak dapet thumbnail, tapi tetap bisa di-copy balik.
fn thumbnail(dib: &[u8], max_w: u32, max_h: u32) -> Option<Vec<u8>> {
    let u32_at = |o: usize| dib.get(o..o + 4).map(|b| u32::from_le_bytes([b[0], b[1], b[2], b[3]]));
    let hsize = u32_at(0)? as usize;
    let w = u32_at(4)? as i32;
    let h = u32_at(8)? as i32;
    let bpp = u16::from_le_bytes([*dib.get(14)?, *dib.get(15)?]) as usize;
    let comp = u32_at(16)?;
    if w <= 0 || h == 0 || !(bpp == 24 || bpp == 32) || !(comp == 0 || comp == 3) {
        return None;
    }
    let masks = if comp == 3 && hsize == 40 { 12 } else { 0 };
    let off = hsize + masks;
    let (w, top_down, h) = (w as usize, h < 0, h.unsigned_abs() as usize);
    let stride = (w * bpp).div_ceil(32) * 4;
    if dib.len() < off + stride * h {
        return None;
    }
    let scale = (max_w as f64 / w as f64).min(max_h as f64 / h as f64).min(1.0);
    let tw = ((w as f64 * scale).round() as usize).max(1);
    let th = ((h as f64 * scale).round() as usize).max(1);
    let tstride = (tw * 3).div_ceil(4) * 4;

    let mut out = Vec::with_capacity(54 + tstride * th);
    let size = (54 + tstride * th) as u32;
    out.extend_from_slice(b"BM");
    out.extend_from_slice(&size.to_le_bytes());
    out.extend_from_slice(&[0; 4]);
    out.extend_from_slice(&54u32.to_le_bytes());
    out.extend_from_slice(&40u32.to_le_bytes());
    out.extend_from_slice(&(tw as i32).to_le_bytes());
    out.extend_from_slice(&(th as i32).to_le_bytes()); // positif = baris dari bawah
    out.extend_from_slice(&1u16.to_le_bytes());
    out.extend_from_slice(&24u16.to_le_bytes());
    out.extend_from_slice(&[0; 24]);
    let px = bpp / 8;
    for ty in 0..th {
        // baris output dari bawah ke atas; ambil baris sumber yang sesuai (nearest)
        let y_from_top = (th - 1 - ty) * h / th;
        let sy = if top_down { y_from_top } else { h - 1 - y_from_top };
        let row = &dib[off + sy * stride..];
        for tx in 0..tw {
            let sx = tx * w / tw;
            out.extend_from_slice(&row[sx * px..sx * px + 3]); // B G R
        }
        out.resize(out.len() + tstride - tw * 3, 0);
    }
    Some(out)
}

// ---------- akses clipboard Windows ----------

#[cfg(windows)]
mod win {
    use super::Data;
    use std::sync::Arc;
    use windows::core::{w, Result};
    use windows::Win32::Foundation::{HANDLE, HGLOBAL, HWND};
    use windows::Win32::System::DataExchange::*;
    use windows::Win32::System::Memory::{GlobalAlloc, GlobalLock, GlobalSize, GlobalUnlock, GMEM_MOVEABLE};
    use windows::Win32::System::Ole::{CF_DIB, CF_UNICODETEXT};

    struct Open;
    impl Open {
        fn new() -> Result<Self> {
            let owner = HWND(super::OWNER.load(std::sync::atomic::Ordering::Relaxed) as _);
            // clipboard bisa lagi dipegang app lain → coba beberapa kali
            let mut last = None;
            for _ in 0..5 {
                match unsafe { OpenClipboard(owner) } {
                    Ok(()) => return Ok(Open),
                    Err(e) => last = Some(e),
                }
                std::thread::sleep(std::time::Duration::from_millis(20));
            }
            Err(last.unwrap())
        }
    }
    impl Drop for Open {
        fn drop(&mut self) {
            let _ = unsafe { CloseClipboard() };
        }
    }

    pub fn sequence() -> u32 {
        unsafe { GetClipboardSequenceNumber() }
    }

    fn global_bytes(h: HANDLE) -> Option<Vec<u8>> {
        let g = HGLOBAL(h.0);
        unsafe {
            let p = GlobalLock(g) as *const u8;
            if p.is_null() {
                return None;
            }
            let v = std::slice::from_raw_parts(p, GlobalSize(g)).to_vec();
            let _ = GlobalUnlock(g);
            Some(v)
        }
    }

    /// Password manager & app lain nandain isi rahasia pakai format khusus ini
    fn is_private() -> bool {
        unsafe {
            let exclude = RegisterClipboardFormatW(w!("ExcludeClipboardContentFromMonitorProcessing"));
            let ignore = RegisterClipboardFormatW(w!("Clipboard Viewer Ignore"));
            if IsClipboardFormatAvailable(exclude).is_ok() || IsClipboardFormatAvailable(ignore).is_ok() {
                return true;
            }
            let history = RegisterClipboardFormatW(w!("CanIncludeInClipboardHistory"));
            if IsClipboardFormatAvailable(history).is_ok() {
                if let Ok(h) = GetClipboardData(history) {
                    if let Some(b) = global_bytes(h) {
                        return b.len() >= 4 && u32::from_le_bytes([b[0], b[1], b[2], b[3]]) == 0;
                    }
                }
            }
            false
        }
    }

    pub fn read() -> Option<Data> {
        let _open = Open::new().ok()?;
        if is_private() {
            return None;
        }
        unsafe {
            if IsClipboardFormatAvailable(CF_UNICODETEXT.0 as u32).is_ok() {
                let b = global_bytes(GetClipboardData(CF_UNICODETEXT.0 as u32).ok()?)?;
                let wide: Vec<u16> = b.chunks_exact(2).map(|c| u16::from_le_bytes([c[0], c[1]])).take_while(|&c| c != 0).collect();
                let text = String::from_utf16_lossy(&wide);
                return (!text.trim().is_empty()).then_some(Data::Text(text));
            }
            if IsClipboardFormatAvailable(CF_DIB.0 as u32).is_ok() {
                let b = global_bytes(GetClipboardData(CF_DIB.0 as u32).ok()?)?;
                return Some(Data::Image(Arc::new(b)));
            }
        }
        None
    }

    fn put(format: u32, bytes: &[u8]) -> Result<()> {
        let _open = Open::new()?;
        unsafe {
            EmptyClipboard()?;
            let g = GlobalAlloc(GMEM_MOVEABLE, bytes.len())?;
            let p = GlobalLock(g) as *mut u8;
            std::ptr::copy_nonoverlapping(bytes.as_ptr(), p, bytes.len());
            let _ = GlobalUnlock(g);
            // sukses → memorinya punya Windows, jangan di-free
            SetClipboardData(format, HANDLE(g.0))?;
        }
        Ok(())
    }

    pub fn write(data: &Data) -> Result<()> {
        match data {
            Data::Text(t) => {
                let wide: Vec<u8> = t.encode_utf16().chain([0]).flat_map(u16::to_le_bytes).collect();
                put(CF_UNICODETEXT.0 as u32, &wide)
            }
            Data::Image(b) => put(CF_DIB.0 as u32, b),
        }
    }
}

pub fn set_text(text: &str) -> windows::core::Result<()> {
    win::write(&Data::Text(text.to_string()))
}

pub fn start(app: AppHandle, shared: SharedState) {
    std::thread::spawn(move || {
        let mut last_seq = win::sequence();
        let mut was_on = true;
        loop {
            std::thread::sleep(Duration::from_millis(500));
            let (on, limit) = {
                let s = shared.lock().unwrap();
                (s.settings.show_clipboard, s.settings.clipboard_limit.clamp(5, 50) as usize)
            };
            let state = app.state::<ClipState>();
            if !on {
                // dimatiin → riwayat biasa dibuang (yang di-pin tetap)
                if was_on {
                    state.items.lock().unwrap().retain(|i| i.pinned);
                    state.changed(&app, false);
                }
                was_on = false;
                last_seq = win::sequence();
                continue;
            }
            was_on = true;
            let seq = win::sequence();
            if seq == last_seq {
                // limit bisa berubah dari pengaturan
                let mut items = state.items.lock().unwrap();
                let before = items.len();
                trim(&mut items, limit);
                let cut = items.len() != before;
                drop(items);
                if cut {
                    state.changed(&app, false);
                }
                continue;
            }
            last_seq = seq;
            if let Some(data) = win::read() {
                if state.add(data, limit) {
                    state.changed(&app, false);
                }
            }
        }
    });
}

fn find(state: &ClipState, id: u64) -> Result<Item, String> {
    state.items.lock().unwrap().iter().find(|i| i.id == id).cloned().ok_or_else(|| "Item udah nggak ada".into())
}

#[tauri::command]
pub fn clipboard_list(state: State<ClipState>) -> Vec<ClipView> {
    state.views()
}

/// Taruh lagi ke clipboard (habis itu tinggal Ctrl+V)
#[tauri::command]
pub fn clipboard_copy(state: State<ClipState>, id: u64) -> Result<(), String> {
    let item = find(&state, id)?;
    win::write(&item.data).map_err(|e| e.to_string())
}

/// Pin / lepas pin. Urutan: yang di-pin dulu, lalu yang biasa
fn toggle_pin(items: &mut Vec<Item>, id: u64) {
    let Some(pos) = items.iter().position(|i| i.id == id) else { return };
    let mut it = items.remove(pos);
    it.pinned = !it.pinned;
    let at = items.iter().position(|i| !i.pinned).unwrap_or(items.len());
    items.insert(at, it);
}

#[tauri::command]
pub fn clipboard_pin(app: AppHandle, state: State<ClipState>, id: u64) {
    toggle_pin(&mut state.items.lock().unwrap(), id);
    state.changed(&app, true);
}

#[tauri::command]
pub fn clipboard_remove(app: AppHandle, state: State<ClipState>, id: u64) {
    let was_pinned = {
        let mut items = state.items.lock().unwrap();
        let pinned = items.iter().any(|i| i.id == id && i.pinned);
        items.retain(|i| i.id != id);
        pinned
    };
    state.changed(&app, was_pinned);
}

/// Hapus semua yang nggak di-pin
#[tauri::command]
pub fn clipboard_clear(app: AppHandle, state: State<ClipState>) {
    state.items.lock().unwrap().retain(|i| i.pinned);
    state.changed(&app, false);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text(s: &str) -> Data {
        Data::Text(s.into())
    }

    #[test]
    fn dedup_pin_and_limit() {
        let st = ClipState { items: Mutex::new(vec![]), dir: None };
        st.add(text("a"), 2);
        st.add(text("b"), 2);
        st.add(text("a"), 2); // sama → pindah ke depan, nggak dobel
        let order: Vec<_> = st.views().into_iter().map(|v| v.text).collect();
        assert_eq!(order, ["a", "b"]);
        let b = st.views()[1].id;
        toggle_pin(&mut st.items.lock().unwrap(), b);
        assert!(!st.add(text("b"), 2), "udah di-pin → nggak masuk lagi");
        st.add(text("c"), 2);
        st.add(text("d"), 2);
        let order: Vec<_> = st.views().into_iter().map(|v| v.text).collect();
        // "b" tetap (di-pin, nggak dihitung), lalu 2 item biasa terbaru
        assert_eq!(order, ["b", "d", "c"]);
    }

    #[test]
    fn thumbnail_of_bottom_up_dib() {
        // DIB 32-bit 4x2, baris bawah merah, baris atas biru (bottom-up)
        let mut dib = vec![0u8; 40];
        dib[0] = 40;
        dib[4] = 4;
        dib[8] = 2;
        dib[12] = 1;
        dib[14] = 32;
        for _ in 0..4 { dib.extend_from_slice(&[0, 0, 255, 0]); } // bawah: merah (BGRA)
        for _ in 0..4 { dib.extend_from_slice(&[255, 0, 0, 0]); } // atas: biru
        let bmp = thumbnail(&dib, 240, 120).unwrap();
        assert_eq!(&bmp[0..2], b"BM");
        assert_eq!(i32::from_le_bytes(bmp[18..22].try_into().unwrap()), 4);
        assert_eq!(i32::from_le_bytes(bmp[22..26].try_into().unwrap()), 2);
        assert_eq!(&bmp[54..57], &[0, 0, 255], "baris pertama di file = baris bawah = merah");
        assert_eq!(bmp.len(), 54 + 12 * 2);
        assert!(thumbnail(&dib[..20], 240, 120).is_none(), "data kepotong → nggak crash");
    }
}
