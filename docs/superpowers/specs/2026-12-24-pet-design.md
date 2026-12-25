# Pet kucing di NotchKu

Contoh yang sudah disetujui user (buka di browser):
- `2026-12-24-pet-mockup.html`: 8 ras, gerakan, dan cara mengelus.
- `2026-12-24-pet-rumah-mockup.html`: rumah (pakai **A, kamar penuh**, saran Claude yang tidak dikoreksi user), bola, dan keadaan khusus.
- Contoh interaktif karakter dan mainan (halaman pribadi user, disetujui 24 Des 2026): slider, template, tiang garukan, 3 mainan baru.

Tanda **(usul)** = diputuskan Claude, belum dibahas langsung dengan user.

## Kenapa
Biar notch terasa hidup: ada kucing kecil yang menemani kerja dan punya perasaan yang nyambung dari
waktu ke waktu. Notch adalah rumahnya.

## Goals
- Kucing piksel yang bebas jalan-jalan di layar dan bisa diseret pulang ke notch.
- Emosi yang konsisten: dibentuk parameter, kejadian, sifat, dan ingatan.
- Dirawat (makan, mandi, main, elus), bisa dibekukan, dikurung, mati, dan dihidupkan lagi.
- Tetap ringan dan tidak mengganggu kerja.

## Non-goals
- Kurung otomatis saat DND (dibatalkan user), Ollama, chat, lebih dari satu kucing sekaligus.
- Naik ke atas jendela app, versi Windows, suara (usul).

## Anti-goals (gagal walau jalan)
- Kucing bicara: tidak ada balon atau teks darinya. Perasaan hanya lewat gerak dan ekspresi.
- Melompat-lompat waktu dielus.
- Klik ke app lain tertahan oleh area kosong di sekitar kucing.
- Kucing mati karena Mac dimatikan, ditinggal libur, atau fiturnya dimatikan.
- Mac jadi berat.

## Kucingnya
- 8 ras, bentuknya beda-beda: Oren, Belang tiga, Kampung, Siam, Tuxedo, Scottish Fold, Persia, Sphynx.
- Pertama kali fitur dinyalakan, user mengadopsi: pilih ras dan beri nama. Ras bisa diganti di Pengaturan
  tanpa menghapus parameter dan ingatan. Umur dihitung sejak adopsi.
- Sifatnya diatur sendiri, lihat **Karakter**.
- 23 gerakan: 21 dari mockup pertama, **berburu** (merunduk, pantat goyang, mata melotot ke bola), dan **menggaruk**
  (berdiri, dua cakar bergantian menarik ke bawah; dipakai di tiang dan untuk tongkat bulu).
- Tampilan keadaan: kotor (noda), sekarat (pucat, terbaring), beku (balok es), dikurung (pintu berjeruji dan
  digembok), mati (arwah kucing dengan halo). Semuanya ada di mockup rumah.

## Karakter
Enam slider −100…100 di Pengaturan, 0 = kucing biasa. `t` = nilai / 100.

| Slider | Yang berubah |
|---|---|
| Cuek – Manja | kangen naik 10·2^t per jam; mencari kamu di kangen 70 − 20t; sabar di samping kursor 20·2^t detik; mencari lagi setelah 10·3^−t menit. Habis dielus: > ⅓ ikut kursor, < −⅓ pergi |
| Mager – Energik | energi terisi 25·2^t dan berkurang 8·2^−t per jam; capek main setelah 6·2^t tepukan; makin energik makin sering lari berputar-putar, makin mager makin sering tidur |
| Susah makan – Rakus | lapar 4·1,5^t per jam; rakus menunggu di mangkuk kalau kenyang < 30 + 40t, dan makan menambah senang 10t |
| Jorok – Rapi | kotor 1,5·2^−t per jam; rapi sering menjilat, jorok sering menggaruk badan dan ngambek dimandikan |
| Kalem – Usil | bosan 3·2^t per jam; t > 0,1 → menerkam kursor tiap 5/t menit selama dia di luar, tidak pernah waktu kamu mengetik; lebih sering menggaruk tiang |
| Ngambekan – Pemaaf | sakit hati di kangen 90 + 15t; membelakangi kamu 10·2^−t detik |

