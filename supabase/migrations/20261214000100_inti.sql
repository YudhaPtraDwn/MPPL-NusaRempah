-- NusaRempah Digital — Tahap 0: skema inti.
--
-- Prinsip (dokumen persiapan v3.1, Bagian 6):
--  * Tabel ada di skema `inti` yang TIDAK diekspos ke klien. Klien hanya boleh
--    memanggil fungsi di skema `api_v1` (lihat migrasi 000300). Deny by default.
--  * Data bernilai audit tidak pernah di-UPDATE/DELETE. Perubahan = baris baru.
--  * Setiap tindakan penting tercatat di inti.audit yang berantai hash.
--
-- Hanya memakai fitur PostgreSQL standar (tanpa ekstensi), supaya bisa
-- dipasang ulang di PostgreSQL mana pun (syarat anti-ketergantungan vendor).

create schema if not exists inti;
create schema if not exists api_v1;

revoke all on schema inti from public;
revoke all on schema api_v1 from public;
grant usage on schema api_v1 to anon, authenticated, service_role;

-- Fungsi baru di api_v1 tidak otomatis bisa dipanggil siapa pun.
alter default privileges in schema api_v1 revoke execute on functions from public;
alter default privileges in schema inti revoke execute on functions from public;

-- ---------------------------------------------------------------------------
-- Peran & izin (isi tabel dibuat otomatis dari Dart, migrasi 000200)
-- ---------------------------------------------------------------------------
create type inti.peran as enum ('pengumpul', 'gudang', 'mutu', 'keuangan', 'admin', 'pendamping', 'pengurus');

-- Peran yang bekerja lewat aplikasi Android dan wajib terikat perangkat.
create function inti.peran_aplikasi(p inti.peran) returns boolean
language sql immutable set search_path = '' as $$
  select p in ('pengumpul', 'gudang', 'mutu')
$$;

create table inti.izin (
  kode text primary key
);

create table inti.izin_peran (
  peran inti.peran not null,
  izin text not null references inti.izin (kode),
  primary key (peran, izin)
);

-- ---------------------------------------------------------------------------
-- Wilayah pilot (laporan Varian H: satu kecamatan per provinsi)
-- ---------------------------------------------------------------------------
create table inti.wilayah (
  id smallint primary key,
  provinsi text not null,
  kecamatan text not null,
  gudang text not null,
  zona_waktu text not null  -- dipakai untuk menghitung "hari ke-" secara lokal
);

insert into inti.wilayah (id, provinsi, kecamatan, gudang, zona_waktu) values
  (1, 'Maluku', 'Leihitu Barat', 'Gudang Hila', 'Asia/Jayapura'),
  (2, 'Sulawesi Utara', 'Tombatu', 'Gudang Tombatu', 'Asia/Makassar'),
  (3, 'Nusa Tenggara Timur', 'Golewa', 'Gudang Golewa', 'Asia/Makassar');

-- ---------------------------------------------------------------------------
-- Pengguna, kode aktivasi, perangkat
-- ---------------------------------------------------------------------------
create table inti.pengguna (
  id uuid primary key default gen_random_uuid(),
  auth_uid uuid unique,                 -- diisi saat aktivasi pertama
  nama text not null check (length(btrim(nama)) between 3 and 80),
  no_hp text not null unique check (no_hp ~ '^\+62[0-9]{8,13}$'),
  peran inti.peran not null,
  wilayah_id smallint references inti.wilayah (id),
  aktif boolean not null default true,
  alasan_nonaktif text,
  dibuat_pada timestamptz not null default now(),
  dibuat_oleh uuid references inti.pengguna (id),
  -- Peran lapangan dan pendamping wajib terikat wilayah.
  constraint pengguna_wilayah_wajib check (peran in ('admin', 'keuangan', 'pengurus') or wilayah_id is not null),
  constraint pengguna_alasan_nonaktif check (aktif or alasan_nonaktif is not null)
);

create table inti.kode_aktivasi (
  id bigint generated always as identity primary key,
  pengguna_id uuid not null references inti.pengguna (id),
  kode_hash bytea not null unique,      -- sha256; kode asli hanya ditampilkan sekali
  kedaluwarsa timestamptz not null,
  dipakai_pada timestamptz,
  dibatalkan_pada timestamptz,
  diterbitkan_oleh uuid references inti.pengguna (id),
  diterbitkan_pada timestamptz not null default now()
);

create table inti.percobaan_aktivasi_gagal (
  id bigint generated always as identity primary key,
  waktu timestamptz not null default now()
);

create table inti.perangkat (
  id uuid primary key default gen_random_uuid(),
  pengguna_id uuid not null references inti.pengguna (id),
  id_perangkat_hash bytea not null,
  model text,
  versi_app text,
  status text not null default 'aktif' check (status in ('aktif', 'dicabut')),
  alasan_cabut text,
  diaktifkan_pada timestamptz not null default now(),
  dicabut_pada timestamptz,
  terakhir_sinkron timestamptz,
  jam_perangkat_terakhir timestamptz,
  constraint perangkat_alasan_cabut check (status = 'aktif' or alasan_cabut is not null)
);

-- Satu perangkat aktif per pengguna (dokumen v3.1, aturan akun & sesi).
create unique index perangkat_satu_aktif on inti.perangkat (pengguna_id) where status = 'aktif';

