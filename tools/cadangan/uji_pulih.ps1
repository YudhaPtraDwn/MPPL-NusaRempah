<#
.SYNOPSIS
  Uji pemulihan cadangan NusaRempah (dokumen v3.3: tiap 3 bulan; RTO 8 jam). Hasilnya dicatat admin
  di web: menu "Uji pemulihan".

.DESCRIPTION
  1. Memeriksa SHA-256 berkas cadangan terhadap manifesnya.
  2. Membuat basis data sementara di PostgreSQL UJI (bukan produksi), memulihkan cadangan dengan pg_restore.
  3. Mencocokkan jumlah baris tiap tabel inti dengan manifes, mencoba view & fungsi utama, mengukur durasi.
  4. Menulis hasil-uji-pulih-*.json dan menampilkan isian yang tinggal disalin ke web.

  Alamat PostgreSQL uji dari NR_PULIH_URL atau baris NR_PULIH_URL=... di tools\cadangan\.env.cadangan,
  mis. postgresql://postgres:SANDI@localhost:5432/postgres (PostgreSQL lokal di laptop koordinator TI).
  Skrip menolak alamat Supabase supaya produksi tidak pernah ditimpa.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\cadangan\uji_pulih.ps1 -Folder D:\NusaRempah-cadangan
#>
param(
  [string]$Folder = $(if ($env:NR_CADANGAN_DIR) { $env:NR_CADANGAN_DIR } else { Join-Path $HOME 'NusaRempah-cadangan' }),
  [string]$Berkas,
  [switch]$Pertahankan
)
$ErrorActionPreference = 'Stop'

function Get-AlatPg([string]$nama) {
  $c = Get-Command $nama -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  $kandidat = Get-ChildItem 'C:\Program Files\PostgreSQL\*\bin\' -Filter "$nama.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1
  if ($kandidat) { return $kandidat.FullName }
  throw "$nama tidak ditemukan. Pasang PostgreSQL (versi sama atau lebih baru dari server Supabase)."
}

function Get-UrlUji {
  $u = $env:NR_PULIH_URL
  if (-not $u) {
    $f = Join-Path $PSScriptRoot '.env.cadangan'
    if (Test-Path $f) {
      foreach ($b in Get-Content $f) { if ($b -match '^\s*NR_PULIH_URL\s*=\s*(.+)\s*$') { $u = $Matches[1].Trim('"', "'", ' ') } }
    }
  }
  if (-not $u) { throw 'NR_PULIH_URL belum diatur (PostgreSQL uji, bukan produksi).' }
  if ($u -match 'supabase\.(co|com)') { throw 'NR_PULIH_URL menunjuk ke Supabase. Uji pemulihan hanya boleh ke PostgreSQL uji.' }
  return $u
}

# Ganti nama basis data di akhir alamat postgresql://.../NAMA?opsi
function Set-NamaDb([string]$url, [string]$nama) {
  if ($url -match '^(postgres(ql)?://[^/]+)/([^?]*)(\?.*)?$') { return "$($Matches[1])/$nama$($Matches[4])" }
  throw 'Format NR_PULIH_URL tidak dikenali (contoh: postgresql://postgres:SANDI@localhost:5432/postgres).'
}

$SqlHitung = @'
select table_name || '=' || (xpath('/row/n/text()', query_to_xml(format('select count(*) as n from %I.%I', table_schema, table_name), false, true, '')))[1]::text
  from information_schema.tables
 where table_schema = 'inti' and table_type = 'BASE TABLE'
 order by table_name;
'@

$psql = Get-AlatPg 'psql'
$pgRestore = Get-AlatPg 'pg_restore'
$urlUji = Get-UrlUji

if (-not $Berkas) {
  $m = Get-ChildItem $Folder -Filter 'nusarempah-*.json' | Where-Object { $_.Name -notlike '*hasil*' } | Sort-Object Name -Descending | Select-Object -First 1
  if (-not $m) { throw "Tidak ada cadangan di $Folder" }
  $Berkas = Join-Path $Folder ($m.BaseName + '.dump')
}
$manifesPath = [IO.Path]::ChangeExtension($Berkas, '.json')
if (-not (Test-Path $Berkas) -or -not (Test-Path $manifesPath)) { throw "Berkas atau manifes tidak ada: $Berkas" }
$manifes = Get-Content $manifesPath -Raw | ConvertFrom-Json

$jam = [Diagnostics.Stopwatch]::StartNew()
$catatan = New-Object System.Collections.Generic.List[string]
$berhasil = $true

