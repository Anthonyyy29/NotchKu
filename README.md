# NotchKu

**Dynamic Island buat laptop/PC kamu** — buat Mac dan Windows.
Arahin kursor ke notch (Mac) atau ke tengah atas layar (Windows) → muncul panel kecil yang melebar dengan animasi halus.

## ⬇️ Download

👉 **[Download versi terbaru](../../releases/latest)**

| Komputer | File |
|---|---|
| Mac M1 / M2 / M3 / M4 | `NotchKu-…-AppleSilicon.dmg` |
| Mac Intel | `NotchKu-…-Intel.dmg` |
| Windows 10 / 11 | `NotchKu_…_x64-setup.exe` |

Cara install ada di halaman download-nya.

## ✨ Fitur

| | Mac | Windows |
|---|:---:|:---:|
| 🎵 Lagu yang lagi diputar + kontrol | ✅ Spotify, Apple Music, YouTube Music di browser | ✅ Spotify, YouTube, VLC, dll. |
| 🕐 Jam & tanggal | ✅ | ✅ |
| 📅 Acara kalender hari ini | ✅ | — |
| 🗂️ File Shelf (drag file ke notch) | ✅ | ✅ |
| 🪞 Mirror (ngaca pakai kamera) | ✅ | ✅ |
| 🔋 Animasi waktu colok charger | ✅ | ✅ |
| 🎶 Cover + equalizer waktu notch nutup | ✅ | ✅ |
| ⚙️ Pengaturan lengkap | ✅ | ✅ |

## 📁 Isi repo

| Folder | Isi | Teknologi |
|---|---|---|
| [`mac/`](mac) | Versi macOS | Swift, SwiftUI, AppKit |
| [`windows/`](windows) | Versi Windows | Rust, Tauri 2, HTML/CSS/JS |

Panduan build & catatan pengembangan: [`mac/BUILD.md`](mac/BUILD.md) · [`windows/BUILD.md`](windows/BUILD.md)

## 🔨 Build otomatis

GitHub Actions (`.github/workflows/build.yml`) nge-build semuanya tiap **push ke `main`**,
terus naruh DMG Mac + installer Windows di halaman **Releases** (nama release = versi app).

Rilis versi baru:
1. Naikin versi di `mac/Support/Info.plist` (`CFBundleShortVersionString`) dan `windows/src-tauri/tauri.conf.json` (`version`)
2. Commit & push ke `main` → ±15 menit kemudian release baru muncul

Kalau versinya nggak dinaikin, installer di release yang sama cuma diperbarui.