- **Template:** Khas rasnya, Biasa, Manja, Cuek, Energik, Mager, Rakus, Usil. Slider digeser dari template = "Atur sendiri".
- **Khas rasnya** adalah bawaan, juga untuk kucing yang sudah diadopsi, dan ikut berubah kalau rasnya diganti.
- Slider dilepas atau template dipilih → kalau bisa, dia langsung memperlihatkan sifat itu di layar. Parameternya tidak diubah.
- Angka di bawah tiap slider adalah angka yang benar-benar dipakai.

## Perilaku di layar
- Jalan ke segala arah di layar yang ada notch-nya, lalu berhenti untuk duduk, menguap, menjilat, atau tidur.
  Lebih sering beristirahat di pinggir layar.
- **Elus:** gosok kursor bolak-balik di badannya, tanpa klik (2 kali balik arah dalam 0,9 detik).
  Sekali lewat tidak dihitung.

  | Lagi apa | Reaksi |
  |---|---|
  | duduk / jalan | duduk tenang, merem, menyandar ke arah tangan, menguleni, sesekali satu hati kecil |
  | tidur / lesu | tetap rebahan dan senang, lalu lanjut tidur |
  | guling | tetap berguling |

- **Seret:** tahan klik di badan. Notch melebar sedikit seperti pintu, tanpa membuka panel. Dilepas di notch =
  pulang dan tinggal minimal 30 menit walaupun kangen. Dilepas di tempat lain = mendarat, lanjut jalan.
- **Getaran trackpad** (bisa dimatikan): dielus → mendengkur, irama "Bernapas" pilihan user dari tiga percobaan: 1 detik
  28 ketukan/detik, diam sebentar, 0,75 detik sedikit lebih jarang, diam lagi. Berhenti begitu tangannya diam. Satu ketukan
  waktu dia atau mainannya diangkat dan dilepas, juga waktu cakarnya kena mainan yang sedang dipegang. Hanya karena tangan
  user, tidak pernah waktu dia bergerak sendiri.
- **Kangen ≥ 70:** kalau di rumah, dia mengintip lalu keluar sendiri; duduk di samping kursor (tidak di bawahnya).
  Tidak digubris 20 detik → ngambek sebentar lalu pergi.
- **Mainan:** diseret dari kamar ke layar. Satu mainan di luar sekaligus; mengambil yang lain mengembalikan yang tadi.

  | Mainan | Yang terjadi |
  |---|---|
  | Bola | bisa dilempar, menggelinding, memantul. Dia mengejar, berburu, lalu menepuk |
  | Tikus putar | lari sendiri dan belok-belok; ditangkap, ditahan sebentar, lalu lepas dan kabur lagi |
  | Tongkat bulu | selama dipegang, bulunya mengayun ikut kursor; dia berdiri menepuk atau menerkam. Dilepas → tergeletak |
  | Kardus | dia loncat masuk, duduk, ngumpet tinggal mata, nongol kalau kursor mendekat, kadang tidur, lalu keluar. Kardusnya bisa diangkat bersama dia |

  - Dia lari keluar lewat pintu. Setelah 6 tepukan (tergantung sifat) dia capek dan berguling; mainannya dipegang lagi → main lagi.
  - Bola atau tikus ditahan user → dia menunggu di dekatnya. Mainan dimasukkan ke notch → dia ikut pulang.
  - **Mainan tidak pernah hilang sendiri.** Kucing pulang (dipanggil, dirawat, dikurung, diseret) → mainan tetap di layar.
    Diambil lagi dengan diseret ke notch atau menekan tempat kosongnya di kamar.
  - Dikurung → mainan bisa keluar, dia tidak. Beku, sekarat, atau mati → mainan tidak bisa diambil.
  - Yang bisa diklik hanya mainannya, area di sekitarnya tembus. Waktu dia menerkam kursor, klik tetap tembus.
- User sedang mengetik (tombol terakhir < 3 detik lalu) → tidak mendekati kursor.
- App fullscreen → kucing tidak tampil.

