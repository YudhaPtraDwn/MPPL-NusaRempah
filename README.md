# NusaRempah Digital

Sistem pencatatan pembelian rempah offline-first untuk koperasi di tiga wilayah pilot:
Maluku (Leihitu Barat), Sulawesi Utara (Tombatu), dan NTT (Golewa).
Acuan fitur: laporan Varian H dan *Persiapan Aplikasi Android v3.4*.

Status: **Rilis 1–3 selesai dibangun** dan terpasang di proyek pengembangan; uji lapangan & UAT belum.
Web: https://nusarempah-koperasi.pages.dev · Cara menguji semua fitur: [docs/panduan-uji-fitur.md](docs/panduan-uji-fitur.md).

## Isi repo

| Folder | Isi |
|---|---|
| `packages/nr_core` | Aturan bisnis bersama (Dart murni): peran, matriks izin, parameter, uang/berat, PIN. **Sumber tunggal** matriks izin; SQL dibuat otomatis darinya. |
| `supabase/migrations` | Skema PostgreSQL: `inti` (tabel, tertutup) dan `api_v1` (fungsi yang boleh dipanggil klien). |
| `supabase/functions/aktivasi` | Edge Function aktivasi akun (satu-satunya pemakai kunci service role). |
| `apps/nr_app` | Aplikasi Android Flutter untuk pengumpul, gudang, dan mutu. |
| `apps/nr_web` | Web koperasi (admin, keuangan, pengurus, pendamping) + portal petani & eksportir. |
| `tools/cadangan` | Skrip cadangan harian (pg_dump) dan uji pemulihan. |
| `tools/dbtest` | Uji otomatis migrasi di PGlite (PostgreSQL tanpa Docker) dan logika Edge Function. |
| `docs/` | Runbook pemasangan, keputusan arsitektur (ADR). |

## Menjalankan uji

```powershell
cd packages/nr_core; flutter test         # 39 uji aturan inti + sinkron SQL
cd tools/dbtest; npm install; npm test    # 925 uji database + uji aktivasi
cd apps/nr_app; flutter test              # 52 uji aplikasi (termasuk enkripsi DB)
cd apps/nr_web; flutter test              # 39 uji web koperasi
```

## Menjalankan aplikasi

Tanpa konfigurasi, aplikasi berjalan dalam **mode demo** (backend tiruan, ditandai jelas di layar):

```powershell
cd apps/nr_app; flutter run
```

Dengan Supabase (lihat [docs/runbook-supabase.md](docs/runbook-supabase.md)):

```powershell
flutter run --dart-define=NR_SUPABASE_URL=https://PROYEK.supabase.co --dart-define=NR_SUPABASE_KEY=KUNCI_PUBLISHABLE
```

## Prinsip keamanan (ringkas)

- Klien tidak bisa membaca tabel. Semua akses lewat fungsi `api_v1.*` yang memeriksa peran, izin, dan perangkat.
- Matriks izin ditulis sekali di Dart; uji gagal bila SQL berbeda.
- Jejak audit append-only dengan rantai hash. Perubahan diam-diam terdeteksi oleh `api_v1.verifikasi_audit()`.
- Data lokal di HP dienkripsi (SQLite3MultipleCiphers), dengan kunci di Android Keystore.
- PIN hanya membuka aplikasi offline. Login ke server memakai rahasia perangkat 256-bit.
- HP yang dicabut admin menghapus data lokalnya saat online. Akun nonaktif berhenti mencatat, tetapi data tertundanya tetap disimpan.

## Lisensi

Kode milik koperasi. Semua komponen open source (PostgreSQL, Supabase, Flutter, SQLite3MultipleCiphers), sesuai syarat anti-ketergantungan vendor.
