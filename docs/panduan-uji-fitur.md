# Panduan uji semua fitur NusaRempah Digital (Rilis 1–3)

Ada dua cara menguji:

| Cara | Untuk apa | Butuh |
|---|---|---|
| **A. Mode demo** | Melihat semua layar dengan cepat, presentasi, latihan | Peramban saja (web) atau `flutter run` (aplikasi) |
| **B. Uji live (ujung ke ujung)** | Membuktikan alur nyata pilot: HP → server → web → portal | Web live, APK, 2 HP Android (atau 1 HP + emulator) |

Data mode demo ada di memori peramban/HP dan hilang saat dimuat ulang. Mode demo tidak pernah menyentuh Supabase.
Uji live menulis ke proyek Supabase **pengembangan**, bukan data koperasi sungguhan.

---

## A. Mode demo

### Web demo

- Alamat (setelah dipasang, lihat bagian D): `https://demo.nusarempah-koperasi.pages.dev`
- Atau di komputer sendiri: `cd apps/nr_web` lalu `flutter run -d chrome`.
- Semua akun demo memakai kata sandi `rahasia-demo-1`:

| No HP | Peran | Yang bisa dicoba |
|---|---|---|
| 081200000001 | Admin | Semua menu: pengguna, aktivasi HP, parameter, persetujuan, audit, HP cadangan, uji pemulihan |
| 081200000002 | Keuangan | Pembayaran transfer/tunai, impor mutasi, fee pengumpul, tanda tangan opname |
| 081200000003 | Pengurus | Dasbor MOV, data bulanan, audit per bidang, uji pemulihan (baca) |
| 081200000004 | Pendamping | Petani, pengaduan, survei paham harga, tarik persetujuan |

- Portal petani (tombol di halaman masuk): kode struk `K7M2Q9XA3B` + 4 angka HP `0001`.
- Portal eksportir: kode batch `BX7K2M9QRA`.
- Katalog pembeli: tombol **Calon pembeli: katalog & keunggulan** di halaman masuk, atau tambahkan `?katalog` di alamat. Kirim permintaan penawaran, lalu masuk sebagai admin → **Permintaan pembeli** untuk mengirim penawaran.

### Aplikasi demo

`cd apps/nr_app` lalu `flutter run` (HP/emulator tersambung). Di layar aktivasi masukkan salah satu kode:

| Kode | Akun |
|---|---|
| DEMO-AGEN | Pengumpul (menu Pembelian) |
| DEMO-GDNG | Gudang (menu Gudang) |
| DEMO-GDMT | Gudang + mutu (menu Gudang & Mutu) |
| DEMO-MUTU | Mutu |
| WAJJ-AGEN | Aktivasi jarak jauh: wajib ketik no HP `081200000011` |

Lalu buat PIN 6 angka (bukan angka sama/berurutan).

---

## B. Uji live

### B1. Persiapan (sekali)

1. **Web:** https://nusarempah-koperasi.pages.dev
2. **APK:** `dist/NusaRempah-Rilis3-uji.apk`, pasang di HP (izinkan "pasang dari sumber tak dikenal").
3. **Akun live yang sudah ada:**

| Nama | No HP (akhir) | Peran | Wilayah |
|---|---|---|---|
| Admin Koperasi (uji) | …0009 | admin (web) | – |
| Andi | …7890 | keuangan (web) | – |
| Anto | …6543 | pengurus (web) | – |
| Pengumpul Uji | …0001 | pengumpul (HP) | 1 Maluku |
| Gudang Uji | …0002 | gudang (HP) | 1 Maluku |
| Budi | …5678 | gudang (HP) | 1 Maluku |
| Mutu Uji | …0003 | mutu (HP) | **2 Sulut** |

   Kata sandi admin ada di `.env.uji.local` (jangan dibagikan). Akun web lain: kata sandi yang kamu buat saat
   aktivasi; kalau lupa, admin → **Pengguna** → terbitkan kode → "Pertama kali / lupa kata sandi?" di halaman masuk.

