# Runbook: memasang NusaRempah di Supabase

Untuk koordinator TI. Semua langkah bisa diulang di proyek Supabase baru atau di PostgreSQL
mana pun (lihat bagian terakhir). Ini sekaligus syarat UAT "membangun ulang sistem dari repo".

## 1. Buat proyek (sekali)

1. Daftar di supabase.com memakai **email koperasi**, bukan email pribadi vendor.
2. Buat proyek baru. Region: yang terdekat dengan Indonesia (Singapore).
3. Simpan *database password* di pengelola kata sandi koperasi.
4. Catat dari **Project Settings → API**:
   - **Project URL**: dipakai aplikasi.
   - **Publishable key** (anon): dipakai aplikasi, aman dibagikan.
   - **Secret / service role key**: **jangan pernah** dimasukkan ke aplikasi, chat, atau repo.

> Paket Free: proyek dijeda bila tidak dipakai sekitar seminggu. Buka dashboard sehari sebelum demo atau sidang.

## 2. Pasang skema

Lewat **SQL Editor**, jalankan berurutan isi berkas:

1. `supabase/migrations/20261214000100_inti.sql`
2. `supabase/migrations/20261214000200_data_acuan.sql` (dibuat otomatis, jangan diubah manual)
3. `supabase/migrations/20261214000300_api_v1.sql`
4. `supabase/migrations/20261215000400_multi_peran_aktivasi.sql` (Rilis 1: multi-peran, kode QR/jarak jauh)
5. `supabase/migrations/20261215000500_data_acuan_r1.sql` (dibuat otomatis dari `nr_core`)
6. `supabase/migrations/20261215000600_domain_r1.sql` (Rilis 1: petani, harga, transaksi, koreksi, gudang, opname)
7. `supabase/migrations/20261216000700_data_acuan_audit.sql` (dibuat otomatis: audit per bidang)
8. `supabase/migrations/20261216000800_audit_bidang_mutasi.sql` (audit per bidang, foto bukti, riwayat mutasi stok)
9. `supabase/migrations/20261217000900_r2_harga_wilayah_panduan.sql` (Rilis 2: harga per wilayah, papan harga, panduan mutu)
10. `supabase/migrations/20261217001000_data_acuan_r2.sql` (dibuat otomatis: izin Rilis 2)
11. `supabase/migrations/20261217001100_r2_bayar_fee.sql` (bayar transfer/tunai, ekspor & impor mutasi bank, fee pengumpul)
12. `supabase/migrations/20261217001200_r2_slip_ringkasan.sql` (slip WhatsApp, ringkasan bulanan petani)
13. `supabase/migrations/20261217001300_r2_portal_petani_aduan.sql` (verifikasi struk, riwayat petani, pengaduan)
14. `supabase/migrations/20261217001400_r2_nota_kertas.sql` (nota kertas masa transisi & pencocokan)
15. `supabase/migrations/20261217001500_data_acuan_nota.sql` (dibuat otomatis: parameter tanggal akhir nota kertas)
16. `supabase/migrations/20261217001600_r2_ekspor_csv.sql` (ekspor CSV: cek hak & catat unduhan)
17. `supabase/migrations/20261218001700_data_acuan_r3.sql` (dibuat otomatis: izin & parameter Rilis 3)
18. `supabase/migrations/20261218001800_r3_celah_r12.sql` (Rilis 3: tarik persetujuan, arsip & pulihkan gabung, HP cadangan, cek ulang grading)
19. `supabase/migrations/20261218001900_r3_batch.sql` (batch, label QR, pengiriman)
20. `supabase/migrations/20261218002000_r3_penerimaan_pembeli.sql` (penerimaan pembeli & penolakan mutu, Pareto)
21. `supabase/migrations/20261218002100_data_acuan_r3b.sql` (dibuat otomatis: izin uji telusur & survei)
22. `supabase/migrations/20261218002200_r3_data_bulanan.sql` (data bulanan MOV, survei, uji telusur, angka awal)
23. `supabase/migrations/20261218002300_r3_dasbor_mov.sql` (dasbor 7 indikator MOV, angka beku saat bulan dikunci)
24. `supabase/migrations/20261218002400_r3_portal_eksportir.sql` (portal telusur batch untuk pembeli/eksportir)
25. `supabase/migrations/20261218002500_data_acuan_r3c.sql` (dibuat otomatis: izin cadangan)
26. `supabase/migrations/20261218002600_r3_uji_pulih.sql` (catatan uji pemulihan cadangan)
27. `supabase/migrations/20261218002700_r3_alamat_portal.sql` (parameter bertipe alamat untuk label QR batch)
28. `supabase/migrations/20261218002800_data_acuan_r3d.sql` (dibuat otomatis: parameter alamat_portal)