## Rumah (tab baru di notch)
```
┌────────────────────────────────────────────────────────────────┐
│ Mochi  Kenyang▓▓ Energi▓▓ Bersih▓▓ Senang▓▓ Kangen▓ Sayang▓▓   │
│                                            [Kurung] [Bekukan]  │
│ ┌────────────────────────────────────────────────────────────┐ │
│ │ kasur tiang mangkuk tikus bola tongkat bak kardus  pintu   │ │
│ └────────────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────┘
```
- Kondisi dan tombol ada di satu baris tipis di atas kamar.
- Selama energinya belum penuh dia tidur di kasur, juga begitu notch dibuka. Bangun kalau dirawat, disuruh keluar, atau
  energinya penuh. Yang dikurung tetap menunggu di pintu, yang lesu tetap rebahan.
- Perabot adalah tombolnya: mangkuk = makan, mainan = main (tekan) atau diseret keluar, bak = mandi, kasur = tidur,
  tiang = menggaruk, pintu = keluar atau pulang. Nama tindakannya muncul saat di-hover dan terbaca VoiceOver.
- Kucing berjalan ke perabot dulu, baru melakukan tindakannya. Bisa dielus dan diseret keluar dari kamar.
- Tiang garukan juga dipakai sendiri: habis bangun tidur dan sesekali waktu santai. Kadang dia masuk kardusnya.
- Parameter yang buruk berwarna oranye. Siang dan malam di jendela mengikuti jam Mac.
- Tab muncul hanya kalau fitur pet nyala. Makanan gratis dan tidak terbatas (usul).

## Parameter (0–100, angka usul)
Dihitung selama Mac menyala. Selisih waktu saat Mac tidur, mati, atau app tertutup dihitung **maksimal 8 jam**.

Angka "berubah sendiri" di bawah untuk kucing biasa; sifatnya mengubah angka itu (lihat **Karakter**).

| Parameter | Berubah sendiri | Karena user |
|---|---|---|
| Kenyang | −4/jam | makan +40 |
| Energi | −8/jam di luar, +25/jam tidur | main −10, tiap tepukan mainan −2, menggaruk tiang atau masuk kardus −3 |
| Bersih | −1,5/jam | mandi → 100, main −5, di luar −5 per 6 tepukan |
| Senang | −3/jam; tambah −3 kalau kenyang < 30, −2 kalau bersih < 30 | elus +10, main di kamar +15, tiap tepukan mainan +3, menggaruk tiang atau masuk kardus +5, musik +5/jam |
| Kangen (tinggi = buruk) | +10/jam | elus −30, main −20, tiap tepukan mainan −4 |
| Sayang | −1/jam hanya kalau kenyang 0 | elus/makan/mandi/main +2, maks +20 per hari |

Efek elus dihitung maksimal sekali per menit.

**Terluka:** terjadi kalau kangen ≥ 90 atau dikurung user > 2 jam. Elusan pertama → dia membelakangi kamu
10 detik (keduanya tergantung sifat); elusan berikutnya → luluh dan statusnya hilang. Ini aturan pasti, bukan pilihan model.

## Keadaan khusus
- **Kurung:** user mengunci dan membukanya. Dia tidak bisa keluar; parameter tetap jalan.
- **Beku:** semua parameter dan hitungan menuju mati berhenti. Klik es atau tombol untuk mencairkan.
  Mematikan fitur pet dianggap beku.
- **Mati:** kenyang < 30 lapar → < 10 lesu → 0 sekarat → mati setelah 48 jam Mac menyala di angka 0.
  Dari kenyang penuh itu sekitar 3 hari Mac menyala tanpa makan. Selisih saat Mac mati tidak pernah membunuhnya:
  paling jauh sampai sekarat. Makan sekali saja membatalkan sekarat.
- **Hidupkan lagi:** tombol di rumah. Sayang −40; kenyang, energi, bersih, senang jadi 50; kangen 0.
  Nama, umur, dan ingatan tetap.
- Keadaan ini bertahan setelah app dibuka ulang.

