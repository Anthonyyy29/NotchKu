//! Simpan hasil Mirror (foto / video / GIF) ke Pictures\NotchKu, terus masukin ke Shelf.
//! Datanya dikirim mentah (bukan JSON) dari JS lewat `invoke(cmd, Uint8Array, { headers })`.

use crate::shelf::ShelfState;
use std::path::PathBuf;
use tauri::{ipc::InvokeBody, ipc::Request, AppHandle, Manager};

fn header<'a>(req: &'a Request<'_>, name: &str) -> Option<&'a str> {
    req.headers().get(name).and_then(|v| v.to_str().ok())
}

/// "NotchKu 2026-12-19 14.30.12" dari JS → cuma huruf, angka, spasi, titik, minus (biar nggak bisa keluar folder)
fn clean_name(raw: &str) -> String {
    let s: String = raw
        .chars()
        .filter(|c| c.is_ascii_alphanumeric() || matches!(c, ' ' | '.' | '-'))
        .collect();
    let s = s.trim().trim_matches('.').to_string();
    if s.is_empty() { "NotchKu".into() } else { s }
}

/// Pictures\NotchKu\<nama>.<ext>, kalau udah ada → "<nama> 2.<ext>", dst.
fn new_path(app: &AppHandle, name: &str, ext: &str) -> Result<PathBuf, String> {
    let dir = app.path().picture_dir().map_err(|e| e.to_string())?.join("NotchKu");
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    let base = clean_name(name);
    let mut path = dir.join(format!("{base}.{ext}"));
    let mut n = 2;
    while path.exists() {
        path = dir.join(format!("{base} {n}.{ext}"));
        n += 1;
    }
    Ok(path)
}

fn finish(app: &AppHandle, path: PathBuf) -> String {
    app.state::<ShelfState>().add(app, vec![path.clone()]);
    path.to_string_lossy().into_owned()
}

/// Foto (jpg) atau video (webm) yang udah jadi dari JS
#[tauri::command]
pub async fn save_capture(app: AppHandle, request: Request<'_>) -> Result<String, String> {
    let InvokeBody::Raw(data) = request.body() else { return Err("data kosong".into()) };
    let ext = match header(&request, "x-ext") {
        Some("jpg") => "jpg",
        Some("webm") => "webm",
        _ => return Err("jenis file nggak dikenal".into()),
    };
    let path = new_path(&app, header(&request, "x-name").unwrap_or(""), ext)?;
    std::fs::write(&path, data).map_err(|e| e.to_string())?;
    Ok(finish(&app, path))
}

/// GIF boomerang: body = frame RGBA berurutan (lebar x tinggi x 4 per frame),
/// diputer maju terus mundur, looping terus.
#[tauri::command]
pub async fn save_gif(app: AppHandle, request: Request<'_>) -> Result<String, String> {
    let InvokeBody::Raw(data) = request.body() else { return Err("data kosong".into()) };
    let num = |k: &str| header(&request, k).and_then(|v| v.parse::<u16>().ok()).unwrap_or(0);
    let (w, h, delay) = (num("x-width"), num("x-height"), num("x-delay").max(2));
    let frame_len = w as usize * h as usize * 4;
    if frame_len == 0 || data.len() < frame_len || data.len() % frame_len != 0 {
        return Err("ukuran frame GIF nggak cocok".into());
    }
    let path = new_path(&app, header(&request, "x-name").unwrap_or(""), "gif")?;
    let frames = data.clone();
    let out = path.clone();
    tauri::async_runtime::spawn_blocking(move || encode_gif(&out, w, h, delay, frames))
        .await
        .map_err(|e| e.to_string())??;
    Ok(finish(&app, path))
}

fn encode_gif(path: &PathBuf, w: u16, h: u16, delay: u16, mut rgba: Vec<u8>) -> Result<(), String> {
    let frame_len = w as usize * h as usize * 4;
    let mut encoded: Vec<gif::Frame> = rgba
        .chunks_exact_mut(frame_len)
        .map(|px| {
            let mut f = gif::Frame::from_rgba_speed(w, h, px, 10);
            f.delay = delay;
            f
        })
        .collect();
    // boomerang: 1 2 3 4 → 1 2 3 4 3 2
    let back: Vec<gif::Frame> = encoded.iter().rev().skip(1).take(encoded.len().saturating_sub(2)).cloned().collect();
    encoded.extend(back);

    let file = std::fs::File::create(path).map_err(|e| e.to_string())?;
    let mut enc = gif::Encoder::new(std::io::BufWriter::new(file), w, h, &[]).map_err(|e| e.to_string())?;
    enc.set_repeat(gif::Repeat::Infinite).map_err(|e| e.to_string())?;
    for f in &encoded {
        enc.write_frame(f).map_err(|e| e.to_string())?;
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn name_cannot_escape_folder() {
        assert_eq!(clean_name("NotchKu 2026-12-19 14.30.12"), "NotchKu 2026-12-19 14.30.12");
        assert_eq!(clean_name("..\\..\\Windows/evil"), "Windowsevil");
        assert_eq!(clean_name("..."), "NotchKu");
    }

    #[test]
    fn gif_boomerang_frames() {
        let dir = std::env::temp_dir().join("notchku-gif-test.gif");
        let frames: Vec<u8> = (0..4u8).flat_map(|i| [i * 60, 0, 0, 255].repeat(4)).collect(); // 4 frame 2x2
        encode_gif(&dir, 2, 2, 8, frames).unwrap();
        let mut dec = gif::DecodeOptions::new().read_info(std::fs::File::open(&dir).unwrap()).unwrap();
        let mut n = 0;
        while dec.read_next_frame().unwrap().is_some() { n += 1; }
        assert_eq!(n, 6); // 1 2 3 4 3 2
        let _ = std::fs::remove_file(dir);
    }
}