Lebih praktis: tempel sekali isi `supabase/pasang/01_skema_lengkap.sql` (gabungan semuanya). Berkas ini dibuat ulang
dengan `node tools/pasang/gabung_skema.mjs` setiap ada migrasi baru, dan diuji terpasang utuh dengan
`node tools/dbtest/cek_skema_lengkap.mjs`.
Atau dengan Supabase CLI: `supabase link --project-ref REF` lalu `supabase db push`.

## 3. Buka skema API

**Integrations → Data API → tab Settings → Exposed schemas** (dulu di Project Settings → Data API): tambahkan `api_v1`.
Skema `inti` **jangan** ditambahkan.

## 4. Pasang Edge Function `aktivasi`

Dashboard **Edge Functions → Deploy new function**, nama `aktivasi`, isi dari
`supabase/pasang/02_fungsi_aktivasi.ts` (gabungan `index.ts` + `logika.ts` dalam satu file). Matikan **Verify JWT**.
Atau dengan CLI: `supabase functions deploy aktivasi --no-verify-jwt`.

Bila proyek memakai kunci API model baru dan fungsi tidak otomatis mendapat
`SUPABASE_SERVICE_ROLE_KEY`, tambahkan secret `NR_SERVICE_ROLE_KEY` berisi secret key
(**Edge Functions → Secrets**).

## 5. Admin pertama

Di SQL Editor:

```sql
select inti.bootstrap_admin('Nama Admin', '0812xxxxxxxx');
```

Hasilnya berisi `kode_aktivasi` (berlaku 24 jam, sekali pakai). Di web koperasi klik **"Pertama kali / lupa kata sandi? Pakai kode dari admin"**,
isi kode itu, no HP admin, dan kata sandi baru (minimal 10 karakter). Setelah itu admin masuk dengan
no HP + kata sandi. `bootstrap_admin` hanya bisa sekali; admin berikutnya dibuat dari menu **Pengguna**.

## 6. Membuat pengguna & mengaktifkan HP

Admin memakai menu **Pengguna** di web: tambah pengguna (satu orang boleh beberapa peran, kecuali
kombinasi terlarang), lalu dari tombol aksi:
- **Tampilkan QR aktivasi HP (tatap muka)**: berlaku 15 menit, dipindai aplikasi.
- **Kode HP lewat WhatsApp (jarak jauh)**: dikirim lewat WhatsApp; saat aktivasi pengguna juga mengetik no HP terdaftarnya.

Tanpa web (uji cepat): `supabase/pasang/03_pengguna_uji.sql`.

## 6a. Harga acuan

Pengumpul baru bisa mencatat pembelian setelah ada harga acuan yang berlaku. Admin/pengurus menerbitkannya
dari menu **Harga** (tanggal *sampai* wajib; versi baru mulai setelah versi lama berakhir).

## 7. Menjalankan aplikasi & web ke proyek ini

```powershell
cd apps/nr_app
flutter build apk --release --dart-define=NR_SUPABASE_URL=https://REF.supabase.co --dart-define=NR_SUPABASE_KEY=KUNCI_PUBLISHABLE
```

```powershell
cd apps/nr_web
flutter build web --release --dart-define=NR_SUPABASE_URL=https://REF.supabase.co --dart-define=NR_SUPABASE_KEY=KUNCI_PUBLISHABLE
```

Tanpa `--dart-define`, keduanya berjalan dalam **mode demo** (data contoh di memori, tidak ke server).
Isi `build/web` bisa ditaruh di hosting statis gratis mana pun. Pilot memakai **Cloudflare Pages** (gratis, bandwidth
tanpa batas, tidak "tidur"): proyek `nusarempah-koperasi` → https://nusarempah-koperasi.pages.dev.

