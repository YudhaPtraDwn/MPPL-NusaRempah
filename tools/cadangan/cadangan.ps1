<#
.SYNOPSIS
  Cadangan harian basis data NusaRempah (dokumen v3.3: harian, RPO 24 jam). Dijalankan koordinator TI,
  sebaiknya lewat Task Scheduler setiap malam.

.DESCRIPTION
  1. Menghitung jumlah baris tiap tabel skema inti (manifes, dipakai uji_pulih.ps1 untuk mencocokkan).
  2. pg_dump format custom: skema inti + api_v1 (data & fungsi), lalu data akun masuk (auth.users, auth.identities).
  3. Menghitung SHA-256, menulis manifes JSON, dan menghapus cadangan lama di luar jumlah simpan.

  Alamat basis data (berisi kata sandi) TIDAK disimpan di repo. Ambil dari:
    - variabel lingkungan NR_DB_URL, atau
    - berkas tools\cadangan\.env.cadangan (sudah diabaikan git) berisi satu baris NR_DB_URL=postgresql://...
  Pakai "Session pooler" dari Supabase (Project Settings -> Database -> Connection string), port 5432.

  Berkas cadangan berisi data pribadi petani: simpan hanya di folder terenkripsi (BitLocker) milik koperasi,
  dan salin mingguan ke penyimpanan kedua (mis. diska eksternal terenkripsi) yang disimpan terpisah.

.EXAMPLE
  powershell -ExecutionPolicy Bypass -File tools\cadangan\cadangan.ps1 -Folder D:\NusaRempah-cadangan -Simpan 30
#>
param(
  [string]$Folder = $(if ($env:NR_CADANGAN_DIR) { $env:NR_CADANGAN_DIR } else { Join-Path $HOME 'NusaRempah-cadangan' }),
  [int]$Simpan = 30
)
$ErrorActionPreference = 'Stop'

function Get-AlatPg([string]$nama) {
  $c = Get-Command $nama -ErrorAction SilentlyContinue
  if ($c) { return $c.Source }
  $kandidat = Get-ChildItem 'C:\Program Files\PostgreSQL\*\bin\' -Filter "$nama.exe" -ErrorAction SilentlyContinue |
    Sort-Object FullName -Descending | Select-Object -First 1
  if ($kandidat) { return $kandidat.FullName }
  throw "$nama tidak ditemukan. Pasang PostgreSQL client (versi sama atau lebih baru dari server Supabase) lalu ulangi."
}

function Get-UrlDb {
  if ($env:NR_DB_URL) { return $env:NR_DB_URL }
  $berkas = Join-Path $PSScriptRoot '.env.cadangan'
  if (Test-Path $berkas) {
    foreach ($baris in Get-Content $berkas) {
      if ($baris -match '^\s*NR_DB_URL\s*=\s*(.+)\s*$') { return $Matches[1].Trim('"', "'", ' ') }
    }
  }
  throw 'NR_DB_URL belum diatur (variabel lingkungan atau tools\cadangan\.env.cadangan).'
}

# Hitung baris per tabel inti (tanpa menampilkan alamat/kata sandi).
$SqlHitung = @'
select table_name || '=' || (xpath('/row/n/text()', query_to_xml(format('select count(*) as n from %I.%I', table_schema, table_name), false, true, '')))[1]::text
  from information_schema.tables
 where table_schema = 'inti' and table_type = 'BASE TABLE'
 order by table_name;
'@

New-Item -ItemType Directory -Force -Path $Folder | Out-Null
$log = Join-Path $Folder 'cadangan.log'
function Write-Log([string]$teks) {
  $baris = '{0:yyyy-MM-dd HH:mm:ss} {1}' -f (Get-Date), $teks
  Add-Content -Path $log -Value $baris -Encoding UTF8
  Write-Host $baris
}

try {
  $pgDump = Get-AlatPg 'pg_dump'
  $psql = Get-AlatPg 'psql'
  $url = Get-UrlDb
  $stempel = Get-Date -Format 'yyyy-MM-dd_HHmm'
  $waktu = (Get-Date).ToUniversalTime().ToString('yyyy-MM-ddTHH:mm:ssZ')
  $berkas = Join-Path $Folder "nusarempah-$stempel.dump"
  $berkasAuth = Join-Path $Folder "nusarempah-$stempel-auth.dump"
  $manifes = Join-Path $Folder "nusarempah-$stempel.json"

  Write-Log "Mulai cadangan -> $berkas"
  $hitung = & $psql --no-psqlrc -At -v ON_ERROR_STOP=1 -c $SqlHitung $url
  if ($LASTEXITCODE -ne 0) { throw "psql gagal menghitung baris (kode $LASTEXITCODE)" }
  $tabel = [ordered]@{}
  foreach ($h in $hitung) { if ($h -match '^(.+)=(\d+)$') { $tabel[$Matches[1]] = [int64]$Matches[2] } }
  if ($tabel.Count -eq 0) { throw 'Tidak ada tabel inti terbaca; periksa alamat basis data.' }

  & $pgDump --format=custom --no-owner --no-privileges --schema=inti --schema=api_v1 --file=$berkas $url
  if ($LASTEXITCODE -ne 0) { throw "pg_dump inti/api_v1 gagal (kode $LASTEXITCODE)" }
  & $pgDump --format=custom --data-only --table=auth.users --table=auth.identities --file=$berkasAuth $url
  if ($LASTEXITCODE -ne 0) { throw "pg_dump akun auth gagal (kode $LASTEXITCODE)" }

  $info = Get-Item $berkas
  $sha = (Get-FileHash -Algorithm SHA256 -Path $berkas).Hash.ToLower()
  $shaAuth = (Get-FileHash -Algorithm SHA256 -Path $berkasAuth).Hash.ToLower()
  $isi = [ordered]@{
    waktu_cadangan = $waktu
    berkas = $info.Name
    ukuran_mb = [math]::Round($info.Length / 1MB, 2)
    sha256 = $sha
    berkas_auth = (Split-Path $berkasAuth -Leaf)
    sha256_auth = $shaAuth
    jumlah_tabel = $tabel.Count
    jumlah_baris = ($tabel.Values | Measure-Object -Sum).Sum
    tabel = $tabel
  }
  $isi | ConvertTo-Json -Depth 4 | Set-Content -Path $manifes -Encoding UTF8
  Write-Log ("Selesai: {0} MB, {1} tabel, {2} baris, sha256 {3}" -f $isi.ukuran_mb, $isi.jumlah_tabel, $isi.jumlah_baris, $sha)

  # Simpan N cadangan terbaru (beserta berkas auth & manifesnya).
  $lama = Get-ChildItem $Folder -Filter 'nusarempah-*.json' | Sort-Object Name -Descending | Select-Object -Skip $Simpan
  foreach ($m in $lama) {
    $dasar = $m.BaseName
    Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $Folder "$dasar.dump"), (Join-Path $Folder "$dasar-auth.dump"), $m.FullName
    Write-Log "Hapus cadangan lama $dasar"
  }
  exit 0
} catch {
  Write-Log "GAGAL: $($_.Exception.Message)"
  exit 1
}
