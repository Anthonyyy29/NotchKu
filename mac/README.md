# NotchKu

App "Dynamic Notch" buat MacBook: hover ke notch → notch melebar.

**Fitur**
- 🏠 Home: lagu yang lagi diputar (Spotify / Apple Music) + kontrol, jam, tanggal, acara kalender hari ini
- 🗂️ Shelf: drag file ke notch buat disimpen sementara, drag keluar lagi kapan aja (klik kanan buat buka / hapus)
- 🪞 Mirror: ngaca pakai kamera depan (kamera cuma nyala waktu tab Mirror kebuka)
- 🔋 Colok charger → muncul animasi baterai di notch
- 🎵 Waktu musik main → cover album + equalizer kecil di samping notch

## Build

```bash
cd ~/projects/NotchKu
./build.sh --install     # build + taruh di /Applications + jalanin
```

Butuh Xcode / Command Line Tools (`xcode-select --install`). macOS 14 (Sonoma) ke atas.

### Mac Intel

```bash
./build.sh --universal   # 1 app jalan di Apple Silicon + Intel → build/NotchKu-universal.zip
./build.sh --intel       # khusus Intel → build/NotchKu-intel.zip
```

Copy zip-nya ke Mac Intel, extract, pindahin `NotchKu.app` ke /Applications. Karena app-nya nggak
ditandatanganin pakai akun developer Apple, pertama kali buka: **klik kanan → Open**, atau di Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/NotchKu.app
```

Bisa juga copy folder project ini ke Mac Intel terus `./build.sh --install` langsung di sana.

Mac Intel nggak punya notch, jadi NotchKu muncul sebagai "pulau" hitam di tengah atas layar (di bawah menu bar).
Waktu lagi nggak ada aktivitas, pulaunya disembunyiin (bisa diatur di Pengaturan) — tinggal arahin kursor ke tengah atas layar.
Intel yang bisa: yang bisa install macOS Sonoma (MacBook Pro/Air 2018 ke atas, iMac 2019+, dll).

Pertama kali jalan, macOS bakal minta izin: Kalender, Kamera (pas buka Mirror), dan Automation ke Spotify/Music (pas ada lagu).

**Pengaturan**: klik ikon NotchKu di menu bar → Pengaturan… (⌘,), atau tombol ⚙️ di notch yang lagi kebuka.
Isinya: buka saat login, nyalain/matiin tiap fitur, live activity musik & charging, ukuran notch, jeda hover,
bayangan, persen baterai, getaran trackpad, sumber musik, dan mirror dibalik/nggak.