Memasang versi baru (dari terminal sendiri; pertama kali `npx wrangler login` dan klik Allow di peramban):

```powershell
npx wrangler pages deploy apps/nr_web/build/web --project-name nusarempah-koperasi --branch main --commit-dirty=true
```

Pindah ke akun koperasi saat serah terima: buat proyek Pages baru di akun koperasi, deploy dengan perintah yang sama,
lalu ubah parameter **alamat_portal**. Domain sendiri (mis. `.id`) bisa ditambahkan di Pages → Custom domains.

Tautan untuk petani (dicetak di struk / papan pengumuman):
- `https://ALAMAT-WEB/?struk=KODE`: langsung memeriksa keaslian struk (isi QR struk: `NRS1:KODE`).
- `https://ALAMAT-WEB/?petani`: masuk riwayat petani (kode struk + 4 digit terakhir HP) dan kirim pengaduan.
- `https://ALAMAT-WEB/?batch=KODE` atau `?eksportir`: portal baca-saja pembeli/eksportir, telusur batch dari kode label QR
  sampai desa & luas lahan (nama petani disamarkan, tanpa kontak).

Setelah web dipasang, admin mengisi parameter **alamat_portal** (mis. `https://ALAMAT-WEB`) di menu **Parameter**.
Label QR batch di HP gudang lalu menampilkan "Telusuri asal batch: https://ALAMAT-WEB/?batch=KODE" untuk eksportir.
Label yang dicetak dari web selalu memakai alamat web itu sendiri. Isi QR tetap `NRB1:KODE` (dibaca aplikasi).

Setelah memasang rilis baru aplikasi lapangan, naikkan parameter `versi_app_minimum` dari menu **Parameter**
hanya bila semua HP sudah diperbarui; HP dengan versi lebih rendah akan diminta memperbarui sebelum sinkron.

## 8. Pindah dari Supabase (anti-ketergantungan vendor)

- Skema hanya memakai PostgreSQL standar, tanpa ekstensi. Bisa dipasang di PostgreSQL 15+ mana pun.
- Yang spesifik Supabase hanya tiga hal:
  - `auth.uid()`: membaca klaim `sub` JWT. Lihat tiruannya di `tools/dbtest/stub_supabase.sql`.
  - Role `anon`, `authenticated`, dan `service_role`.
  - PostgREST sebagai lapisan HTTP. PostgREST open source dan bisa dipasang sendiri.
- Edge Function hanya membutuhkan endpoint "buat/ubah pengguna auth". Penggantinya cukup layanan kecil di server mana pun.

## 9. Cadangan harian & uji pemulihan

Target (dokumen v3.3): cadangan **harian**, data hilang maksimal **24 jam** (RPO), layanan pulih maksimal **8 jam** (RTO),
uji pemulihan **tiap 3 bulan**. Paket Free Supabase tidak menyediakan cadangan yang bisa diunduh, jadi koordinator TI
membuatnya sendiri dengan `pg_dump`.

**Persiapan (sekali, di laptop/PC koordinator TI)**

1. Pasang PostgreSQL untuk Windows (installer EDB) dengan versi **sama atau lebih baru** dari server Supabase
   (lihat Project Settings → Infrastructure). Centang *Command Line Tools*; servernya dipakai untuk uji pemulihan.
2. Salin `tools/cadangan/contoh.env.cadangan` menjadi `tools/cadangan/.env.cadangan` (diabaikan git), lalu isi:
   - `NR_DB_URL`: Supabase → Project Settings → Database → Connection string → **Session pooler** (port 5432),
     dengan kata sandi basis data. Berkas ini rahasia: jangan dikirim lewat chat atau di-commit.
   - `NR_PULIH_URL`: PostgreSQL lokal untuk uji, mis. `postgresql://postgres:SANDI@localhost:5432/postgres`.
3. Siapkan folder cadangan di diska terenkripsi (BitLocker), mis. `D:\NusaRempah-cadangan`. Cadangan berisi data pribadi petani.

**Cadangan harian**

