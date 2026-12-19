//! Screenshot & download baru otomatis masuk Shelf, plus hapus otomatis isi Shelf yang kelamaan.
//! Cukup cek isi folder tiap 2 detik (ringan, nggak perlu library pemantau file).

use crate::{shelf::ShelfState, SharedState};
use std::collections::HashMap;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::Duration;
use tauri::{AppHandle, Manager};

/// File yang masih proses download / nulis
fn is_partial(name: &str) -> bool {
    let n = name.to_ascii_lowercase();
    [".crdownload", ".part", ".partial", ".download", ".tmp", ".opdownload", ".!ut"]
        .iter()
        .any(|e| n.ends_with(e))
        || n.starts_with('~')
        || n.starts_with('.')
        || n == "desktop.ini"
}

/// Pantau satu folder: file baru dianggap selesai kalau ukurannya udah nggak berubah
struct Folder {
    dir: PathBuf,
    known: HashMap<PathBuf, u64>,
    /// file baru yang lagi ditunggu (path → ukuran terakhir)
    pending: HashMap<PathBuf, u64>,
}

impl Folder {
    fn new(dir: PathBuf) -> Self {
        let mut f = Self { dir, known: HashMap::new(), pending: HashMap::new() };
        f.known = f.listing(); // yang udah ada dari awal nggak dihitung baru
        f
    }

    fn listing(&self) -> HashMap<PathBuf, u64> {
        fs::read_dir(&self.dir)
            .map(|rd| {
                rd.flatten()
                    .filter(|e| e.file_type().map(|t| t.is_file()).unwrap_or(false))
                    .filter(|e| !is_partial(&e.file_name().to_string_lossy()))
                    .map(|e| (e.path(), e.metadata().map(|m| m.len()).unwrap_or(0)))
                    .collect()
            })
            .unwrap_or_default()
    }

    /// File yang barusan selesai
    fn poll(&mut self) -> Vec<PathBuf> {
        let now = self.listing();
        let mut done = Vec::new();
        for (p, size) in &now {
            if self.known.contains_key(p) {
                continue;
            }
            match self.pending.get(p) {
                Some(last) if *last == *size && *size > 0 && can_open(p) => {
                    self.pending.remove(p);
                    done.push(p.clone());
                }
                _ => {
                    self.pending.insert(p.clone(), *size);
                }
            }
        }
        self.pending.retain(|p, _| now.contains_key(p));
        // yang selesai + yang udah dihapus nggak dipantau lagi
        self.known = now.into_iter().filter(|(p, _)| !self.pending.contains_key(p)).collect();
        done
    }
}

fn can_open(p: &Path) -> bool {
    fs::File::open(p).is_ok()
}

pub fn start(app: AppHandle, shared: SharedState) {
    std::thread::spawn(move || {
        let path = app.path();
        // Win+PrtScn & Snipping Tool nyimpen ke Pictures\Screenshots
        let mut shots = path.picture_dir().ok().map(|d| Folder::new(d.join("Screenshots")));
        let mut downloads = path.download_dir().ok().map(Folder::new);
        let mut tick: u32 = 0;
        loop {
            std::thread::sleep(Duration::from_secs(2));
            tick += 1;
            let s = shared.lock().unwrap().settings.clone();
            let shelf = app.state::<ShelfState>();

            let mut fresh = Vec::new();
            for (folder, on) in [(&mut shots, s.screenshot_to_shelf), (&mut downloads, s.download_to_shelf)] {
                let Some(f) = folder else { continue };
                let done = f.poll(); // tetap dipantau walau mati, biar file lama nggak nyerbu waktu dinyalain
                if on && s.show_shelf {
                    fresh.extend(done);
                }
            }
            if !fresh.is_empty() {
                shelf.add(&app, fresh);
            }
            if tick % 30 == 0 {
                shelf.remove_expired(&app, s.shelf_auto_clear_hours);
            }
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn new_file_waits_until_size_is_stable() {
        let dir = std::env::temp_dir().join(format!("notchku-watch-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).unwrap();
        fs::write(dir.join("lama.txt"), "x").unwrap();
        let mut f = Folder::new(dir.clone());

        fs::write(dir.join("film.mp4.crdownload"), "sebagian").unwrap();
        assert!(f.poll().is_empty(), "masih download");
        fs::rename(dir.join("film.mp4.crdownload"), dir.join("film.mp4")).unwrap();
        assert!(f.poll().is_empty(), "baru keliatan, tunggu sekali lagi");
        assert_eq!(f.poll(), vec![dir.join("film.mp4")]);
        assert!(f.poll().is_empty(), "nggak dilaporin dua kali");

        let _ = fs::remove_dir_all(&dir);
    }
}
