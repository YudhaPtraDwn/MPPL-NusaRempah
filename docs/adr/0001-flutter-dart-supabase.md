# ADR 0001: Flutter + Dart + Supabase (PostgreSQL)

- Status: diterima, 14 Des 2026 (Tahap 0)
- Menggantikan: stack di dokumen persiapan v3.1 (Kotlin/Compose, Room+SQLCipher, Ktor+Exposed)

## Keputusan

| Lapisan | v3.1 | Sekarang |
|---|---|---|
| Aplikasi Android | Kotlin + Jetpack Compose | **Flutter (Dart)** |
| Data lokal | Room + SQLCipher | **drift + SQLite3MultipleCiphers** (ChaCha20-Poly1305, MIT), kunci di Android Keystore |
| Server | Kotlin + Ktor + Exposed | **Supabase**: PostgreSQL + PostgREST + Auth + Edge Function |
| Aturan bisnis bersama | — | Paket Dart `nr_core` (dipakai aplikasi; matriks izin dibuat jadi SQL) |

## Alasan

1. **Biaya:** Supabase paket Free cukup untuk pilot dan demo final project.
2. **Satu bahasa (Dart)** untuk aplikasi dan aturan bersama, sehingga alih pengetahuan ke koordinator TI lebih ringan.
3. **Tetap memenuhi anti-ketergantungan vendor (Soal 6f):** inti datanya PostgreSQL standar dan semua komponen open source serta bisa di-host sendiri.
4. **Aturan keamanan di basis data:** izin per peran, append-only, dan audit berantai hash tetap berlaku walaupun klien diakali.

## Alternatif yang ditolak

- **Firebase (Firestore) sebagai backend utama:** tertutup dan hanya berjalan di Google, sehingga melanggar Soal 6f. Validasi server butuh Cloud Functions, yang menuntut paket berbayar. Laporan relasional (MOV, rekonsiliasi) juga sulit dibuat.
- **Server Dart sendiri + PostgreSQL:** paling patuh, tetapi hosting gratisnya hampir tidak ada dan kode yang harus ditulis paling banyak.

## Perbedaan dari v3.1 yang disengaja

| Hal | v3.1 | Sekarang | Alasan |
|---|---|---|---|
| Hash PIN | Argon2/bcrypt di server | PBKDF2-SHA256 (60.000 iterasi) **hanya di HP** | PIN hanya membuka aplikasi offline. Login server memakai rahasia perangkat 256-bit, yang jauh lebih kuat daripada 6 angka, sehingga PIN tidak pernah dikirim. DB lokal sudah terenkripsi dengan kunci Keystore. |
| "Reset PIN" oleh admin | Reset PIN | Admin menerbitkan **kode aktivasi baru**, lalu pengguna membuat PIN baru | Satu alur untuk aktivasi pertama, ganti HP, dan buka kunci. |
| Token terikat perangkat | Refresh token terikat ID perangkat | Setiap panggilan membawa header `x-nr-perangkat`, dicek terhadap perangkat aktif milik pengguna | Efeknya sama (HP dicabut langsung tertutup) tanpa memodifikasi Supabase Auth. |
| Nonaktifkan akun | Tidak bisa mencatat setelah sinkron | Sama; perangkat **tidak** dicabut, data tertunda tetap disimpan | Sesuai v3.1 Bagian 7. |
| Perangkat dicabut | Token dicabut, data lokal dihapus saat online | Sama. HP yang tak bisa login lagi tetap tahu statusnya lewat `api_v1.status_perangkat` | — |

## Konsekuensi

- Untuk pengujian lokal tanpa Docker dipakai PGlite (PostgreSQL WASM) dan tiruan kecil `auth.uid()`.
- Flutter 3.41 mengunci `meta 1.17`, sehingga `sqlite3` dibatasi < 3.6 (3.5.2 sudah mendukung sqlite3mc). Batas ini dilepas saat Flutter di-upgrade.
- Web koperasi (admin, keuangan, pengurus) dibangun di Rilis 1 di atas API yang sama.
