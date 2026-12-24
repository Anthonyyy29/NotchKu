# Pet kucing di NotchKu

Contoh yang sudah disetujui user (buka di browser):
- `2026-12-24-pet-mockup.html`: 8 ras, gerakan, dan cara mengelus.
- `2026-12-24-pet-rumah-mockup.html`: rumah (pakai **A, kamar penuh**, saran Claude yang tidak dikoreksi user), bola, dan keadaan khusus.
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
- Sifat semua kucing: sok cuek tapi sebenarnya manja.
- 22 gerakan: 21 dari mockup pertama ditambah **berburu** (merunduk, pantat goyang, mata melotot ke bola).
- Tampilan keadaan: kotor (noda), sekarat (pucat, terbaring), beku (balok es), dikurung (pintu berjeruji dan
  digembok), mati (arwah kucing dengan halo). Semuanya ada di mockup rumah.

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
- **Kangen ≥ 70:** kalau di rumah, dia mengintip lalu keluar sendiri; duduk di samping kursor (tidak di bawahnya).
  Tidak digubris 20 detik → ngambek sebentar lalu pergi.
- **Bola:** diseret dari kamar ke layar, bisa dilempar, menggelinding, dan memantul di pinggir layar.
  - Dia lari keluar lewat pintu, mengejar, berburu, lalu menepuk bola. Setelah 6 tepukan dia capek dan berguling;
    bola disentuh user lagi → main lagi.
  - Bola ditahan user → dia mengikuti dan menunggu di dekatnya. Bola dimasukkan ke notch → dia ikut pulang.
  - Kucing pulang (dipanggil, dirawat, dikurung, diseret) → bola tetap di layar. Diambil lagi dengan diseret ke notch
    atau menekan tempat bola di kamar.
  - Dikurung → bola bisa keluar, dia tidak. Beku, sekarat, atau mati → bola tidak bisa diambil.
  - Yang bisa diklik hanya bolanya, area di sekitarnya tembus.
- User sedang mengetik (tombol terakhir < 3 detik lalu) → tidak mendekati kursor.
- App fullscreen → kucing tidak tampil.

## Rumah (tab baru di notch)
```
┌────────────────────────────────────────────────────────────────┐
│ Mochi  Kenyang▓▓ Energi▓▓ Bersih▓▓ Senang▓▓ Kangen▓ Sayang▓▓   │
│                                            [Kurung] [Bekukan]  │
│ ┌────────────────────────────────────────────────────────────┐ │
│ │ kasur  tiang   mangkuk   bola      bak mandi        pintu  │ │
│ └────────────────────────────────────────────────────────────┘ │
└────────────────────────────────────────────────────────────────┘
```
- Kondisi dan tombol ada di satu baris tipis di atas kamar.
- Selama energinya belum penuh dia tidur di kasur, juga begitu notch dibuka. Bangun kalau dirawat, disuruh keluar, atau
  energinya penuh. Yang dikurung tetap menunggu di pintu, yang lesu tetap rebahan.
- Perabot adalah tombolnya: mangkuk = makan, bola = main (tekan) atau diseret keluar, bak = mandi, kasur = tidur,
  pintu = keluar atau pulang. Nama tindakannya muncul saat di-hover dan terbaca VoiceOver.
- Kucing berjalan ke perabot dulu, baru melakukan tindakannya. Bisa dielus dan diseret keluar dari kamar.
- Parameter yang buruk berwarna oranye. Siang dan malam di jendela mengikuti jam Mac.
- Tab muncul hanya kalau fitur pet nyala. Makanan gratis dan tidak terbatas (usul).

## Parameter (0–100, angka usul)
Dihitung selama Mac menyala. Selisih waktu saat Mac tidur, mati, atau app tertutup dihitung **maksimal 8 jam**.

| Parameter | Berubah sendiri | Karena user |
|---|---|---|
| Kenyang | −4/jam | makan +40 |
| Energi | −8/jam di luar, +25/jam tidur | main −10, tiap tepukan bola −2 |
| Bersih | −1,5/jam | mandi → 100, main −5, bola di luar −5 per 6 tepukan |
| Senang | −3/jam; tambah −3 kalau kenyang < 30, −2 kalau bersih < 30 | elus +10, main di kamar +15, tiap tepukan bola +3, musik +5/jam |
| Kangen (tinggi = buruk) | +10/jam | elus −30, main −20, tiap tepukan bola −4 |
| Sayang | −1/jam hanya kalau kenyang 0 | elus/makan/mandi/main +1, maks +5 per hari |

Efek elus dihitung maksimal sekali per menit.

**Terluka:** terjadi kalau kangen ≥ 90 atau dikurung user > 2 jam. Elusan pertama → dia membelakangi kamu
10 detik; elusan berikutnya → luluh dan statusnya hilang. Ini aturan pasti, bukan pilihan model.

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
- Pet nyala/mati (default mati, karena kucingnya bisa mati) (usul), ganti ras dan nama.
- "Jangan keluar sendiri" dan "Pakai model untuk emosi" (default nyala).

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

## Terserah builder
- Kucing hidup di panel transparan kecil sendiri yang mengikuti dia, di bawah level panel notch. Klik hanya diterima
  saat kursor di badan kucing; elus dibaca dari posisi kursor.
- Selama kucing diseret, deteksi hover notch tidak boleh membuka panel (`NotchController.tick`).
- Tab ke-8, baris kondisi, dan kamar harus tetap muat di notch Kecil (560×180); mockup dibuat untuk ukuran Besar.
- Logika parameter dan keadaan dipisah dari tampilan, dengan jam yang bisa disuntik supaya bisa dites.

## Selesai kalau
- Tes otomatis lolos untuk: penurunan parameter, batas 8 jam, urutan sampai mati, Mac mati tidak membunuh, beku,
  kurung, hidup lagi, terluka, elus vs sekali lewat, bola (lempar, 6 tepukan, pulang, dikurung), serta cadangan saat model gagal atau terlambat.
- Dicoba di app: elus, seret pulang, lempar bola, keluar sendiri, klik di sebelah kucing tembus ke app di belakangnya.
- Beban CPU diukur dan dilaporkan.