# 1. Keutuhan berkas.
$sha = (Get-FileHash -Algorithm SHA256 -Path $Berkas).Hash.ToLower()
if ($sha -ne $manifes.sha256) { $berhasil = $false; $catatan.Add('SHA-256 tidak cocok dengan manifes (berkas rusak/berubah).') }

# 2. Pulihkan ke basis data sementara.
$namaDb = 'nr_uji_pulih_' + (Get-Date -Format 'yyyyMMdd_HHmmss')
$urlDb = Set-NamaDb $urlUji $namaDb
& $psql --no-psqlrc -q -v ON_ERROR_STOP=1 -c "create database $namaDb" $urlUji
if ($LASTEXITCODE -ne 0) { throw 'Gagal membuat basis data uji.' }
try {
  # Prasyarat yang di Supabase sudah ada: skema extensions (pgcrypto) & peran API.
  & $psql --no-psqlrc -q -v ON_ERROR_STOP=1 -c @'
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists auth;
create or replace function auth.uid() returns uuid language sql stable as $$ select null::uuid $$;
'@ $urlDb
  # pg_restore menulis peringatan ke stderr; di PowerShell 5.1 itu jadi ErrorRecord, jadi jangan dihentikan di sini.
  $ErrorActionPreference = 'Continue'
  $galatRestore = & $pgRestore --no-owner --no-privileges --dbname=$urlDb $Berkas 2>&1 | Out-String
  $kodeRestore = $LASTEXITCODE
  $ErrorActionPreference = 'Stop'
  if ($kodeRestore -ne 0) {
    $berhasil = $false
    $ringkas = (($galatRestore.Trim() -split "`n") | Select-Object -First 3) -join ' | '
    $catatan.Add("pg_restore melaporkan galat: $ringkas")
  }

  # 3. Cocokkan jumlah baris (cadangan diambil sesudah manifes dihitung, jadi boleh sama atau lebih banyak).
  $hasil = & $psql --no-psqlrc -At -c $SqlHitung $urlDb
  $pulih = @{}
  foreach ($h in $hasil) { if ($h -match '^(.+)=(\d+)$') { $pulih[$Matches[1]] = [int64]$Matches[2] } }
  $cocok = $true
  foreach ($p in $manifes.tabel.PSObject.Properties) {
    if (-not $pulih.ContainsKey($p.Name)) { $cocok = $false; $catatan.Add("Tabel $($p.Name) tidak terpulihkan."); continue }
    if ($pulih[$p.Name] -lt [int64]$p.Value) { $cocok = $false; $catatan.Add("Tabel $($p.Name): $($pulih[$p.Name]) baris, manifes $($p.Value).") }
  }
  $asap = & $psql --no-psqlrc -At -c "select (select count(*) from inti.transaksi_berlaku) || '/' || (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'api_v1')" $urlDb
  if ($LASTEXITCODE -ne 0 -or -not ($asap -match '^\d+/(\d+)$') -or [int]$Matches[1] -eq 0) {
    $berhasil = $false; $catatan.Add('View transaksi_berlaku atau fungsi api_v1 tidak bisa dipakai setelah pulih.')
  }
} finally {
  $jam.Stop()
  if (-not $Pertahankan) { & $psql --no-psqlrc -q -c "drop database if exists $namaDb" $urlUji }
}

$menit = [math]::Max(1, [math]::Ceiling($jam.Elapsed.TotalMinutes))
$jumlahBaris = ($pulih.Values | Measure-Object -Sum).Sum
$isi = [ordered]@{
  waktu_cadangan = $manifes.waktu_cadangan
  tanggal_uji = (Get-Date -Format 'yyyy-MM-dd')
  berkas = $manifes.berkas
  ukuran_mb = $manifes.ukuran_mb
  sha256 = $sha
  durasi_menit = $menit
  jumlah_tabel = $pulih.Count
  jumlah_baris = $jumlahBaris
  baris_cocok = $cocok
  berhasil = $berhasil
  catatan = ($catatan -join ' ')
}
$keluar = Join-Path $Folder ("hasil-uji-pulih-{0:yyyy-MM-dd_HHmm}.json" -f (Get-Date))
$isi | ConvertTo-Json | Set-Content -Path $keluar -Encoding UTF8

Write-Host ''
Write-Host '=== Salin ke web: menu Uji pemulihan -> Catat uji ==='
foreach ($k in $isi.Keys) { Write-Host ("{0,-15}: {1}" -f $k, $isi[$k]) }
Write-Host "Hasil juga disimpan di $keluar"
Write-Host 'Catatan: durasi di atas hanya pemulihan basis data; RTO 8 jam juga mencakup membuat proyek baru & memasang web/aplikasi.'
if ($berhasil -and $cocok) { exit 0 } else { exit 1 }