## Otak: aturan + model bawaan macOS
1. Aturan menghitung parameter dan memilih 3 tingkah yang masuk akal untuk kejadian itu.
2. Model menerima sifat, ringkasan keadaan, 5 ingatan terakhir, dan 3 pilihan (urutan diacak). Dia menulis
   perasaan singkat (tidak ditampilkan), lalu memilih satu.
3. App menjalankan gerakannya dan menyimpan ingatan.

- **Dipanggil saat:** user kembali setelah > 1 jam, mulai dielus, diberi makan, dimandikan, kurungan dibuka,
  dicairkan, dihidupkan lagi, dan musik mulai.
- **Pembatas:** paling sering sekali per menit; dilewati saat memori kritis, Low Power Mode, atau toggle mati.
- Reaksi pertama selalu dari aturan. Jawaban model dibuang kalau lewat 2 detik atau keadaan sudah berubah
  (diseret, dikurung, beku, mati).
- Model tidak tersedia (macOS < 26 atau Apple Intelligence mati) atau error → pilihan acak berbobot.
- Model tidak pernah mengubah angka parameter, status terluka, atau kematian.
- Ingatan: maksimal 20 kalimat pendek dari template, tanpa judul lagu, nama app, atau isi layar (usul).

Dasar pilihan ini (tes 24 Des 2026, M5 24 GB): dibebaskan memilih, model hampir selalu menjawab "senang";
dengan 3 pilihan tersaring hasilnya masuk akal kecuali untuk rasa terluka, karena itu "terluka" jadi aturan.
Sekitar 0,5 detik per keputusan; memori naik ±1,7 GB saat dipakai terus, lalu kembali.

## Pengaturan
- Pet nyala/mati (default mati, karena kucingnya bisa mati) (usul), ganti ras dan nama, template dan enam slider karakter.
- "Jangan keluar sendiri" (default mati), "Getaran trackpad waktu dielus dan main" dan "Pakai model untuk emosi" (default nyala).

## Approaches
1. **Aturan saja:** paling ringan, tapi polanya cepat terbaca dan tanpa model lokal.
2. **Aturan + model bawaan macOS:** dipilih user. Tanpa unduhan, offline, ringan; kecerdasannya terbatas.
3. **Aturan + qwen3.8 27B lewat Ollama:** ±17 GB dari RAM 24 GB, terlalu berat.

## Constraints
- Target tetap macOS 14; kode model dibungkus pengecekan ketersediaan.
- Gambar diperbarui maks 10×/detik, lebih pelan saat tidur, berhenti saat di rumah (notch tertutup), beku, atau layar mati.
  Target tambahan CPU rata-rata < 5% satu inti saat jalan dan ±0% saat di rumah (usul, diukur setelah jadi).
- Tanpa izin macOS baru dan tanpa data keluar dari Mac.
- Data di `~/Library/Application Support/NotchKu/pet.json`, ditulis atomik. File rusak disisihkan, tidak ditimpa.
  File dari versi sebelum ada karakter harus tetap terbaca, kucingnya tidak boleh hilang.

## Terserah builder
- Kucing hidup di panel transparan kecil sendiri yang mengikuti dia, di bawah level panel notch. Klik hanya diterima
  saat kursor di badan kucing; elus dibaca dari posisi kursor.
- Selama kucing diseret, deteksi hover notch tidak boleh membuka panel (`NotchController.tick`).
- Tab ke-8, baris kondisi, dan kamar harus tetap muat di notch Kecil (560×180); mockup dibuat untuk ukuran Besar.
- Logika parameter dan keadaan dipisah dari tampilan, dengan jam yang bisa disuntik supaya bisa dites.

## Selesai kalau
- Tes otomatis lolos untuk: penurunan parameter, batas 8 jam, urutan sampai mati, Mac mati tidak membunuh, beku,
  kurung, hidup lagi, terluka, elus vs sekali lewat, mainan (lempar, tepukan sampai capek, pulang, dikurung, tidak hilang sendiri), karakter (angka, file lama, ikut ras), serta cadangan saat model gagal atau terlambat.
- Dicoba di app: elus, seret pulang, lempar bola, keluar sendiri, klik di sebelah kucing tembus ke app di belakangnya.
- Beban CPU diukur dan dilaporkan.