```powershell
powershell -ExecutionPolicy Bypass -File tools\cadangan\cadangan.ps1 -Folder D:\NusaRempah-cadangan -Simpan 30
```

- Menghasilkan `nusarempah-TANGGAL.dump` (skema `inti` + `api_v1`), `nusarempah-TANGGAL-auth.dump` (akun masuk),
  dan manifes `.json` (jumlah baris tiap tabel, SHA-256). Cadangan di luar 30 terbaru dihapus otomatis.
- Jadwalkan di **Task Scheduler**: harian 23.00, "Run whether user is logged on or not", aksi
  `powershell.exe -ExecutionPolicy Bypass -File "...\tools\cadangan\cadangan.ps1" -Folder D:\NusaRempah-cadangan`.
- Periksa `cadangan.log` di folder cadangan tiap Senin. Seminggu sekali salin folder ke diska kedua yang disimpan terpisah.

**Uji pemulihan (tiap 3 bulan, dan setelah perubahan besar)**

```powershell
powershell -ExecutionPolicy Bypass -File tools\cadangan\uji_pulih.ps1 -Folder D:\NusaRempah-cadangan
```

- Skrip memeriksa SHA-256, membuat basis data sementara di PostgreSQL **uji** (menolak alamat Supabase),
  memulihkan cadangan terbaru, mencocokkan jumlah baris dengan manifes, mencoba view & fungsi utama, mengukur durasi,
  lalu menghapus basis data sementara (pakai `-Pertahankan` untuk memeriksanya).
- Hasil tertulis di `hasil-uji-pulih-TANGGAL.json`. Admin membuka web → **Uji pemulihan** → **Catat uji**, menempel
  isi berkas itu, lalu Simpan. Catatan tidak bisa diubah/dihapus dan tercatat di audit; pengurus bisa memeriksanya.
- Beranda admin & pengurus mengingatkan bila uji terakhir lewat 3 bulan atau durasinya melebihi RTO.

**Memulihkan sungguhan (bencana)**

1. Buat proyek Supabase baru (bagian 1), pasang skema (bagian 2–4).
2. Pulihkan data: `pg_restore --data-only --disable-triggers --no-owner --no-privileges -d "URL_PROYEK_BARU" nusarempah-TANGGAL.dump`
   lalu `pg_restore --data-only --no-owner -d "URL_PROYEK_BARU" nusarempah-TANGGAL-auth.dump`.
   (`--disable-triggers` perlu karena tabel append-only menolak tulis biasa; pakai pengguna `postgres`.)
3. Ganti URL & kunci publik di build aplikasi/web (bagian 7). Data yang belum sempat terkirim tetap aman di antrean HP
   dan terkirim saat sinkron berikutnya.

## Catatan Security Advisor (wajar, sesuai desain)

- *RLS Enabled No Policy* di skema `inti`: memang sengaja (tolak semua akses langsung).
- *SECURITY DEFINER function executable* di `api_v1`: memang inilah API-nya; setiap fungsi
  memeriksa izin lewat `inti.wajib_izin`. Yang sengaja bisa dipanggil anon (publik): `status_perangkat`,
  `verifikasi_struk`, `masuk_petani`, `riwayat_petani`, `keluar_petani`, `kirim_aduan`, `cek_aduan`, `telusur_batch`.
  Semuanya dibatasi jumlah percobaan per IP dan tidak membuka data pribadi.
- *Leaked password protection* (Auth): fitur paket berbayar. Penggantinya: kata sandi web minimal 10 karakter,
  pembatasan laju login bawaan Supabase Auth, dan akun web dibuat lewat kode aktivasi dari admin. Verifikasi dua langkah lewat SMS
  juga tidak dipasang karena SMS berbayar; keputusan ini dicatat di dokumen v3.4.

## Pemeriksaan setelah pemasangan

```sql
select count(*) from inti.izin_peran;          -- 76 baris (49 izin, sesuai matriks Dart)
select * from inti.parameter order by kunci;   -- 11 parameter bawaan (termasuk akhir_nota_kertas, alamat_portal)
select count(*) from inti.kombinasi_peran_terlarang;  -- 3 kombinasi
select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace
 where n.nspname = 'api_v1';                   -- 101 fungsi API (8 di antaranya publik/anon)
```