-- ---------------------------------------------------------------------------
-- Parameter (nilai bawaan dibuat otomatis dari Dart, migrasi 000200)
-- ---------------------------------------------------------------------------
create table inti.parameter (
  kunci text primary key,
  nilai text not null,
  tipe text not null check (tipe in ('bulat', 'versi')),
  min_nilai integer,
  maks_nilai integer,
  keterangan text not null,
  butuh_keputusan_board boolean not null default false,
  no_keputusan text,
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Jejak audit (P16): append-only + rantai hash agar perubahan diam-diam terdeteksi
-- ---------------------------------------------------------------------------
create table inti.audit (
  id bigint generated always as identity primary key,
  waktu timestamptz not null default clock_timestamp(),
  pelaku uuid references inti.pengguna (id),
  peran inti.peran,
  aksi text not null,
  objek text not null,
  objek_id text,
  sebelum jsonb,
  sesudah jsonb,
  alasan text,
  hash_sebelumnya bytea,
  hash bytea not null
);

create function inti.hash_audit(
  p_hash_sebelumnya bytea, p_waktu timestamptz, p_pelaku uuid, p_peran inti.peran, p_aksi text,
  p_objek text, p_objek_id text, p_sebelum jsonb, p_sesudah jsonb, p_alasan text
) returns bytea
language sql immutable set search_path = '' as $$
  select pg_catalog.sha256(
    coalesce(p_hash_sebelumnya, '\x'::bytea) ||
    pg_catalog.convert_to(concat_ws(chr(31),
      to_char(p_waktu at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US'),
      coalesce(p_pelaku::text, '-'), coalesce(p_peran::text, '-'), p_aksi, p_objek,
      coalesce(p_objek_id, '-'), coalesce(p_sebelum::text, '-'), coalesce(p_sesudah::text, '-'),
      coalesce(p_alasan, '-')), 'UTF8'))
$$;

create function inti.tolak_ubah() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise exception 'tabel % hanya boleh ditambah (append-only)', tg_table_name using errcode = '42501';
end
$$;

create trigger audit_append_only before update or delete on inti.audit
  for each row execute function inti.tolak_ubah();
create trigger audit_tanpa_truncate before truncate on inti.audit
  for each statement execute function inti.tolak_ubah();

-- Satu-satunya jalan menulis audit. Kunci advisory menjaga urutan rantai.
create function inti.catat_audit(
  p_pelaku uuid, p_aksi text, p_objek text, p_objek_id text,
  p_sebelum jsonb default null, p_sesudah jsonb default null, p_alasan text default null
) returns bigint
language plpgsql set search_path = '' as $$
declare
  v_prev bytea;
  v_waktu timestamptz := clock_timestamp();
  v_peran inti.peran;
  v_id bigint;
begin
  perform pg_catalog.pg_advisory_xact_lock(7151001);
  select a.hash into v_prev from inti.audit a order by a.id desc limit 1;
  select u.peran into v_peran from inti.pengguna u where u.id = p_pelaku;
  insert into inti.audit (waktu, pelaku, peran, aksi, objek, objek_id, sebelum, sesudah, alasan, hash_sebelumnya, hash)
  values (v_waktu, p_pelaku, v_peran, p_aksi, p_objek, p_objek_id, p_sebelum, p_sesudah, p_alasan, v_prev,
          inti.hash_audit(v_prev, v_waktu, p_pelaku, v_peran, p_aksi, p_objek, p_objek_id, p_sebelum, p_sesudah, p_alasan))
  returning id into v_id;
  return v_id;
end
$$;

-- ---------------------------------------------------------------------------
-- Pemeriksa identitas & izin
-- ---------------------------------------------------------------------------

-- Perangkat yang dipakai klien dikirim lewat header `x-nr-perangkat`
-- (PostgREST menaruh header di request.headers).
create function inti.perangkat_dari_header() returns uuid
language plpgsql stable set search_path = '' as $$
declare
  v text := nullif(current_setting('request.headers', true), '')::json ->> 'x-nr-perangkat';
begin
  return v::uuid;
exception when invalid_text_representation then
  return null;
end
$$;

-- Mengembalikan pengguna yang sedang memanggil bila aktif, punya izin, dan
-- (untuk peran aplikasi) memakai perangkat aktif miliknya. Selain itu menolak
-- dengan errcode 42501 (PostgREST: HTTP 403).
create function inti.wajib_izin(p_izin text) returns inti.pengguna
language plpgsql stable set search_path = '' as $$
declare
  u inti.pengguna;
begin
  select * into u from inti.pengguna p where p.auth_uid = auth.uid() and p.aktif;
  if not found then
    raise exception 'tidak_terautentikasi' using errcode = '42501';
  end if;
  if p_izin is not null and not exists (
    select 1 from inti.izin_peran ip where ip.peran = u.peran and ip.izin = p_izin
  ) then
    raise exception 'izin_ditolak:%', p_izin using errcode = '42501';
  end if;
  if inti.peran_aplikasi(u.peran) and not exists (
    select 1 from inti.perangkat d
    where d.id = inti.perangkat_dari_header() and d.pengguna_id = u.id and d.status = 'aktif'
  ) then
    raise exception 'perangkat_tidak_aktif' using errcode = '42501';
  end if;
  return u;
end
$$;

-- RLS aktif di semua tabel tanpa policy untuk klien: lapisan kedua bila suatu
-- hari skema inti tidak sengaja diekspos.
alter table inti.izin enable row level security;
alter table inti.izin_peran enable row level security;
alter table inti.wilayah enable row level security;
alter table inti.pengguna enable row level security;
alter table inti.kode_aktivasi enable row level security;
alter table inti.percobaan_aktivasi_gagal enable row level security;
alter table inti.perangkat enable row level security;
alter table inti.parameter enable row level security;
alter table inti.audit enable row level security;