4. **Lengkapi akun** (masuk sebagai admin → **Pengguna**):
   - Tambah **pendamping** wilayah 1 (untuk pengaduan, survei, tarik persetujuan).
   - Mutu Uji ada di wilayah 2, padahal pengumpul & gudang di wilayah 1 (cek kelas karung akan ditolak "Kode struk tidak
     ditemukan di wilayah Anda"). Tambahkan peran **mutu** ke Gudang Uji
     (gudang+mutu boleh), atau buat akun mutu baru di wilayah 1.
5. **Aktifkan HP:** admin → **Pengguna** → pilih orang → tampilkan **QR aktivasi** (berlaku 15 menit) → di HP buka
   aplikasi → pindai. Jarak jauh: kode WhatsApp + ketik no HP terdaftar.
   - HP 1 = Pengumpul Uji; HP 2 = Gudang Uji (+ mutu).
   - Hanya 1 HP? Selesaikan bagian pengumpul, sinkron, lalu **Akun → Keluar dari HP ini** (antrean harus kosong) dan
     aktivasi akun berikutnya.
6. **Harga:** admin/keuangan → **Harga** → pastikan ada harga acuan **berlaku** untuk wilayah 1 (cengkeh/pala, kelas A–C).
   HP lalu **Sinkron**.

### B2. Skenario ujung ke ujung

Centang tiap butir. Kolom "Fitur" mengacu ke kode di dokumen persiapan.

**1. Pengumpul (HP 1)**

| Langkah | Hasil yang diharapkan | Fitur |
|---|---|---|
| Pembelian → Petani → tambah petani (nama, desa, HP, lahan, persetujuan) | Petani tersimpan; nama mirip ditandai kemungkinan ganda | F1 |
| Aktifkan **mode pesawat**, Catat pembelian 2–3 transaksi (kelas A & B, alasan wajib untuk B/C) | Tersimpan offline, badge antrean di ikon sinkron | F2, F9 |
| Buka struk | QR + kode struk tampil di layar, bisa dibagikan sebagai gambar | F2 |
| Kirim lewat WhatsApp | WhatsApp terbuka berisi slip | F10 |
| Matikan mode pesawat → Sinkron | Antrean 0; transaksi muncul di web **Transaksi** | F9 |
| Akun → mode latihan, catat 1 transaksi | Bertanda LATIHAN, tidak pernah terkirim | P1 |
| Ajukan koreksi transaksi (alasan) | Masuk ke web **Persetujuan**; pengumpul tidak bisa menyetujui sendiri | P5, P10 |
| Salah PIN 5× | Aplikasi terkunci sampai admin menerbitkan kode baru | Keamanan |

**2. Gudang (HP 2)**

| Langkah | Hasil | Fitur |
|---|---|---|
| Gudang → Terima → timbang ulang transaksi pengumpul | Selisih > 3% ditandai dan menahan fee | F3 |
| Gudang → Nota kertas → input nota (foto wajib) | Tercatat; nomor ganda ditolak; pencocokan di Beranda | P11 |
| Gudang → Stok, lalu Opname | Opname menunggu tanda tangan keuangan di web | F4, P13 |
| Gudang → Batch → susun (1 komoditas, 1 kelas) | Label QR `NRB1:KODE` + teks "Telusuri asal batch: https://nusarempah-koperasi.pages.dev/?batch=KODE" | F11 |
| Kirim batch (tujuan, angkutan, berat) | Batch terkunci, stok keluar otomatis | F12 |

**3. Mutu (HP 2 bila gudang+mutu)**

| Langkah | Hasil | Fitur |
|---|---|---|
| Mutu → Cek kelas karung (kode struk) | Kelas awal tidak ditampilkan; hasil per pengumpul di web Beranda | F7 |
| Mutu → Penerimaan pembeli untuk batch terkirim (kg diterima/turun kelas/ditolak + alasan) | Tersimpan; Pareto alasan di web Batch | F8 |
| Admin → web **Data bulanan** → ambil sampel uji telusur (acak dari batch terkirim); lalu HP mutu → Uji telusur → pindai label tiap batch sampel | Rantai batch → transaksi → petani tampil; hasil tertelusur ya/tidak | P15 |

**4. Web: keuangan (Andi)**

| Langkah | Hasil | Fitur |
|---|---|---|
| Persetujuan koreksi (oleh orang lain, bukan pengaju) | Transaksi terkoreksi, riwayat tetap | P5 |
| Pembayaran → ekspor daftar bayar transfer, lalu impor mutasi bank | Tagihan cocok jadi lunas | F5 |
| Pembayaran tunai lewat pengumpul → pengumpul konfirmasi di HP (Pembelian → Bayar & fee) | Lunas setelah serah terima dikonfirmasi | F5 |
| Fee pengumpul | Fee 0,5%; yang selisih timbang ditahan | F6, P2 |
| Stok & opname → tanda tangan | Opname terkunci | F4 |

**5. Petani & publik (peramban HP, tanpa login)**

| Langkah | Hasil | Fitur |
|---|---|---|
| Halaman masuk → Petani → cek struk (kode struk) | Data struk sah tanpa data pribadi | P3 |
| Masuk riwayat: kode struk + 4 angka akhir HP petani | Hanya transaksi petani itu; salah 5× dikunci sementara | P12 |
| Kirim pengaduan (boleh tanpa nama) → cek status dengan kodenya | Masuk ke web **Pengaduan**; pendamping menindaklanjuti dengan tenggat 3 hari kerja | P4 |
| Pembeli/eksportir: buka tautan di label batch atau ketik kodenya | Asal sampai desa & luas lahan, nama petani tersamar, tanpa harga/kontak | P6 |
| Calon pembeli: buka `?katalog` | Katalog cengkeh & pala per kelas, keunggulan, dan bukti mutu dari bulan yang sudah dikunci (kosong bila belum ada bulan terkunci); tanpa harga & stok | S1 |
| Katalog → **Minta penawaran** → isi perusahaan, negara, kontak, komoditas, kelas, kg (≥ 50), bulan kirim | Muncul kode **PP…** sebagai bukti permintaan, status "Diterima, menunggu dihubungi" | S2 |
| Admin → **Permintaan pembeli** → Tindak lanjut → Dihubungi, lalu Penawaran (harga/kg, berlaku sampai, syarat) | Status berubah; kontak pembeli hanya terlihat di sini; tercatat di audit | S3 |
| Katalog → ketik kode PP → **Cek bukti** | Bukti penawaran: harga/kg, nilai total, berlaku sampai, syarat; tanpa kontak | S2–S3 |
| Pembeli di bukti penawaran → **Terima penawaran** → ketik ulang email/WA yang diisi saat meminta | Status "Diterima pembeli, menunggu konfirmasi"; waktu balasan tersimpan sebagai bukti | S3 |
| Pembeli → **Minta nego** (harga yang diminta + alasan) atau **Tolak** (alasan) | Status "Pembeli minta nego" / "Dibatalkan"; admin melihat balasan di Permintaan pembeli | S3 |
| Admin → Tindak lanjut: pembeli menerima → **Konfirmasi sepakat**; pembeli nego → **Revisi penawaran** (pembeli bisa membalas lagi) atau Batal | Bukti di katalog ikut berubah; sepakat/batal tidak bisa diubah lagi; semua tercatat di audit | S3 |

**6. Web: admin, pengurus, pendamping**

| Langkah | Hasil | Fitur |
|---|---|---|
| Pendamping → Data bulanan → survei paham harga | Tersimpan per kecamatan | P15 |
| Keuangan → Data bulanan → biaya per jenis & transaksi luar sistem | Tersimpan | P15 |
| Admin → Data bulanan → kunci bulan (alasan) | Terkunci; perubahan berikutnya hanya koreksi beralasan | P15 |
| Dasbor MOV (pilih bulan berjalan) | 7 indikator dengan target 3 & 6 bulan; angka beku setelah bulan dikunci | F14 |
| Pendamping → Tarik persetujuan petani | Kontak & rekening terhapus, riwayat transaksi tetap | Privasi |
| Admin → Petani → arsip / gabung / pulihkan gabung | Beralasan, tercatat | Bagian 6.3 |
| Admin → Monitor sinkron, HP cadangan, cabut HP | HP dicabut menghapus data lokalnya saat online | P8 |
| Admin → Parameter (mis. ambang selisih) | Wajib alasan; fee wajib nomor keputusan board | Parameter |
| Audit (admin semua; pengurus/keuangan/pendamping per bidang) | Setiap aksi di atas tercatat; verifikasi rantai hash utuh | N3 |
| Unduh CSV di tabel mana pun | Berkas terunduh; unduhan tercatat di audit | P17 |
| Admin → Uji pemulihan → Catat uji (tempel JSON hasil `uji_pulih.ps1`) | Status lulus/jatuh tempo, pengurus bisa membaca | Cadangan |

### B3. Uji negatif (harus ditolak)

- Pengumpul membuka data petani pengumpul lain → tidak terlihat.
- Koreksi disetujui oleh orang yang sama dengan pengajunya → ditolak.
- Membuat akun dengan peran pengumpul+gudang atau keuangan+admin → ditolak.
- Kode batch draf / asal-asalan di portal eksportir → "Batch tidak ditemukan".
- Ubah data bulanan yang sudah terkunci tanpa koreksi admin → ditolak.
- Web lama diam → keluar otomatis.
- Permintaan penawaran di bawah 50 kg atau bulan kirim lewat → ditolak; lebih dari 5 permintaan per jam dari satu IP → "Terlalu banyak percobaan".
- Sepakat atas penawaran yang lewat masa berlaku → ditolak, kirim penawaran baru dulu. Batal tanpa alasan → ditolak.
- Membalas penawaran dengan kontak yang salah → "Kontak tidak cocok"; salah 5× untuk kode yang sama → dikunci sementara. Membalas penawaran yang kedaluwarsa atau sudah dibalas → ditolak.
- Selain admin membuka menu Permintaan pembeli → tidak tampil.

---

## C. Uji otomatis (pengembang)

```powershell
cd tools/dbtest; node run.mjs                 # 925 uji basis data (tiap endpoint x semua peran, anon, tanpa login)
cd packages/nr_core; flutter test             # 39 uji aturan inti
cd apps/nr_app; flutter test                  # 52 uji aplikasi
cd apps/nr_web; flutter test                  # 39 uji web
node tools/dbtest/cek_skema_lengkap.mjs       # skema gabungan terpasang utuh
```

## D. Memasang web demo (opsional)

Build demo (tanpa `--dart-define`) ada di `apps/nr_web/build/web_demo`. Pasang ke cabang `demo` proyek yang sama:

```powershell
npx wrangler pages deploy apps/nr_web/build/web_demo --project-name nusarempah-koperasi --branch demo --commit-dirty=true
```

Hasilnya `https://demo.nusarempah-koperasi.pages.dev`; situs utama tidak berubah.

## Catatan

- Data uji live menumpuk di proyek pengembangan. Sebelum pilot sungguhan, pasang proyek Supabase baru atas nama
  koperasi mengikuti `runbook-supabase.md` (data uji tidak ikut).
- Temuan saat uji: catat langkah, akun, jam, dan tangkapan layar. Jejak audit membantu menelusuri yang terjadi.
