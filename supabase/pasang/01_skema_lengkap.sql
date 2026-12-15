-- DIBUAT OTOMATIS dari supabase/migrations (semua berkas, urut nama). Jangan diubah manual.
-- Tempel seluruh isi file ini di SQL Editor Supabase, lalu Run. Cukup sekali di proyek baru.
-- Dibuat ulang dengan: node tools/pasang/gabung_skema.mjs

-- ===== migrations\20261214000100_inti.sql =====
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

-- ===== migrations\20261214000200_data_acuan.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart dan parameter.dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca')
;

insert into inti.izin_peran (peran, izin) values
  ('pengumpul', 'bayar.baca_binaan'),
  ('pengumpul', 'fee.baca_sendiri'),
  ('pengumpul', 'harga.baca'),
  ('pengumpul', 'koreksi.ajukan'),
  ('pengumpul', 'parameter.baca'),
  ('pengumpul', 'perangkat.aktivasi_sendiri'),
  ('pengumpul', 'petani.ajukan_ubah_sensitif'),
  ('pengumpul', 'petani.baca_binaan'),
  ('pengumpul', 'petani.daftar'),
  ('pengumpul', 'petani.ubah_kontak'),
  ('pengumpul', 'transaksi.baca_sendiri'),
  ('pengumpul', 'transaksi.catat'),
  ('gudang', 'batch.kelola'),
  ('gudang', 'harga.baca'),
  ('gudang', 'nota_kertas.input'),
  ('gudang', 'opname.kelola'),
  ('gudang', 'parameter.baca'),
  ('gudang', 'perangkat.aktivasi_sendiri'),
  ('gudang', 'petani.baca_nama'),
  ('gudang', 'stok.kelola'),
  ('gudang', 'transaksi.baca_semua'),
  ('mutu', 'batch.baca'),
  ('mutu', 'harga.baca'),
  ('mutu', 'parameter.baca'),
  ('mutu', 'penerimaan.catat'),
  ('mutu', 'perangkat.aktivasi_sendiri'),
  ('keuangan', 'aduan.baca_bayar'),
  ('keuangan', 'audit.baca'),
  ('keuangan', 'batch.baca'),
  ('keuangan', 'bayar.kelola'),
  ('keuangan', 'dasbor.baca'),
  ('keuangan', 'data_bulanan.isi'),
  ('keuangan', 'fee.kelola'),
  ('keuangan', 'harga.baca'),
  ('keuangan', 'koreksi.setujui_dibayar'),
  ('keuangan', 'opname.ttd_keuangan'),
  ('keuangan', 'parameter.baca'),
  ('keuangan', 'petani.baca_rekening'),
  ('keuangan', 'stok.baca'),
  ('keuangan', 'transaksi.baca_semua'),
  ('admin', 'aduan.catat'),
  ('admin', 'aduan.kelola'),
  ('admin', 'audit.baca'),
  ('admin', 'batch.baca'),
  ('admin', 'dasbor.baca'),
  ('admin', 'data_bulanan.isi'),
  ('admin', 'data_bulanan.kunci'),
  ('admin', 'harga.baca'),
  ('admin', 'harga.kelola'),
  ('admin', 'koreksi.setujui'),
  ('admin', 'parameter.baca'),
  ('admin', 'parameter.ubah'),
  ('admin', 'pengguna.kelola'),
  ('admin', 'perangkat.kelola'),
  ('admin', 'petani.baca_semua'),
  ('admin', 'petani.kelola'),
  ('admin', 'petani.setujui_ubah_sensitif'),
  ('admin', 'stok.baca'),
  ('admin', 'transaksi.baca_semua'),
  ('pendamping', 'aduan.catat'),
  ('pendamping', 'aduan.kelola'),
  ('pendamping', 'parameter.baca'),
  ('pengurus', 'audit.baca'),
  ('pengurus', 'dasbor.baca'),
  ('pengurus', 'data_bulanan.baca'),
  ('pengurus', 'parameter.baca')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false)
;

-- ===== migrations\20261214000300_api_v1.sql =====
-- NusaRempah Digital — Tahap 0: API v1.
--
-- Semua fungsi SECURITY DEFINER dengan search_path kosong, memeriksa izin lewat
-- inti.wajib_izin(), dan mencatat audit untuk setiap perubahan.
-- Kode galat (pesan) yang dipakai aplikasi:
--   42501 tidak_terautentikasi | izin_ditolak:<izin> | perangkat_tidak_aktif
--   22023 input_tidak_valid:<kolom> | no_keputusan_wajib | alasan_wajib
--   P0001 tidak_boleh_diri_sendiri
--   (tukar_kode_aktivasi mengembalikan {"galat": "kode_tidak_valid" | "terlalu_banyak_percobaan"})

-- ---------------------------------------------------------------------------
-- Pembantu internal
-- ---------------------------------------------------------------------------
create function inti.normalisasi_hp(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v text := regexp_replace(coalesce(p, ''), '[\s\-().]', '', 'g');
begin
  if v like '+62%' then return v; end if;
  if v like '62%' then return '+' || v; end if;
  if v like '0%' then return '+62' || substr(v, 2); end if;
  return v;
end
$$;

create function inti.wajib_alasan(p text) returns text
language plpgsql immutable set search_path = '' as $$
begin
  if length(btrim(coalesce(p, ''))) < 5 then
    raise exception 'alasan_wajib' using errcode = '22023';
  end if;
  return btrim(p);
end
$$;

-- Kode 8 karakter dari 32 simbol tanpa huruf/angka mirip (I, O, 0, 1): 40 bit acak.
create function inti.buat_kode_acak() returns text
language plpgsql volatile set search_path = '' as $$
declare
  abjad constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  b bytea := uuid_send(gen_random_uuid());
  idx int[] := array[0, 1, 2, 3, 4, 5, 7, 9];  -- hindari bit versi/varian UUID
  k text := '';
  i int;
begin
  foreach i in array idx loop
    k := k || substr(abjad, (get_byte(b, i) % 32) + 1, 1);
  end loop;
  return substr(k, 1, 4) || '-' || substr(k, 5, 4);
end
$$;

create function inti.hash_kode(p_kode text) returns bytea
language sql immutable set search_path = '' as $$
  select pg_catalog.sha256(pg_catalog.convert_to(upper(regexp_replace(coalesce(p_kode, ''), '[^A-Za-z0-9]', '', 'g')), 'UTF8'))
$$;

-- Menerbitkan kode aktivasi baru (berlaku 24 jam) dan membatalkan kode lama.
create function inti.terbitkan_kode(p_pengguna uuid, p_oleh uuid) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_kode text := inti.buat_kode_acak();
  v_exp timestamptz := now() + interval '24 hours';
begin
  update inti.kode_aktivasi set dibatalkan_pada = now()
   where pengguna_id = p_pengguna and dipakai_pada is null and dibatalkan_pada is null;
  insert into inti.kode_aktivasi (pengguna_id, kode_hash, kedaluwarsa, diterbitkan_oleh)
  values (p_pengguna, inti.hash_kode(v_kode), v_exp, p_oleh);
  return jsonb_build_object('kode_aktivasi', v_kode, 'kedaluwarsa', v_exp);
end
$$;

create function inti.ringkas_pengguna(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('id', u.id, 'nama', u.nama, 'no_hp', u.no_hp, 'peran', u.peran,
                            'wilayah_id', u.wilayah_id, 'aktif', u.aktif)
$$;

-- Admin pertama dibuat sekali lewat SQL editor (peran postgres). Tidak bisa
-- dipanggil klien karena skema inti tidak diberikan ke anon/authenticated.
create function inti.bootstrap_admin(p_nama text, p_no_hp text) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid;
begin
  if exists (select 1 from inti.pengguna where peran = 'admin') then
    raise exception 'admin sudah ada; gunakan api_v1.buat_pengguna' using errcode = 'P0001';
  end if;
  insert into inti.pengguna (nama, no_hp, peran) values (btrim(p_nama), inti.normalisasi_hp(p_no_hp), 'admin')
  returning id into v_id;
  perform inti.catat_audit(null, 'bootstrap_admin', 'pengguna', v_id::text, null,
                           (select inti.ringkas_pengguna(p) from inti.pengguna p where p.id = v_id), 'Pemasangan awal');
  return jsonb_build_object('pengguna_id', v_id) || inti.terbitkan_kode(v_id, null);
end
$$;

-- ---------------------------------------------------------------------------
-- Identitas
-- ---------------------------------------------------------------------------
create function api_v1.saya() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
begin
  return jsonb_build_object(
    'id', u.id, 'nama', u.nama, 'peran', u.peran,
    'wilayah', (select to_jsonb(w) from inti.wilayah w where w.id = u.wilayah_id),
    'izin', (select coalesce(jsonb_agg(ip.izin order by ip.izin), '[]'::jsonb) from inti.izin_peran ip where ip.peran = u.peran),
    'parameter', (select jsonb_object_agg(p.kunci, p.nilai) from inti.parameter p),
    'waktu_server', now());
end
$$;

-- ---------------------------------------------------------------------------
-- Parameter
-- ---------------------------------------------------------------------------
create function api_v1.daftar_parameter()
returns table (kunci text, nilai text, tipe text, min_nilai int, maks_nilai int, keterangan text,
               butuh_keputusan_board boolean, no_keputusan text, diubah_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('parameter.baca');
  return query select p.kunci, p.nilai, p.tipe, p.min_nilai, p.maks_nilai, p.keterangan,
                      p.butuh_keputusan_board, p.no_keputusan, p.diubah_pada
                 from inti.parameter p order by p.kunci;
end
$$;

create function api_v1.ubah_parameter(p_kunci text, p_nilai text, p_alasan text, p_no_keputusan text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('parameter.ubah');
  p inti.parameter;
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_nilai text := btrim(coalesce(p_nilai, ''));
begin
  select * into p from inti.parameter where kunci = p_kunci for update;
  if not found then
    raise exception 'input_tidak_valid:kunci' using errcode = '22023';
  end if;
  if p.tipe = 'bulat' then
    if v_nilai !~ '^[0-9]{1,9}$'
       or (p.min_nilai is not null and v_nilai::int < p.min_nilai)
       or (p.maks_nilai is not null and v_nilai::int > p.maks_nilai) then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
    v_nilai := (v_nilai::int)::text;
  elsif v_nilai !~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' then
    raise exception 'input_tidak_valid:nilai' using errcode = '22023';
  end if;
  if p.butuh_keputusan_board and length(btrim(coalesce(p_no_keputusan, ''))) = 0 then
    raise exception 'no_keputusan_wajib' using errcode = '22023';
  end if;
  update inti.parameter
     set nilai = v_nilai, no_keputusan = nullif(btrim(coalesce(p_no_keputusan, '')), ''),
         diubah_oleh = u.id, diubah_pada = now()
   where kunci = p_kunci;
  perform inti.catat_audit(u.id, 'ubah_parameter', 'parameter', p_kunci,
                           jsonb_build_object('nilai', p.nilai, 'no_keputusan', p.no_keputusan),
                           jsonb_build_object('nilai', v_nilai, 'no_keputusan', nullif(btrim(coalesce(p_no_keputusan, '')), '')),
                           v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- Pengguna & perangkat (admin)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_pengguna()
returns table (id uuid, nama text, no_hp text, peran inti.peran, wilayah_id smallint, aktif boolean,
               sudah_aktivasi boolean, perangkat_id uuid, perangkat_model text, versi_app text,
               terakhir_sinkron timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('pengguna.kelola');
  return query
    select u.id, u.nama, u.no_hp, u.peran, u.wilayah_id, u.aktif, u.auth_uid is not null,
           d.id, d.model, d.versi_app, d.terakhir_sinkron
      from inti.pengguna u
      left join inti.perangkat d on d.pengguna_id = u.id and d.status = 'aktif'
     order by u.aktif desc, u.nama;
end
$$;

create function api_v1.buat_pengguna(p_nama text, p_no_hp text, p_peran text, p_wilayah_id smallint default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_peran inti.peran;
  v_baru inti.pengguna;
begin
  begin
    v_peran := p_peran::inti.peran;
  exception when invalid_text_representation then
    raise exception 'input_tidak_valid:peran' using errcode = '22023';
  end;
  begin
    insert into inti.pengguna (nama, no_hp, peran, wilayah_id, dibuat_oleh)
    values (btrim(coalesce(p_nama, '')), inti.normalisasi_hp(p_no_hp), v_peran, p_wilayah_id, u.id)
    returning * into v_baru;
  exception
    when unique_violation then raise exception 'input_tidak_valid:no_hp_sudah_terdaftar' using errcode = '22023';
    when check_violation then raise exception 'input_tidak_valid:%', sqlerrm using errcode = '22023';
    when foreign_key_violation then raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end;
  perform inti.catat_audit(u.id, 'buat_pengguna', 'pengguna', v_baru.id::text, null, inti.ringkas_pengguna(v_baru), null);
  return jsonb_build_object('pengguna_id', v_baru.id) || inti.terbitkan_kode(v_baru.id, u.id);
end
$$;

-- Untuk aktivasi pertama, ganti HP, atau membuka kunci setelah salah PIN.
create function api_v1.terbitkan_kode_aktivasi(p_pengguna_id uuid, p_alasan text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if not exists (select 1 from inti.pengguna where id = p_pengguna_id and aktif) then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'terbitkan_kode_aktivasi', 'pengguna', p_pengguna_id::text, null, null, v_alasan);
  return inti.terbitkan_kode(p_pengguna_id, u.id);
end
$$;

create function api_v1.ubah_status_pengguna(p_pengguna_id uuid, p_aktif boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  t inti.pengguna;
begin
  select * into t from inti.pengguna where id = p_pengguna_id for update;
  if not found then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  if t.id = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  -- Larangan menonaktifkan diri sendiri sekaligus menjamin selalu tersisa
  -- minimal satu admin aktif (pemanggil adalah admin aktif yang lain).
  if t.aktif = p_aktif then
    return;
  end if;
  update inti.pengguna set aktif = p_aktif, alasan_nonaktif = case when p_aktif then null else v_alasan end
   where id = t.id;
  -- Perangkat TIDAK dicabut (dokumen v3.1 Bagian 7): akun nonaktif berhenti
  -- mencatat, tetapi transaksi tertunda di HP-nya tetap diterima saat sinkron.
  -- Penghapusan data lokal hanya untuk perangkat yang dicabut (hilang/diganti).
  if not p_aktif then
    update inti.kode_aktivasi set dibatalkan_pada = now()
     where pengguna_id = t.id and dipakai_pada is null and dibatalkan_pada is null;
  end if;
  perform inti.catat_audit(u.id, case when p_aktif then 'aktifkan_pengguna' else 'nonaktifkan_pengguna' end,
                           'pengguna', t.id::text, jsonb_build_object('aktif', t.aktif),
                           jsonb_build_object('aktif', p_aktif), v_alasan);
end
$$;

create function api_v1.cabut_perangkat(p_perangkat_id uuid, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('perangkat.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  d inti.perangkat;
begin
  update inti.perangkat set status = 'dicabut', alasan_cabut = v_alasan, dicabut_pada = now()
   where id = p_perangkat_id and status = 'aktif'
  returning * into d;
  if not found then
    raise exception 'input_tidak_valid:perangkat' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'cabut_perangkat', 'perangkat', d.id::text,
                           jsonb_build_object('status', 'aktif', 'pengguna_id', d.pengguna_id),
                           jsonb_build_object('status', 'dicabut'), v_alasan);
end
$$;

-- Status perangkat untuk HP itu sendiri. Bisa dipanggil tanpa login karena HP
-- yang sudah diganti/dicabut tidak bisa login lagi, padahal harus tahu bahwa ia
-- wajib menghapus data lokalnya. Yang bocor hanya status sebuah UUID acak
-- yang hanya diketahui HP itu dan admin.
create function api_v1.status_perangkat(p_perangkat_id uuid)
returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select d.status from inti.perangkat d where d.id = p_perangkat_id), 'tidak_dikenal')
$$;

-- ---------------------------------------------------------------------------
-- Aktivasi (hanya service_role, dipanggil Edge Function `aktivasi`)
-- ---------------------------------------------------------------------------
-- Langkah 1: tukar kode (atomik, sekali pakai). Untuk peran aplikasi sekaligus
-- mendaftarkan perangkat baru dan mencabut perangkat lama.
-- p_kanal: dari mana klien mengaktifkan ('aplikasi' = HP lapangan, 'web' = web koperasi).
-- Bila tidak cocok dengan peran, kode TIDAK dianggap terpakai.
create function api_v1.tukar_kode_aktivasi(p_kode text, p_kanal text, p_id_perangkat text default null,
                                           p_model text default null, p_versi_app text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  k inti.kode_aktivasi;
  t inti.pengguna;
  v_perangkat uuid;
  v_kanal text;
begin
  -- Galat dikembalikan sebagai nilai (bukan exception) supaya catatan percobaan
  -- gagal tetap tersimpan dan pembatas brute-force bekerja.
  if (select count(*) from inti.percobaan_aktivasi_gagal where waktu > now() - interval '15 minutes') >= 20 then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select * into k from inti.kode_aktivasi
   where kode_hash = inti.hash_kode(p_kode) and dipakai_pada is null and dibatalkan_pada is null
     and kedaluwarsa > now()
   for update;
  if found then
    select * into t from inti.pengguna where id = k.pengguna_id and aktif;
  end if;
  if t.id is null then
    insert into inti.percobaan_aktivasi_gagal default values;
    return jsonb_build_object('galat', 'kode_tidak_valid');
  end if;
  v_kanal := case when inti.peran_aplikasi(t.peran) then 'aplikasi' else 'web' end;
  if p_kanal is distinct from v_kanal then
    return jsonb_build_object('galat', 'kanal_tidak_sesuai', 'kanal', v_kanal);
  end if;
  if v_kanal = 'aplikasi' and length(coalesce(p_id_perangkat, '')) < 8 then
    raise exception 'input_tidak_valid:id_perangkat' using errcode = '22023';
  end if;

  update inti.kode_aktivasi set dipakai_pada = now() where id = k.id;

  if inti.peran_aplikasi(t.peran) then
    update inti.perangkat set status = 'dicabut', alasan_cabut = 'Diganti perangkat baru', dicabut_pada = now()
     where pengguna_id = t.id and status = 'aktif';
    insert into inti.perangkat (pengguna_id, id_perangkat_hash, model, versi_app)
    values (t.id, pg_catalog.sha256(convert_to(p_id_perangkat, 'UTF8')), left(p_model, 80), left(p_versi_app, 20))
    returning id into v_perangkat;
  end if;

  perform inti.catat_audit(t.id, 'aktivasi', 'pengguna', t.id::text, null,
                           jsonb_build_object('perangkat_id', v_perangkat, 'model', left(p_model, 80)), null);
  return jsonb_build_object('pengguna_id', t.id, 'auth_uid', t.auth_uid, 'peran', t.peran,
                            'kanal', v_kanal, 'perangkat_id', v_perangkat);
end
$$;

-- Langkah 2 (hanya aktivasi pertama): tautkan akun Supabase Auth ke pengguna.
create function api_v1.tautkan_auth(p_pengguna_id uuid, p_auth_uid uuid)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  update inti.pengguna set auth_uid = p_auth_uid where id = p_pengguna_id and auth_uid is null;
  if not found then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
end
$$;

-- ---------------------------------------------------------------------------
-- Sinkron perangkat
-- ---------------------------------------------------------------------------
create function api_v1.lapor_sinkron(p_versi_app text, p_jam_perangkat timestamptz)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('perangkat.aktivasi_sendiri');
  v_perangkat uuid := inti.perangkat_dari_header();
  v_min text := (select nilai from inti.parameter where kunci = 'versi_app_minimum');
  v_ambang int := (select nilai::int from inti.parameter where kunci = 'ambang_selisih_jam_menit');
  v_selisih numeric := abs(extract(epoch from (now() - p_jam_perangkat))) / 60;
  v_curiga boolean := v_selisih > v_ambang;
  v_perlu_update boolean;
begin
  begin
    v_perlu_update := string_to_array(split_part(coalesce(p_versi_app, '0.0.0'), '+', 1), '.')::int[]
                      < string_to_array(v_min, '.')::int[];
  exception when others then
    v_perlu_update := true;
  end;
  update inti.perangkat
     set terakhir_sinkron = now(), versi_app = left(p_versi_app, 20), jam_perangkat_terakhir = p_jam_perangkat
   where id = v_perangkat;
  if v_curiga then
    perform inti.catat_audit(u.id, 'jam_perangkat_mencurigakan', 'perangkat', v_perangkat::text, null,
                             jsonb_build_object('jam_perangkat', p_jam_perangkat, 'selisih_menit', round(v_selisih)), null);
  end if;
  return jsonb_build_object('waktu_server', now(), 'versi_minimum', v_min, 'perlu_update', v_perlu_update,
                            'jam_mencurigakan', v_curiga,
                            'parameter', (select jsonb_object_agg(p.kunci, p.nilai) from inti.parameter p));
end
$$;

-- ---------------------------------------------------------------------------
-- Audit
-- ---------------------------------------------------------------------------
create function api_v1.baca_audit(p_batas int default 50, p_sebelum_id bigint default null)
returns table (id bigint, waktu timestamptz, pelaku uuid, nama_pelaku text, peran inti.peran, aksi text,
               objek text, objek_id text, sebelum jsonb, sesudah jsonb, alasan text, hash text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('audit.baca');
  return query
    select a.id, a.waktu, a.pelaku, u.nama, a.peran, a.aksi, a.objek, a.objek_id, a.sebelum, a.sesudah,
           a.alasan, encode(a.hash, 'hex')
      from inti.audit a left join inti.pengguna u on u.id = a.pelaku
     where p_sebelum_id is null or a.id < p_sebelum_id
     order by a.id desc
     limit least(greatest(coalesce(p_batas, 50), 1), 500);
end
$$;

create function api_v1.verifikasi_audit() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  r inti.audit;
  v_prev bytea;
  n bigint := 0;
begin
  perform inti.wajib_izin('audit.baca');
  for r in select * from inti.audit order by id loop
    n := n + 1;
    if r.hash_sebelumnya is distinct from v_prev
       or r.hash <> inti.hash_audit(r.hash_sebelumnya, r.waktu, r.pelaku, r.peran, r.aksi, r.objek, r.objek_id,
                                    r.sebelum, r.sesudah, r.alasan) then
      return jsonb_build_object('utuh', false, 'jumlah', n, 'id_rusak_pertama', r.id);
    end if;
    v_prev := r.hash;
  end loop;
  return jsonb_build_object('utuh', true, 'jumlah', n, 'id_rusak_pertama', null);
end
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil: klien login (authenticated) hanya fungsi di bawah; anon tidak ada.
-- Izin per peran tetap diperiksa di dalam tiap fungsi.
-- ---------------------------------------------------------------------------
revoke execute on all functions in schema api_v1 from public, anon, authenticated, service_role;
revoke execute on all functions in schema inti from public;

grant execute on function
  api_v1.saya(),
  api_v1.daftar_parameter(),
  api_v1.ubah_parameter(text, text, text, text),
  api_v1.daftar_pengguna(),
  api_v1.buat_pengguna(text, text, text, smallint),
  api_v1.terbitkan_kode_aktivasi(uuid, text),
  api_v1.ubah_status_pengguna(uuid, boolean, text),
  api_v1.cabut_perangkat(uuid, text),
  api_v1.lapor_sinkron(text, timestamptz),
  api_v1.baca_audit(int, bigint),
  api_v1.verifikasi_audit()
to authenticated;

grant execute on function api_v1.status_perangkat(uuid) to anon, authenticated;

grant execute on function
  api_v1.tukar_kode_aktivasi(text, text, text, text, text),
  api_v1.tautkan_auth(uuid, uuid)
to service_role;

-- ===== migrations\20261215000400_multi_peran_aktivasi.sql =====
-- NusaRempah Digital — Rilis 1, bagian 1: multi-peran & aktivasi baru.
--
-- Keputusan 14 Des 2026 (dicatat di dokumen v3.3):
--  * Satu orang = satu akun dengan beberapa peran. Izin = gabungan izin semua
--    perannya PADA KANAL yang sedang dipakai (HP atau web). Pasangan peran yang
--    melanggar pemisahan tugas ditolak (tabel inti.kombinasi_peran_terlarang,
--    diisi dari Dart).
--  * Satu akun login (Supabase Auth) per kanal: HP memakai rahasia perangkat,
--    web memakai kata sandi. Keduanya menunjuk orang yang sama.
--  * Kode aktivasi punya kanal dan metode:
--      qr          tatap muka, berlaku 15 menit (HP saja);
--      jarak_jauh  dikirim ke WA nomor terdaftar, berlaku 24 jam, dan saat
--                  aktivasi pemakai WAJIB mengetik nomor HP terdaftarnya.
--  * Jejak audit mencatat izin yang dipakai (hash versi 2).

-- ---------------------------------------------------------------------------
-- Peran per pengguna
-- ---------------------------------------------------------------------------
create function inti.kanal_peran(p inti.peran) returns text
language sql immutable set search_path = '' as $$
  select case when inti.peran_aplikasi(p) then 'aplikasi' else 'web' end
$$;

create table inti.peran_pengguna (
  pengguna_id uuid not null references inti.pengguna (id),
  peran inti.peran not null,
  primary key (pengguna_id, peran)
);

create table inti.kombinasi_peran_terlarang (
  peran_a inti.peran not null,
  peran_b inti.peran not null,
  alasan text not null,
  primary key (peran_a, peran_b)
);

insert into inti.peran_pengguna (pengguna_id, peran) select id, peran from inti.pengguna;

-- Akun login per kanal.
create table inti.akun_auth (
  auth_uid uuid primary key,
  pengguna_id uuid not null references inti.pengguna (id),
  kanal text not null check (kanal in ('aplikasi', 'web')),
  dibuat_pada timestamptz not null default now(),
  unique (pengguna_id, kanal)
);

insert into inti.akun_auth (auth_uid, pengguna_id, kanal)
select auth_uid, id, inti.kanal_peran(peran) from inti.pengguna where auth_uid is not null;

alter table inti.pengguna drop constraint pengguna_wilayah_wajib;
alter table inti.pengguna drop column auth_uid;
alter table inti.pengguna drop column peran;

alter table inti.peran_pengguna enable row level security;
alter table inti.kombinasi_peran_terlarang enable row level security;
alter table inti.akun_auth enable row level security;

-- Validasi susunan peran (cermin periksaSusunanPeran di Dart).
create function inti.periksa_susunan_peran(p_peran inti.peran[], p_wilayah smallint) returns void
language plpgsql stable set search_path = '' as $$
begin
  if coalesce(cardinality(p_peran), 0) = 0 then
    raise exception 'input_tidak_valid:peran_kosong' using errcode = '22023';
  end if;
  if exists (select 1 from inti.kombinasi_peran_terlarang k
              where k.peran_a = any (p_peran) and k.peran_b = any (p_peran)) then
    raise exception 'input_tidak_valid:kombinasi_peran' using errcode = '22023';
  end if;
  if p_wilayah is null and exists (
    select 1 from unnest(p_peran) x where x not in ('admin', 'keuangan', 'pengurus')) then
    raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end if;
end
$$;

create function inti.peran_dari_teks(p text[]) returns inti.peran[]
language plpgsql immutable set search_path = '' as $$
begin
  return (select coalesce(array_agg(distinct x::inti.peran order by x::inti.peran), '{}') from unnest(p) x);
exception when invalid_text_representation then
  raise exception 'input_tidak_valid:peran' using errcode = '22023';
end
$$;

create function inti.peran_milik(p_pengguna uuid) returns inti.peran[]
language sql stable set search_path = '' as $$
  select coalesce(array_agg(pp.peran order by pp.peran), '{}') from inti.peran_pengguna pp where pp.pengguna_id = p_pengguna
$$;

-- ---------------------------------------------------------------------------
-- Jejak audit versi 2: mencatat izin yang dipakai, ikut di-hash
-- ---------------------------------------------------------------------------
alter table inti.audit add column versi smallint not null default 1;
alter table inti.audit add column izin text;
alter table inti.audit alter column versi set default 2;

create function inti.hash_audit_v2(
  p_hash_sebelumnya bytea, p_waktu timestamptz, p_pelaku uuid, p_peran inti.peran, p_izin text, p_aksi text,
  p_objek text, p_objek_id text, p_sebelum jsonb, p_sesudah jsonb, p_alasan text
) returns bytea
language sql immutable set search_path = '' as $$
  select pg_catalog.sha256(
    coalesce(p_hash_sebelumnya, '\x'::bytea) ||
    pg_catalog.convert_to(concat_ws(chr(31), 'v2',
      to_char(p_waktu at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US'),
      coalesce(p_pelaku::text, '-'), coalesce(p_peran::text, '-'), coalesce(p_izin, '-'), p_aksi, p_objek,
      coalesce(p_objek_id, '-'), coalesce(p_sebelum::text, '-'), coalesce(p_sesudah::text, '-'),
      coalesce(p_alasan, '-')), 'UTF8'))
$$;

create or replace function inti.catat_audit(
  p_pelaku uuid, p_aksi text, p_objek text, p_objek_id text,
  p_sebelum jsonb default null, p_sesudah jsonb default null, p_alasan text default null
) returns bigint
language plpgsql set search_path = '' as $$
declare
  v_prev bytea;
  v_waktu timestamptz := clock_timestamp();
  v_izin text := nullif(current_setting('nr.izin', true), '');
  v_peran inti.peran;
  v_id bigint;
begin
  perform pg_catalog.pg_advisory_xact_lock(7151001);
  select a.hash into v_prev from inti.audit a order by a.id desc limit 1;
  -- "Sebagai apa": peran pertama milik pelaku yang memberi izin yang dipakai.
  select pp.peran into v_peran
    from inti.peran_pengguna pp
    left join inti.izin_peran ip on ip.peran = pp.peran and ip.izin = v_izin
   where pp.pengguna_id = p_pelaku
   order by (ip.izin is null), pp.peran
   limit 1;
  insert into inti.audit (waktu, pelaku, peran, izin, versi, aksi, objek, objek_id, sebelum, sesudah, alasan,
                          hash_sebelumnya, hash)
  values (v_waktu, p_pelaku, v_peran, v_izin, 2, p_aksi, p_objek, p_objek_id, p_sebelum, p_sesudah, p_alasan, v_prev,
          inti.hash_audit_v2(v_prev, v_waktu, p_pelaku, v_peran, v_izin, p_aksi, p_objek, p_objek_id,
                             p_sebelum, p_sesudah, p_alasan))
  returning id into v_id;
  return v_id;
end
$$;

-- ---------------------------------------------------------------------------
-- Pemeriksa identitas & izin (multi-peran, per kanal)
-- ---------------------------------------------------------------------------
create or replace function inti.wajib_izin(p_izin text) returns inti.pengguna
language plpgsql stable set search_path = '' as $$
declare
  u inti.pengguna;
  v_kanal text;
begin
  select a.kanal into v_kanal from inti.akun_auth a where a.auth_uid = auth.uid();
  select p.* into u from inti.pengguna p
   where p.id = (select a.pengguna_id from inti.akun_auth a where a.auth_uid = auth.uid()) and p.aktif;
  if u.id is null then
    raise exception 'tidak_terautentikasi' using errcode = '42501';
  end if;
  if p_izin is not null and not exists (
    select 1 from inti.peran_pengguna pp join inti.izin_peran ip on ip.peran = pp.peran
     where pp.pengguna_id = u.id and ip.izin = p_izin and inti.kanal_peran(pp.peran) = v_kanal
  ) then
    raise exception 'izin_ditolak:%', p_izin using errcode = '42501';
  end if;
  if v_kanal = 'aplikasi' and not exists (
    select 1 from inti.perangkat d
     where d.id = inti.perangkat_dari_header() and d.pengguna_id = u.id and d.status = 'aktif'
  ) then
    raise exception 'perangkat_tidak_aktif' using errcode = '42501';
  end if;
  perform set_config('nr.izin', coalesce(p_izin, ''), true);
  perform set_config('nr.kanal', v_kanal, true);
  return u;
end
$$;

create or replace function inti.ringkas_pengguna(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('id', u.id, 'nama', u.nama, 'no_hp', u.no_hp, 'peran', inti.peran_milik(u.id),
                            'wilayah_id', u.wilayah_id, 'aktif', u.aktif)
$$;

-- ---------------------------------------------------------------------------
-- Kode aktivasi: kanal + metode
-- ---------------------------------------------------------------------------
alter table inti.kode_aktivasi add column kanal text not null default 'aplikasi' check (kanal in ('aplikasi', 'web'));
alter table inti.kode_aktivasi add column metode text not null default 'jarak_jauh' check (metode in ('qr', 'jarak_jauh'));
alter table inti.kode_aktivasi alter column kanal drop default;
alter table inti.kode_aktivasi alter column metode drop default;
alter table inti.kode_aktivasi add constraint kode_qr_hanya_aplikasi check (metode = 'jarak_jauh' or kanal = 'aplikasi');

drop function inti.terbitkan_kode(uuid, uuid);
create function inti.terbitkan_kode(p_pengguna uuid, p_oleh uuid, p_kanal text, p_metode text) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_kode text := inti.buat_kode_acak();
  v_exp timestamptz := now() + case when p_metode = 'qr' then interval '15 minutes' else interval '24 hours' end;
begin
  if p_kanal not in ('aplikasi', 'web') then
    raise exception 'input_tidak_valid:kanal' using errcode = '22023';
  end if;
  if p_metode not in ('qr', 'jarak_jauh') or (p_metode = 'qr' and p_kanal <> 'aplikasi') then
    raise exception 'input_tidak_valid:metode' using errcode = '22023';
  end if;
  if not exists (select 1 from inti.peran_pengguna pp
                  where pp.pengguna_id = p_pengguna and inti.kanal_peran(pp.peran) = p_kanal) then
    raise exception 'input_tidak_valid:kanal' using errcode = '22023';
  end if;
  update inti.kode_aktivasi set dibatalkan_pada = now()
   where pengguna_id = p_pengguna and kanal = p_kanal and dipakai_pada is null and dibatalkan_pada is null;
  insert into inti.kode_aktivasi (pengguna_id, kode_hash, kedaluwarsa, diterbitkan_oleh, kanal, metode)
  values (p_pengguna, inti.hash_kode(v_kode), v_exp, p_oleh, p_kanal, p_metode);
  return jsonb_build_object('kode_aktivasi', v_kode, 'kedaluwarsa', v_exp, 'kanal', p_kanal, 'metode', p_metode,
                            -- Isi QR: awalan supaya aplikasi tahu ini kode NusaRempah.
                            'isi_qr', case when p_metode = 'qr' then 'NR1:' || v_kode end);
end
$$;

create or replace function inti.bootstrap_admin(p_nama text, p_no_hp text) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid;
begin
  if exists (select 1 from inti.peran_pengguna where peran = 'admin') then
    raise exception 'admin sudah ada; gunakan api_v1.buat_pengguna' using errcode = 'P0001';
  end if;
  insert into inti.pengguna (nama, no_hp) values (btrim(p_nama), inti.normalisasi_hp(p_no_hp)) returning id into v_id;
  insert into inti.peran_pengguna (pengguna_id, peran) values (v_id, 'admin');
  perform inti.catat_audit(null, 'bootstrap_admin', 'pengguna', v_id::text, null,
                           (select inti.ringkas_pengguna(p) from inti.pengguna p where p.id = v_id), 'Pemasangan awal');
  return jsonb_build_object('pengguna_id', v_id) || inti.terbitkan_kode(v_id, null, 'web', 'jarak_jauh');
end
$$;

-- ---------------------------------------------------------------------------
-- API: identitas & pengguna (tanda tangan berubah: drop lalu buat ulang)
-- ---------------------------------------------------------------------------
create or replace function api_v1.saya() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
  v_kanal text := current_setting('nr.kanal', true);
begin
  return jsonb_build_object(
    'id', u.id, 'nama', u.nama, 'kanal', v_kanal,
    'peran', (select coalesce(jsonb_agg(pp.peran order by pp.peran), '[]'::jsonb) from inti.peran_pengguna pp
               where pp.pengguna_id = u.id and inti.kanal_peran(pp.peran) = v_kanal),
    'peran_semua', to_jsonb(inti.peran_milik(u.id)),
    'wilayah', (select to_jsonb(w) from inti.wilayah w where w.id = u.wilayah_id),
    'izin', (select coalesce(jsonb_agg(distinct ip.izin order by ip.izin), '[]'::jsonb)
               from inti.peran_pengguna pp join inti.izin_peran ip on ip.peran = pp.peran
              where pp.pengguna_id = u.id and inti.kanal_peran(pp.peran) = v_kanal),
    'parameter', (select jsonb_object_agg(p.kunci, p.nilai) from inti.parameter p),
    'waktu_server', now());
end
$$;

drop function api_v1.daftar_pengguna();
create function api_v1.daftar_pengguna()
returns table (id uuid, nama text, no_hp text, peran inti.peran[], wilayah_id smallint, aktif boolean,
               aktivasi_aplikasi boolean, aktivasi_web boolean, perangkat_id uuid, perangkat_model text,
               versi_app text, perangkat_diaktifkan timestamptz, terakhir_sinkron timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('pengguna.kelola');
  return query
    select u.id, u.nama, u.no_hp, inti.peran_milik(u.id), u.wilayah_id, u.aktif,
           exists (select 1 from inti.akun_auth a where a.pengguna_id = u.id and a.kanal = 'aplikasi'),
           exists (select 1 from inti.akun_auth a where a.pengguna_id = u.id and a.kanal = 'web'),
           d.id, d.model, d.versi_app, d.diaktifkan_pada, d.terakhir_sinkron
      from inti.pengguna u
      left join inti.perangkat d on d.pengguna_id = u.id and d.status = 'aktif'
     order by u.aktif desc, u.nama;
end
$$;

drop function api_v1.buat_pengguna(text, text, text, smallint);
create function api_v1.buat_pengguna(p_nama text, p_no_hp text, p_peran text[], p_wilayah_id smallint default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_peran inti.peran[] := inti.peran_dari_teks(p_peran);
  v_baru inti.pengguna;
begin
  perform inti.periksa_susunan_peran(v_peran, p_wilayah_id);
  begin
    insert into inti.pengguna (nama, no_hp, wilayah_id, dibuat_oleh)
    values (btrim(coalesce(p_nama, '')), inti.normalisasi_hp(p_no_hp), p_wilayah_id, u.id)
    returning * into v_baru;
  exception
    when unique_violation then raise exception 'input_tidak_valid:no_hp_sudah_terdaftar' using errcode = '22023';
    when check_violation then raise exception 'input_tidak_valid:%', sqlerrm using errcode = '22023';
    when foreign_key_violation then raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end;
  insert into inti.peran_pengguna (pengguna_id, peran) select v_baru.id, x from unnest(v_peran) x;
  perform inti.catat_audit(u.id, 'buat_pengguna', 'pengguna', v_baru.id::text, null, inti.ringkas_pengguna(v_baru), null);
  return jsonb_build_object('pengguna_id', v_baru.id);
end
$$;

create function api_v1.ubah_peran_pengguna(p_pengguna_id uuid, p_peran text[], p_wilayah_id smallint, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_peran inti.peran[] := inti.peran_dari_teks(p_peran);
  t inti.pengguna;
  v_lama jsonb;
begin
  select * into t from inti.pengguna where id = p_pengguna_id for update;
  if not found then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  -- Admin tidak mengubah perannya sendiri (mencegah menaikkan hak sendiri
  -- dan menjamin selalu ada admin lain yang mengubahnya).
  if t.id = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  perform inti.periksa_susunan_peran(v_peran, p_wilayah_id);
  v_lama := inti.ringkas_pengguna(t);
  delete from inti.peran_pengguna where pengguna_id = t.id and not (peran = any (v_peran));
  insert into inti.peran_pengguna (pengguna_id, peran) select t.id, x from unnest(v_peran) x on conflict do nothing;
  update inti.pengguna set wilayah_id = p_wilayah_id where id = t.id returning * into t;
  -- Peran HP dicabut semua: perangkatnya ikut dicabut (data lokal dihapus saat online).
  if not exists (select 1 from unnest(v_peran) x where inti.kanal_peran(x) = 'aplikasi') then
    update inti.perangkat set status = 'dicabut', alasan_cabut = 'Peran lapangan dicabut', dicabut_pada = now()
     where pengguna_id = t.id and status = 'aktif';
  end if;
  perform inti.catat_audit(u.id, 'ubah_peran_pengguna', 'pengguna', t.id::text, v_lama, inti.ringkas_pengguna(t), v_alasan);
end
$$;

drop function api_v1.terbitkan_kode_aktivasi(uuid, text);
create function api_v1.terbitkan_kode_aktivasi(p_pengguna_id uuid, p_kanal text, p_metode text, p_alasan text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_hasil jsonb;
begin
  if not exists (select 1 from inti.pengguna where id = p_pengguna_id and aktif) then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  v_hasil := inti.terbitkan_kode(p_pengguna_id, u.id, p_kanal, p_metode);
  perform inti.catat_audit(u.id, 'terbitkan_kode_aktivasi', 'pengguna', p_pengguna_id::text, null,
                           jsonb_build_object('kanal', p_kanal, 'metode', p_metode), v_alasan);
  return v_hasil;
end
$$;

-- Admin tidak bisa menonaktifkan admin terakhir lewat diri sendiri; versi
-- multi-peran dari fungsi Tahap 0 (isi sama, hanya baca peran dari tabel baru).
create or replace function api_v1.ubah_status_pengguna(p_pengguna_id uuid, p_aktif boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  t inti.pengguna;
begin
  select * into t from inti.pengguna where id = p_pengguna_id for update;
  if not found then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  if t.id = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  if t.aktif = p_aktif then
    return;
  end if;
  update inti.pengguna set aktif = p_aktif, alasan_nonaktif = case when p_aktif then null else v_alasan end
   where id = t.id;
  if not p_aktif then
    update inti.kode_aktivasi set dibatalkan_pada = now()
     where pengguna_id = t.id and dipakai_pada is null and dibatalkan_pada is null;
  end if;
  perform inti.catat_audit(u.id, case when p_aktif then 'aktifkan_pengguna' else 'nonaktifkan_pengguna' end,
                           'pengguna', t.id::text, jsonb_build_object('aktif', t.aktif),
                           jsonb_build_object('aktif', p_aktif), v_alasan);
end
$$;

-- "Keluar dari HP ini": pemilik mencabut perangkatnya sendiri. Aplikasi hanya
-- menawarkan tombol ini bila antrean kosong; jumlah tertunda tetap dikirim dan
-- ditolak bila > 0 sebagai pengaman kedua.
create function api_v1.keluar_perangkat(p_jumlah_tertunda int) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('perangkat.aktivasi_sendiri');
  v_perangkat uuid := inti.perangkat_dari_header();
begin
  if coalesce(p_jumlah_tertunda, 1) <> 0 then
    raise exception 'masih_ada_data_tertunda' using errcode = 'P0001';
  end if;
  update inti.perangkat set status = 'dicabut', alasan_cabut = 'Keluar dari HP ini (oleh pemilik)', dicabut_pada = now()
   where id = v_perangkat and pengguna_id = u.id and status = 'aktif';
  perform inti.catat_audit(u.id, 'keluar_perangkat', 'perangkat', v_perangkat::text, null, null, null);
end
$$;

-- ---------------------------------------------------------------------------
-- Aktivasi (service_role)
-- ---------------------------------------------------------------------------
drop function api_v1.tukar_kode_aktivasi(text, text, text, text, text);
create function api_v1.tukar_kode_aktivasi(p_kode text, p_kanal text, p_no_hp text default null,
                                           p_id_perangkat text default null, p_model text default null,
                                           p_versi_app text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  k inti.kode_aktivasi;
  t inti.pengguna;
  v_perangkat uuid;
  v_auth uuid;
  v_auth_baru uuid;
  v_email text;
begin
  if (select count(*) from inti.percobaan_aktivasi_gagal where waktu > now() - interval '15 minutes') >= 20 then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select * into k from inti.kode_aktivasi
   where kode_hash = inti.hash_kode(regexp_replace(coalesce(p_kode, ''), '^NR1:', ''))
     and dipakai_pada is null and dibatalkan_pada is null and kedaluwarsa > now()
   for update;
  if found then
    select * into t from inti.pengguna where id = k.pengguna_id and aktif;
  end if;
  -- Kode jarak jauh wajib disertai nomor HP terdaftar. Salah nomor = sama
  -- dengan kode salah (tidak membocorkan bahwa kodenya benar) dan kode TIDAK
  -- hangus, supaya orang yang memegang kode bocoran tidak bisa menghanguskannya.
  if t.id is not null and k.metode = 'jarak_jauh'
     and inti.normalisasi_hp(p_no_hp) is distinct from t.no_hp then
    t := null;
  end if;
  if t.id is null then
    insert into inti.percobaan_aktivasi_gagal default values;
    return jsonb_build_object('galat', 'kode_tidak_valid');
  end if;
  if p_kanal is distinct from k.kanal then
    return jsonb_build_object('galat', 'kanal_tidak_sesuai', 'kanal', k.kanal);
  end if;
  if k.kanal = 'aplikasi' and length(coalesce(p_id_perangkat, '')) < 8 then
    raise exception 'input_tidak_valid:id_perangkat' using errcode = '22023';
  end if;

  update inti.kode_aktivasi set dipakai_pada = now() where id = k.id;

  if k.kanal = 'aplikasi' then
    update inti.perangkat set status = 'dicabut', alasan_cabut = 'Diganti perangkat baru', dicabut_pada = now()
     where pengguna_id = t.id and status = 'aktif';
    insert into inti.perangkat (pengguna_id, id_perangkat_hash, model, versi_app)
    values (t.id, pg_catalog.sha256(convert_to(p_id_perangkat, 'UTF8')), left(p_model, 80), left(p_versi_app, 20))
    returning id into v_perangkat;
  end if;

  select a.auth_uid into v_auth from inti.akun_auth a where a.pengguna_id = t.id and a.kanal = k.kanal;
  -- ID akun auth dibuat tetap (deterministik) supaya percobaan ulang aman.
  v_auth_baru := case when k.kanal = 'aplikasi' then t.id
                      else (md5('web:' || t.id::text))::uuid end;
  v_email := case when k.kanal = 'aplikasi' then t.id::text || '@pengguna.nusarempah.invalid'
                  else substr(t.no_hp, 2) || '@web.nusarempah.invalid' end;

  perform inti.catat_audit(t.id, 'aktivasi', 'pengguna', t.id::text, null,
                           jsonb_build_object('kanal', k.kanal, 'metode', k.metode, 'perangkat_id', v_perangkat,
                                              'model', left(p_model, 80)), null);
  return jsonb_build_object('pengguna_id', t.id, 'auth_uid', v_auth, 'auth_id_baru', v_auth_baru, 'email', v_email,
                            'peran', inti.peran_milik(t.id), 'kanal', k.kanal, 'perangkat_id', v_perangkat);
end
$$;

drop function api_v1.tautkan_auth(uuid, uuid);
create function api_v1.tautkan_auth(p_pengguna_id uuid, p_auth_uid uuid, p_kanal text)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  insert into inti.akun_auth (auth_uid, pengguna_id, kanal) values (p_auth_uid, p_pengguna_id, p_kanal)
  on conflict do nothing;
  if not exists (select 1 from inti.akun_auth where pengguna_id = p_pengguna_id and kanal = p_kanal) then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
exception when foreign_key_violation or check_violation then
  raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
end
$$;

-- ---------------------------------------------------------------------------
-- Verifikasi audit: kenal versi 1 dan 2
-- ---------------------------------------------------------------------------
create or replace function api_v1.verifikasi_audit() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  r inti.audit;
  v_prev bytea;
  n bigint := 0;
  v_harus bytea;
begin
  perform inti.wajib_izin('audit.baca');
  for r in select * from inti.audit order by id loop
    n := n + 1;
    if r.versi = 1 then
      v_harus := inti.hash_audit(r.hash_sebelumnya, r.waktu, r.pelaku, r.peran, r.aksi, r.objek,
                                 r.objek_id, r.sebelum, r.sesudah, r.alasan);
    else
      v_harus := inti.hash_audit_v2(r.hash_sebelumnya, r.waktu, r.pelaku, r.peran, r.izin, r.aksi,
                                    r.objek, r.objek_id, r.sebelum, r.sesudah, r.alasan);
    end if;
    if r.hash_sebelumnya is distinct from v_prev or r.hash <> v_harus then
      return jsonb_build_object('utuh', false, 'jumlah', n, 'id_rusak_pertama', r.id);
    end if;
    v_prev := r.hash;
  end loop;
  return jsonb_build_object('utuh', true, 'jumlah', n, 'id_rusak_pertama', null);
end
$$;

drop function api_v1.baca_audit(int, bigint);
create function api_v1.baca_audit(p_batas int default 50, p_sebelum_id bigint default null)
returns table (id bigint, waktu timestamptz, pelaku uuid, nama_pelaku text, peran inti.peran, izin text, aksi text,
               objek text, objek_id text, sebelum jsonb, sesudah jsonb, alasan text, hash text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('audit.baca');
  return query
    select a.id, a.waktu, a.pelaku, u.nama, a.peran, a.izin, a.aksi, a.objek, a.objek_id, a.sebelum, a.sesudah,
           a.alasan, encode(a.hash, 'hex')
      from inti.audit a left join inti.pengguna u on u.id = a.pelaku
     where p_sebelum_id is null or a.id < p_sebelum_id
     order by a.id desc
     limit least(greatest(coalesce(p_batas, 50), 1), 500);
end
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil
-- ---------------------------------------------------------------------------
revoke execute on all functions in schema api_v1 from public, anon, authenticated, service_role;
revoke execute on all functions in schema inti from public;

grant execute on function
  api_v1.saya(),
  api_v1.daftar_parameter(),
  api_v1.ubah_parameter(text, text, text, text),
  api_v1.daftar_pengguna(),
  api_v1.buat_pengguna(text, text, text[], smallint),
  api_v1.ubah_peran_pengguna(uuid, text[], smallint, text),
  api_v1.terbitkan_kode_aktivasi(uuid, text, text, text),
  api_v1.ubah_status_pengguna(uuid, boolean, text),
  api_v1.cabut_perangkat(uuid, text),
  api_v1.keluar_perangkat(int),
  api_v1.lapor_sinkron(text, timestamptz),
  api_v1.baca_audit(int, bigint),
  api_v1.verifikasi_audit()
to authenticated;

grant execute on function api_v1.status_perangkat(uuid) to anon, authenticated;

grant execute on function
  api_v1.tukar_kode_aktivasi(text, text, text, text, text, text),
  api_v1.tautkan_auth(uuid, uuid, text)
to service_role;

-- ===== migrations\20261215000500_data_acuan_r1.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261215000600_domain_r1.sql =====
-- NusaRempah Digital — Rilis 1, bagian 2: data lapangan & sinkron offline.
--
-- Cakupan (dokumen Bagian 13, Rilis 1): F1 petani & lahan, F2 pembelian,
-- F3 stok gudang, F4 opname, struk QR, tabel harga sederhana, P5/P10 koreksi,
-- P7 data petani (impor, dedup, gabung), P13 saldo awal, P14 monitor sinkron.
--
-- Prinsip:
--  * Berat selalu gram (bigint), uang rupiah bulat (bigint) — sama dengan nr_core.
--  * Data lapangan dibuat offline dengan ID dari HP (UUID) dan dikirim lewat
--    api_v1.kirim_antrean. Kiriman ulang aman: setiap item dicatat di
--    inti.kiriman berdasarkan id_klien.
--  * Transaksi & mutasi stok append-only; kesalahan diperbaiki lewat koreksi.
--  * Akun nonaktif: data yang DICATAT SEBELUM dinonaktifkan tetap diterima
--    (dokumen Bagian 7), sesudahnya ditolak.

-- ---------------------------------------------------------------------------
-- Master
-- ---------------------------------------------------------------------------
create table inti.komoditas (
  kode text primary key,
  nama text not null
);
insert into inti.komoditas values ('cengkeh', 'Cengkeh'), ('pala', 'Pala');

create function inti.cek_kelas(k text) returns boolean language sql immutable set search_path = '' as $$
  select k in ('A', 'B', 'C')
$$;

create function inti.cek_alasan_mutu(a text[]) returns boolean language sql immutable set search_path = '' as $$
  select coalesce(bool_and(x in ('kadar_air', 'benda_asing', 'ukuran', 'lainnya')), true) from unnest(a) x
$$;

alter table inti.pengguna add column nonaktif_pada timestamptz;
alter table inti.perangkat add column tertunda_dilaporkan int;

-- ---------------------------------------------------------------------------
-- Petani & lahan (F1, P7)
-- ---------------------------------------------------------------------------
create sequence inti.nomor_petani;

create table inti.petani (
  id uuid primary key,
  kode text not null unique,                 -- nomor anggota yang mudah dibaca
  nama text not null check (length(btrim(nama)) between 2 and 80),
  desa text not null check (length(btrim(desa)) between 2 and 80),
  wilayah_id smallint not null references inti.wilayah (id),
  no_hp text check (no_hp ~ '^\+62[0-9]{8,13}$'),
  -- Rekening hanya terbaca oleh keuangan (izin petani.baca_rekening).
  rekening_bank text,
  rekening_no text,
  rekening_nama text,
  pengumpul_pj uuid references inti.pengguna (id),
  persetujuan_pada timestamptz not null,     -- persetujuan data petani (N9)
  persetujuan_cara text not null default 'aplikasi' check (persetujuan_cara in ('aplikasi', 'kertas')),
  ditarik_pada timestamptz,
  status text not null default 'aktif' check (status in ('aktif', 'arsip')),
  digabung_ke uuid references inti.petani (id),
  kemungkinan_ganda boolean not null default false,
  dibuat_oleh uuid references inti.pengguna (id),
  dibuat_pada timestamptz not null default now(),
  waktu_perangkat timestamptz,
  diubah_pada timestamptz not null default now()
);
create index on inti.petani (wilayah_id, lower(nama));

create table inti.lahan (
  id uuid primary key,
  petani_id uuid not null references inti.petani (id),
  komoditas text not null references inti.komoditas (kode),
  luas_ha numeric(7, 2) not null check (luas_ha > 0 and luas_ha < 1000),
  dibuat_pada timestamptz not null default now()
);

create table inti.pengajuan_petani (
  id uuid primary key,
  petani_id uuid not null references inti.petani (id),
  jenis text not null check (jenis in ('nama', 'rekening')),
  nilai_baru jsonb not null,
  keterangan text,
  pengaju uuid not null references inti.pengguna (id),
  status text not null default 'menunggu' check (status in ('menunggu', 'disetujui', 'ditolak')),
  penyetuju uuid references inti.pengguna (id),
  alasan_keputusan text,
  diajukan_pada timestamptz not null default now(),
  diputuskan_pada timestamptz
);

-- ---------------------------------------------------------------------------
-- Harga acuan (R1: satu tabel per komoditas, berlaku semua wilayah)
-- ---------------------------------------------------------------------------
create table inti.harga_acuan (
  id bigint generated always as identity primary key,
  komoditas text not null references inti.komoditas (kode),
  versi int not null,
  wilayah_id smallint references inti.wilayah (id),   -- null = semua wilayah (R1)
  harga_a bigint not null check (harga_a > 0),
  harga_b bigint not null check (harga_b > 0),
  harga_c bigint not null check (harga_c > 0),
  berlaku_dari date not null,
  berlaku_sampai date not null,
  dibuat_oleh uuid references inti.pengguna (id),
  dibuat_pada timestamptz not null default now(),
  check (harga_a >= harga_b and harga_b >= harga_c),
  check (berlaku_sampai >= berlaku_dari),
  unique (komoditas, versi)
);

create function inti.harga_kelas(h inti.harga_acuan, k text) returns bigint
language sql immutable set search_path = '' as $$
  select case k when 'A' then h.harga_a when 'B' then h.harga_b when 'C' then h.harga_c end
$$;

-- ---------------------------------------------------------------------------
-- Transaksi pembelian (F2) — append-only
-- ---------------------------------------------------------------------------
create table inti.transaksi (
  id uuid primary key,
  kode_struk text not null unique check (kode_struk ~ '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{10}$'),
  pengumpul_id uuid not null references inti.pengguna (id),
  perangkat_id uuid references inti.perangkat (id),
  wilayah_id smallint not null references inti.wilayah (id),
  petani_id uuid not null references inti.petani (id),
  komoditas text not null references inti.komoditas (kode),
  kelas text not null check (inti.cek_kelas(kelas)),
  alasan_mutu text[] not null default '{}' check (inti.cek_alasan_mutu(alasan_mutu)),
  berat_gram bigint not null check (berat_gram > 0),
  harga_id bigint not null references inti.harga_acuan (id),
  harga_per_kg bigint not null check (harga_per_kg > 0),
  total bigint not null check (total > 0),
  sumber text not null default 'aplikasi' check (sumber in ('aplikasi', 'kertas')),
  no_nota text,
  tanda text[] not null default '{}',        -- berat_besar, harga_kedaluwarsa, jam_mencurigakan
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now()
);
create index on inti.transaksi (pengumpul_id, waktu_perangkat desc);
create index on inti.transaksi (wilayah_id, waktu_perangkat desc);

create trigger transaksi_append_only before update or delete on inti.transaksi
  for each row execute function inti.tolak_ubah();

create table inti.cetak_struk (
  id uuid primary key,
  transaksi_id uuid not null references inti.transaksi (id),
  salinan boolean not null,
  oleh uuid references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- Koreksi (P5, P10)
-- ---------------------------------------------------------------------------
create table inti.koreksi (
  id uuid primary key,
  transaksi_id uuid not null references inti.transaksi (id),
  jenis text not null check (jenis in ('berat', 'kelas', 'petani', 'lainnya')),
  nilai_baru jsonb not null,
  keterangan text not null check (length(btrim(keterangan)) >= 5),
  foto_bukti bytea check (foto_bukti is null or octet_length(foto_bukti) <= 400000),
  pengaju uuid not null references inti.pengguna (id),
  status text not null default 'menunggu' check (status in ('menunggu', 'disetujui', 'ditolak', 'ditarik')),
  penyetuju uuid references inti.pengguna (id),
  alasan_keputusan text,
  waktu_perangkat timestamptz not null,
  diajukan_pada timestamptz not null default now(),
  diputuskan_pada timestamptz,
  check (jenis <> 'berat' or foto_bukti is not null),
  check (penyetuju is null or penyetuju <> pengaju)
);
-- Satu koreksi menunggu per transaksi supaya keputusan tidak saling menimpa.
create unique index koreksi_satu_menunggu on inti.koreksi (transaksi_id) where status = 'menunggu';

-- Nilai berlaku transaksi = transaksi asal + koreksi disetujui (urut waktu).
create view inti.transaksi_berlaku as
select t.id, t.kode_struk, t.pengumpul_id, t.wilayah_id, t.komoditas, t.harga_id, t.harga_per_kg, t.sumber,
       t.tanda, t.waktu_perangkat, t.waktu_server,
       coalesce(pt.digabung_ke, pt.id) as petani_id,
       coalesce((select (k.nilai_baru ->> 'berat_gram')::bigint from inti.koreksi k
                  where k.transaksi_id = t.id and k.status = 'disetujui' and k.jenis = 'berat'
                  order by k.diputuskan_pada desc limit 1), t.berat_gram) as berat_gram,
       coalesce((select k.nilai_baru ->> 'kelas' from inti.koreksi k
                  where k.transaksi_id = t.id and k.status = 'disetujui' and k.jenis = 'kelas'
                  order by k.diputuskan_pada desc limit 1), t.kelas) as kelas,
       exists (select 1 from inti.koreksi k where k.transaksi_id = t.id and k.status = 'disetujui') as dikoreksi
  from inti.transaksi t
  left join lateral (
    select p.id, p.digabung_ke from inti.petani p
     where p.id = coalesce((select (k.nilai_baru ->> 'petani_id')::uuid from inti.koreksi k
                             where k.transaksi_id = t.id and k.status = 'disetujui' and k.jenis = 'petani'
                             order by k.diputuskan_pada desc limit 1), t.petani_id)
  ) pt on true;

-- Total berlaku dihitung ulang dengan harga per kg yang sama (harga kelas
-- baru bila kelas dikoreksi, dari versi harga yang sama).
create function inti.total_berlaku(p_berat bigint, p_harga_id bigint, p_kelas text) returns bigint
language sql stable set search_path = '' as $$
  select ((p_berat * inti.harga_kelas(h, p_kelas)) + 500) / 1000 from inti.harga_acuan h where h.id = p_harga_id
$$;

-- ---------------------------------------------------------------------------
-- Gudang: penerimaan, mutasi stok, opname (F3, F4, P13)
-- ---------------------------------------------------------------------------
create table inti.penerimaan (
  id uuid primary key,
  wilayah_id smallint not null references inti.wilayah (id),
  pengumpul_id uuid not null references inti.pengguna (id),
  komoditas text not null references inti.komoditas (kode),
  kelas text not null check (inti.cek_kelas(kelas)),
  berat_tercatat_gram bigint not null,
  berat_timbang_gram bigint not null check (berat_timbang_gram > 0),
  selisih_persen numeric(6, 2) not null,
  perlu_periksa boolean not null,
  dicatat_oleh uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now()
);

create table inti.penerimaan_transaksi (
  transaksi_id uuid primary key references inti.transaksi (id),   -- satu transaksi diterima sekali
  penerimaan_id uuid not null references inti.penerimaan (id)
);

create table inti.mutasi_stok (
  id uuid primary key,
  wilayah_id smallint not null references inti.wilayah (id),
  jenis text not null check (jenis in ('saldo_awal', 'masuk', 'keluar', 'penyesuaian')),
  komoditas text not null references inti.komoditas (kode),
  kelas text not null check (inti.cek_kelas(kelas)),
  berat_gram bigint not null check (berat_gram <> 0),   -- keluar & penyesuaian turun bernilai negatif
  rujukan text,
  alasan text,
  dicatat_oleh uuid references inti.pengguna (id),
  waktu_perangkat timestamptz,
  waktu_server timestamptz not null default now(),
  check ((jenis = 'keluar') = (berat_gram < 0) or jenis = 'penyesuaian')
);
create index on inti.mutasi_stok (wilayah_id, komoditas, kelas);

create trigger mutasi_append_only before update or delete on inti.mutasi_stok
  for each row execute function inti.tolak_ubah();

create table inti.opname (
  id uuid primary key,
  wilayah_id smallint not null references inti.wilayah (id),
  periode date not null,                          -- tanggal 1 bulan opname
  mode text not null check (mode in ('bulanan', 'saldo_awal')),
  baris jsonb not null,                           -- [{komoditas, kelas, sistem_gram, fisik_gram, alasan}]
  dicatat_oleh uuid not null references inti.pengguna (id),   -- ttd logistik/gudang
  waktu_perangkat timestamptz not null,
  dibuat_pada timestamptz not null default now(),
  status text not null default 'menunggu_ttd' check (status in ('menunggu_ttd', 'terkunci')),
  ttd_keuangan_oleh uuid references inti.pengguna (id),
  ttd_keuangan_pada timestamptz,
  unique (wilayah_id, periode, mode)
);

-- ---------------------------------------------------------------------------
-- Log sinkron (N2) & idempotensi
-- ---------------------------------------------------------------------------
create table inti.kiriman (
  id_klien uuid primary key,
  pengguna_id uuid not null references inti.pengguna (id),
  perangkat_id uuid references inti.perangkat (id),
  jenis text not null,
  hasil text not null check (hasil in ('diterima', 'ditolak')),
  galat text,
  waktu_perangkat timestamptz,
  waktu_server timestamptz not null default now()
);
create index on inti.kiriman (perangkat_id, waktu_server desc);

alter table inti.komoditas enable row level security;
alter table inti.petani enable row level security;
alter table inti.lahan enable row level security;
alter table inti.pengajuan_petani enable row level security;
alter table inti.harga_acuan enable row level security;
alter table inti.transaksi enable row level security;
alter table inti.cetak_struk enable row level security;
alter table inti.koreksi enable row level security;
alter table inti.penerimaan enable row level security;
alter table inti.penerimaan_transaksi enable row level security;
alter table inti.mutasi_stok enable row level security;
alter table inti.opname enable row level security;
alter table inti.kiriman enable row level security;

-- ---------------------------------------------------------------------------
-- Pembantu
-- ---------------------------------------------------------------------------
create function inti.galat(p_kode text) returns void language plpgsql set search_path = '' as $$
begin
  raise exception '%', p_kode using errcode = '22023';
end
$$;

create function inti.punya_izin(p_pengguna uuid, p_izin text, p_kanal text default 'aplikasi') returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from inti.peran_pengguna pp join inti.izin_peran ip on ip.peran = pp.peran
                  where pp.pengguna_id = p_pengguna and ip.izin = p_izin and inti.kanal_peran(pp.peran) = p_kanal)
$$;

-- Harga yang berlaku untuk komoditas pada tanggal tertentu (zona wilayah).
create function inti.harga_pada(p_komoditas text, p_wilayah smallint, p_tanggal date) returns inti.harga_acuan
language sql stable set search_path = '' as $$
  select h.* from inti.harga_acuan h
   where h.komoditas = p_komoditas and (h.wilayah_id is null or h.wilayah_id = p_wilayah)
     and h.berlaku_dari <= p_tanggal
   order by (h.wilayah_id is null), h.berlaku_dari desc, h.versi desc
   limit 1
$$;

create function inti.tanggal_lokal(p_waktu timestamptz, p_wilayah smallint) returns date
language sql stable set search_path = '' as $$
  select (p_waktu at time zone coalesce((select zona_waktu from inti.wilayah where id = p_wilayah), 'Asia/Jakarta'))::date
$$;

create function inti.teks(j jsonb, k text, p_min int, p_maks int) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v text := btrim(coalesce(j ->> k, ''));
begin
  if length(v) < p_min or length(v) > p_maks then
    raise exception 'input_tidak_valid:%', k using errcode = '22023';
  end if;
  return nullif(v, '');
end
$$;

-- ---------------------------------------------------------------------------
-- Pemroses item antrean (dipanggil kirim_antrean; u = pengirim)
-- ---------------------------------------------------------------------------
create function inti.proses_petani_daftar(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid := (j ->> 'id')::uuid;
  v_nama text := inti.teks(j, 'nama', 2, 80);
  v_desa text := inti.teks(j, 'desa', 2, 80);
  v_hp text := case when coalesce(j ->> 'no_hp', '') = '' then null else inti.normalisasi_hp(j ->> 'no_hp') end;
  v_ganda boolean;
  v_kode text;
  l jsonb;
begin
  if (j ->> 'persetujuan_pada') is null then
    perform inti.galat('input_tidak_valid:persetujuan');
  end if;
  if u.wilayah_id is null then
    perform inti.galat('input_tidak_valid:wilayah');
  end if;
  v_ganda := exists (select 1 from inti.petani p
                      where p.wilayah_id = u.wilayah_id and p.status = 'aktif'
                        and ((lower(p.nama) = lower(v_nama) and lower(p.desa) = lower(v_desa))
                             or (v_hp is not null and p.no_hp = v_hp)));
  v_kode := 'P' || u.wilayah_id || '-' || lpad(nextval('inti.nomor_petani')::text, 5, '0');
  insert into inti.petani (id, kode, nama, desa, wilayah_id, no_hp, pengumpul_pj, persetujuan_pada,
                           kemungkinan_ganda, dibuat_oleh, waktu_perangkat)
  values (v_id, v_kode, v_nama, v_desa, u.wilayah_id, v_hp, u.id, (j ->> 'persetujuan_pada')::timestamptz,
          v_ganda, u.id, p_waktu);
  for l in select * from jsonb_array_elements(coalesce(j -> 'lahan', '[]'::jsonb)) loop
    insert into inti.lahan (id, petani_id, komoditas, luas_ha)
    values ((l ->> 'id')::uuid, v_id, l ->> 'komoditas', (l ->> 'luas_ha')::numeric);
  end loop;
  perform inti.catat_audit(u.id, 'daftar_petani', 'petani', v_id::text, null,
                           jsonb_build_object('kode', v_kode, 'desa', v_desa, 'kemungkinan_ganda', v_ganda), null);
  return jsonb_build_object('kode', v_kode, 'kemungkinan_ganda', v_ganda);
end
$$;

create function inti.proses_petani_ubah_kontak(u inti.pengguna, j jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  p inti.petani;
  v_hp text := case when coalesce(j ->> 'no_hp', '') = '' then null else inti.normalisasi_hp(j ->> 'no_hp') end;
  v_desa text := inti.teks(j, 'desa', 2, 80);
begin
  select * into p from inti.petani where id = (j ->> 'petani_id')::uuid and pengumpul_pj = u.id and status = 'aktif' for update;
  if not found then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  update inti.petani set no_hp = v_hp, desa = v_desa, diubah_pada = now() where id = p.id;
  perform inti.catat_audit(u.id, 'ubah_kontak_petani', 'petani', p.id::text,
                           jsonb_build_object('no_hp', p.no_hp, 'desa', p.desa),
                           jsonb_build_object('no_hp', v_hp, 'desa', v_desa), null);
  return '{}'::jsonb;
end
$$;

create function inti.proses_petani_ajukan(u inti.pengguna, j jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_petani uuid := (j ->> 'petani_id')::uuid;
  v_jenis text := j ->> 'jenis';
  v_nilai jsonb := j -> 'nilai_baru';
begin
  if not exists (select 1 from inti.petani where id = v_petani and pengumpul_pj = u.id and status = 'aktif') then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  if v_jenis = 'nama' then
    perform inti.teks(v_nilai, 'nama', 2, 80);
  elsif v_jenis = 'rekening' then
    perform inti.teks(v_nilai, 'bank', 2, 40);
    perform inti.teks(v_nilai, 'nomor', 5, 30);
    perform inti.teks(v_nilai, 'atas_nama', 2, 80);
  else
    perform inti.galat('input_tidak_valid:jenis');
  end if;
  insert into inti.pengajuan_petani (id, petani_id, jenis, nilai_baru, keterangan, pengaju)
  values ((j ->> 'id')::uuid, v_petani, v_jenis, v_nilai, left(j ->> 'keterangan', 200), u.id);
  -- Nilai rekening tidak ditulis ke audit (N9); cukup jenisnya.
  perform inti.catat_audit(u.id, 'ajukan_ubah_petani', 'petani', v_petani::text, null,
                           jsonb_build_object('jenis', v_jenis), null);
  return '{}'::jsonb;
end
$$;

create function inti.proses_transaksi(u inti.pengguna, j jsonb, p_waktu timestamptz, p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid := (j ->> 'id')::uuid;
  v_petani inti.petani;
  v_komoditas text := j ->> 'komoditas';
  v_kelas text := j ->> 'kelas';
  v_alasan text[] := coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(j -> 'alasan_mutu', '[]')) x), '{}');
  v_berat bigint := (j ->> 'berat_gram')::bigint;
  v_harga inti.harga_acuan;
  v_per_kg bigint;
  v_total bigint;
  v_tanda text[] := '{}';
  v_batas int := (select nilai::int from inti.parameter where kunci = 'batas_berat_kg');
  v_hari int := (select nilai::int from inti.parameter where kunci = 'hari_harga_kedaluwarsa');
begin
  select * into v_petani from inti.petani where id = (j ->> 'petani_id')::uuid;
  if v_petani.id is null or v_petani.status <> 'aktif' or v_petani.wilayah_id is distinct from u.wilayah_id then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  if v_berat is null or v_berat <= 0 then
    perform inti.galat('input_tidak_valid:berat');
  end if;
  if not inti.cek_kelas(v_kelas) then
    perform inti.galat('input_tidak_valid:kelas');
  end if;
  if (v_kelas = 'A') <> (cardinality(v_alasan) = 0) or not inti.cek_alasan_mutu(v_alasan) then
    perform inti.galat('input_tidak_valid:alasan_mutu');
  end if;
  if v_berat > v_batas * 1000 then
    if coalesce((j ->> 'berat_besar_dikonfirmasi')::boolean, false) is not true then
      perform inti.galat('perlu_konfirmasi_berat');
    end if;
    v_tanda := array_append(v_tanda, 'berat_besar');
  end if;
  -- Harga yang dipakai HP harus versi yang memang ada; pengumpul tidak bisa mengetik harga.
  select * into v_harga from inti.harga_acuan where id = (j ->> 'harga_id')::bigint and komoditas = v_komoditas;
  if v_harga.id is null then
    perform inti.galat('input_tidak_valid:harga');
  end if;
  v_per_kg := inti.harga_kelas(v_harga, v_kelas);
  v_total := (v_berat * v_per_kg + 500) / 1000;
  if (j ->> 'harga_per_kg')::bigint is distinct from v_per_kg or (j ->> 'total')::bigint is distinct from v_total then
    perform inti.galat('input_tidak_valid:total');
  end if;
  if inti.tanggal_lokal(p_waktu, u.wilayah_id) > v_harga.berlaku_sampai + v_hari then
    v_tanda := array_append(v_tanda, 'harga_kedaluwarsa');
  end if;
  if (inti.harga_pada(v_komoditas, u.wilayah_id, inti.tanggal_lokal(p_waktu, u.wilayah_id))).id is distinct from v_harga.id then
    v_tanda := array_append(v_tanda, 'harga_bukan_versi_berlaku');
  end if;
  if p_waktu > now() + interval '10 minutes' then
    v_tanda := array_append(v_tanda, 'jam_mencurigakan');
  end if;
  insert into inti.transaksi (id, kode_struk, pengumpul_id, perangkat_id, wilayah_id, petani_id, komoditas, kelas,
                              alasan_mutu, berat_gram, harga_id, harga_per_kg, total, no_nota, tanda, waktu_perangkat)
  values (v_id, j ->> 'kode_struk', u.id, p_perangkat, u.wilayah_id, v_petani.id, v_komoditas, v_kelas, v_alasan,
          v_berat, v_harga.id, v_per_kg, v_total, nullif(left(j ->> 'no_nota', 40), ''), v_tanda, p_waktu);
  return jsonb_build_object('tanda', v_tanda);
end
$$;

create function inti.proses_cetak_struk(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
begin
  if not exists (select 1 from inti.transaksi where id = (j ->> 'transaksi_id')::uuid and pengumpul_id = u.id) then
    perform inti.galat('input_tidak_valid:transaksi');
  end if;
  insert into inti.cetak_struk (id, transaksi_id, salinan, oleh, waktu_perangkat)
  values ((j ->> 'id')::uuid, (j ->> 'transaksi_id')::uuid, coalesce((j ->> 'salinan')::boolean, true), u.id, p_waktu);
  return '{}'::jsonb;
end
$$;

create function inti.proses_koreksi_ajukan(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  t inti.transaksi;
  v_jenis text := j ->> 'jenis';
  v_nilai jsonb := coalesce(j -> 'nilai_baru', '{}'::jsonb);
  v_foto bytea;
begin
  select * into t from inti.transaksi where id = (j ->> 'transaksi_id')::uuid and pengumpul_id = u.id;
  if t.id is null then
    perform inti.galat('input_tidak_valid:transaksi');
  end if;
  if v_jenis = 'berat' and coalesce((v_nilai ->> 'berat_gram')::bigint, 0) <= 0 then
    perform inti.galat('input_tidak_valid:berat');
  elsif v_jenis = 'kelas' and not inti.cek_kelas(v_nilai ->> 'kelas') then
    perform inti.galat('input_tidak_valid:kelas');
  elsif v_jenis = 'petani' and not exists (select 1 from inti.petani where id = (v_nilai ->> 'petani_id')::uuid
                                                                       and status = 'aktif' and wilayah_id = t.wilayah_id) then
    perform inti.galat('input_tidak_valid:petani');
  elsif v_jenis not in ('berat', 'kelas', 'petani', 'lainnya') then
    perform inti.galat('input_tidak_valid:jenis');
  end if;
  begin
    v_foto := decode(nullif(j ->> 'foto_base64', ''), 'base64');
  exception when others then
    perform inti.galat('input_tidak_valid:foto');
  end;
  if v_jenis = 'berat' and v_foto is null then
    perform inti.galat('input_tidak_valid:foto');
  end if;
  if exists (select 1 from inti.koreksi where transaksi_id = t.id and status = 'menunggu') then
    perform inti.galat('koreksi_masih_menunggu');
  end if;
  insert into inti.koreksi (id, transaksi_id, jenis, nilai_baru, keterangan, foto_bukti, pengaju, waktu_perangkat)
  values ((j ->> 'id')::uuid, t.id, v_jenis, v_nilai, inti.teks(j, 'keterangan', 5, 300), v_foto, u.id, p_waktu);
  perform inti.catat_audit(u.id, 'ajukan_koreksi', 'transaksi', t.id::text, null,
                           jsonb_build_object('jenis', v_jenis, 'nilai_baru', v_nilai), j ->> 'keterangan');
  return '{}'::jsonb;
end
$$;

create function inti.proses_koreksi_tarik(u inti.pengguna, j jsonb) returns jsonb
language plpgsql set search_path = '' as $$
begin
  update inti.koreksi set status = 'ditarik', diputuskan_pada = now()
   where id = (j ->> 'koreksi_id')::uuid and pengaju = u.id and status = 'menunggu';
  if not found then
    perform inti.galat('koreksi_tidak_menunggu');
  end if;
  perform inti.catat_audit(u.id, 'tarik_koreksi', 'koreksi', j ->> 'koreksi_id', null, null, null);
  return '{}'::jsonb;
end
$$;

-- Penerimaan gudang: timbang ulang kiriman satu pengumpul (satu komoditas & kelas).
create function inti.proses_penerimaan(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid := (j ->> 'id')::uuid;
  v_ids uuid[] := (select array_agg(x::uuid) from jsonb_array_elements_text(j -> 'transaksi_ids') x);
  v_komoditas text := j ->> 'komoditas';
  v_kelas text := j ->> 'kelas';
  v_pengumpul uuid := (j ->> 'pengumpul_id')::uuid;
  v_timbang bigint := (j ->> 'berat_timbang_gram')::bigint;
  v_tercatat bigint;
  v_n int;
  v_selisih numeric;
  v_ambang int := (select nilai::int from inti.parameter where kunci = 'ambang_selisih_timbang_persen');
begin
  if coalesce(cardinality(v_ids), 0) = 0 or v_timbang is null or v_timbang <= 0 then
    perform inti.galat('input_tidak_valid:penerimaan');
  end if;
  select count(*), sum(tb.berat_gram) into v_n, v_tercatat
    from inti.transaksi_berlaku tb
   where tb.id = any (v_ids) and tb.pengumpul_id = v_pengumpul and tb.wilayah_id = u.wilayah_id
     and tb.komoditas = v_komoditas and tb.kelas = v_kelas;
  if v_n <> cardinality(v_ids) then
    perform inti.galat('input_tidak_valid:transaksi');
  end if;
  if exists (select 1 from inti.penerimaan_transaksi where transaksi_id = any (v_ids)) then
    perform inti.galat('transaksi_sudah_diterima');
  end if;
  v_selisih := round(abs(v_tercatat - v_timbang) * 100.0 / v_tercatat, 2);
  insert into inti.penerimaan (id, wilayah_id, pengumpul_id, komoditas, kelas, berat_tercatat_gram, berat_timbang_gram,
                               selisih_persen, perlu_periksa, dicatat_oleh, waktu_perangkat)
  values (v_id, u.wilayah_id, v_pengumpul, v_komoditas, v_kelas, v_tercatat, v_timbang, v_selisih,
          v_selisih > v_ambang, u.id, p_waktu);
  insert into inti.penerimaan_transaksi (transaksi_id, penerimaan_id) select x, v_id from unnest(v_ids) x;
  insert into inti.mutasi_stok (id, wilayah_id, jenis, komoditas, kelas, berat_gram, rujukan, dicatat_oleh, waktu_perangkat)
  values (v_id, u.wilayah_id, 'masuk', v_komoditas, v_kelas, v_timbang, 'penerimaan:' || v_id, u.id, p_waktu);
  perform inti.catat_audit(u.id, 'penerimaan_gudang', 'penerimaan', v_id::text, null,
                           jsonb_build_object('tercatat_gram', v_tercatat, 'timbang_gram', v_timbang,
                                              'selisih_persen', v_selisih, 'transaksi', cardinality(v_ids)), null);
  return jsonb_build_object('selisih_persen', v_selisih, 'perlu_periksa', v_selisih > v_ambang);
end
$$;

create function inti.stok_gram(p_wilayah smallint, p_komoditas text, p_kelas text) returns bigint
language sql stable set search_path = '' as $$
  select coalesce(sum(berat_gram), 0) from inti.mutasi_stok
   where wilayah_id = p_wilayah and komoditas = p_komoditas and kelas = p_kelas
$$;

create function inti.proses_mutasi_keluar(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_berat bigint := (j ->> 'berat_gram')::bigint;
begin
  if v_berat is null or v_berat <= 0 then
    perform inti.galat('input_tidak_valid:berat');
  end if;
  if not inti.cek_kelas(j ->> 'kelas') then
    perform inti.galat('input_tidak_valid:kelas');
  end if;
  if inti.stok_gram(u.wilayah_id, j ->> 'komoditas', j ->> 'kelas') < v_berat then
    perform inti.galat('stok_tidak_cukup');
  end if;
  insert into inti.mutasi_stok (id, wilayah_id, jenis, komoditas, kelas, berat_gram, rujukan, alasan, dicatat_oleh, waktu_perangkat)
  values ((j ->> 'id')::uuid, u.wilayah_id, 'keluar', j ->> 'komoditas', j ->> 'kelas', -v_berat,
          inti.teks(j, 'tujuan', 3, 120), left(j ->> 'alasan', 200), u.id, p_waktu);
  return '{}'::jsonb;
end
$$;

-- Opname dicatat gudang (ttd logistik), dikunci setelah ttd keuangan di web.
-- Mode saldo_awal hanya sekali per gudang, sebelum ada mutasi apa pun.
create function inti.proses_opname(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_mode text := j ->> 'mode';
  b jsonb;
  v_baris jsonb := '[]'::jsonb;
begin
  if v_mode not in ('bulanan', 'saldo_awal') then
    perform inti.galat('input_tidak_valid:mode');
  end if;
  if v_mode = 'saldo_awal' and (exists (select 1 from inti.mutasi_stok where wilayah_id = u.wilayah_id)
                                or exists (select 1 from inti.opname where wilayah_id = u.wilayah_id and mode = 'saldo_awal')) then
    perform inti.galat('saldo_awal_sudah_ada');
  end if;
  for b in select * from jsonb_array_elements(coalesce(j -> 'baris', '[]'::jsonb)) loop
    if not inti.cek_kelas(b ->> 'kelas') or not exists (select 1 from inti.komoditas where kode = b ->> 'komoditas')
       or coalesce((b ->> 'fisik_gram')::bigint, -1) < 0 then
      perform inti.galat('input_tidak_valid:baris');
    end if;
    -- Stok sistem selalu dihitung server (bukan dipercaya dari HP).
    v_baris := v_baris || jsonb_build_object(
      'komoditas', b ->> 'komoditas', 'kelas', b ->> 'kelas',
      'sistem_gram', inti.stok_gram(u.wilayah_id, b ->> 'komoditas', b ->> 'kelas'),
      'fisik_gram', (b ->> 'fisik_gram')::bigint, 'alasan', left(b ->> 'alasan', 200));
  end loop;
  if jsonb_array_length(v_baris) = 0 then
    perform inti.galat('input_tidak_valid:baris');
  end if;
  insert into inti.opname (id, wilayah_id, periode, mode, baris, dicatat_oleh, waktu_perangkat)
  values ((j ->> 'id')::uuid, u.wilayah_id, date_trunc('month', inti.tanggal_lokal(p_waktu, u.wilayah_id))::date,
          v_mode, v_baris, u.id, p_waktu);
  perform inti.catat_audit(u.id, 'catat_opname', 'opname', j ->> 'id', null, jsonb_build_object('mode', v_mode), null);
  return jsonb_build_object('baris', v_baris);
exception when unique_violation then
  perform inti.galat('opname_periode_sudah_ada');
end
$$;

-- ---------------------------------------------------------------------------
-- API aplikasi: kirim antrean & tarik data
-- ---------------------------------------------------------------------------
-- Pemanggil sinkron: boleh akun NONAKTIF asalkan perangkatnya masih aktif;
-- item yang dicatat setelah dinonaktifkan ditolak per item.
create function inti.pengirim_antrean() returns inti.pengguna
language plpgsql stable set search_path = '' as $$
declare
  u inti.pengguna;
begin
  if auth.uid() is null then
    raise exception 'tidak_terautentikasi' using errcode = '42501';
  end if;
  select p.* into u from inti.pengguna p
   where p.id = (select a.pengguna_id from inti.akun_auth a where a.auth_uid = auth.uid() and a.kanal = 'aplikasi');
  if u.id is null then
    -- Akun web tidak bisa sinkron data lapangan.
    raise exception 'izin_ditolak:perangkat.aktivasi_sendiri' using errcode = '42501';
  end if;
  if not inti.punya_izin(u.id, 'perangkat.aktivasi_sendiri') then
    raise exception 'izin_ditolak:perangkat.aktivasi_sendiri' using errcode = '42501';
  end if;
  if not exists (select 1 from inti.perangkat d
                  where d.id = inti.perangkat_dari_header() and d.pengguna_id = u.id and d.status = 'aktif') then
    raise exception 'perangkat_tidak_aktif' using errcode = '42501';
  end if;
  return u;
end
$$;

create function api_v1.kirim_antrean(p_item jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
  v_perangkat uuid := inti.perangkat_dari_header();
  it jsonb;
  v_id uuid;
  v_jenis text;
  v_waktu timestamptz;
  v_izin text;
  v_hasil jsonb;
  v_ada inti.kiriman;
  v_keluar jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(p_item) <> 'array' or jsonb_array_length(p_item) > 200 then
    raise exception 'input_tidak_valid:item' using errcode = '22023';
  end if;
  for it in select * from jsonb_array_elements(p_item) loop
    begin
      v_id := (it ->> 'id_klien')::uuid;
      v_jenis := it ->> 'jenis';
      v_waktu := (it ->> 'waktu_perangkat')::timestamptz;
    exception when others then
      v_keluar := v_keluar || jsonb_build_object('id_klien', it ->> 'id_klien', 'hasil', 'ditolak', 'galat', 'input_tidak_valid:item');
      continue;
    end;
    -- Kiriman ulang (sinyal putus setelah server menyimpan): kembalikan hasil lama.
    select * into v_ada from inti.kiriman where id_klien = v_id;
    if found then
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', v_ada.hasil, 'galat', v_ada.galat, 'ulang', true);
      continue;
    end if;
    v_izin := case v_jenis
      when 'petani_daftar' then 'petani.daftar'
      when 'petani_ubah_kontak' then 'petani.ubah_kontak'
      when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
      when 'transaksi' then 'transaksi.catat'
      when 'cetak_struk' then 'transaksi.catat'
      when 'koreksi_ajukan' then 'koreksi.ajukan'
      when 'koreksi_tarik' then 'koreksi.ajukan'
      when 'penerimaan' then 'stok.kelola'
      when 'mutasi_keluar' then 'stok.kelola'
      when 'opname' then 'opname.kelola'
    end;
    begin
      if v_izin is null then
        raise exception 'input_tidak_valid:jenis' using errcode = '22023';
      end if;
      if not inti.punya_izin(u.id, v_izin) then
        raise exception 'izin_ditolak:%', v_izin using errcode = '42501';
      end if;
      if not u.aktif and (u.nonaktif_pada is null or v_waktu > u.nonaktif_pada) then
        raise exception 'akun_nonaktif' using errcode = '42501';
      end if;
      perform set_config('nr.izin', v_izin, true);
      v_hasil := case v_jenis
        when 'petani_daftar' then inti.proses_petani_daftar(u, it -> 'isi', v_waktu)
        when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, it -> 'isi')
        when 'petani_ajukan' then inti.proses_petani_ajukan(u, it -> 'isi')
        when 'transaksi' then inti.proses_transaksi(u, it -> 'isi', v_waktu, v_perangkat)
        when 'cetak_struk' then inti.proses_cetak_struk(u, it -> 'isi', v_waktu)
        when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, it -> 'isi', v_waktu)
        when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, it -> 'isi')
        when 'penerimaan' then inti.proses_penerimaan(u, it -> 'isi', v_waktu)
        when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, it -> 'isi', v_waktu)
        when 'opname' then inti.proses_opname(u, it -> 'isi', v_waktu)
      end;
      insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, waktu_perangkat)
      values (v_id, u.id, v_perangkat, v_jenis, 'diterima', v_waktu);
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'diterima', 'data', v_hasil);
    exception when others then
      -- Item ini dibatalkan (subtransaksi), item lain tetap diproses.
      -- Galat sementara (mis. koneksi) tidak dicatat supaya bisa dicoba lagi.
      if sqlstate in ('22023', '42501', '23505', '23503', '23514', '22P02', '22003', 'P0001') then
        insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, galat, waktu_perangkat)
        values (v_id, u.id, v_perangkat, coalesce(v_jenis, '?'), 'ditolak',
                case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                     when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end, v_waktu);
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'ditolak',
                      'galat', case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                                    when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end);
      else
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'coba_lagi');
      end if;
    end;
  end loop;
  perform set_config('nr.izin', '', true);
  update inti.perangkat set terakhir_sinkron = now() where id = v_perangkat;
  return v_keluar;
end
$$;

-- Data untuk HP. Petani & transaksi dibatasi sesuai peran: pengumpul melihat
-- petani binaan & transaksinya; gudang melihat nama petani dan transaksi
-- wilayahnya yang belum diterima. Rekening tidak pernah dikirim ke HP.
create function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
  v_pengumpul boolean := inti.punya_izin(u.id, 'transaksi.catat');
  v_gudang boolean := inti.punya_izin(u.id, 'stok.kelola');
  v_hari_ini date := inti.tanggal_lokal(now(), u.wilayah_id);
begin
  return jsonb_build_object(
    'waktu_server', now(),
    'harga', (select coalesce(jsonb_agg(to_jsonb(h) order by h.komoditas, h.berlaku_dari desc), '[]'::jsonb)
                from inti.harga_acuan h
               where (h.wilayah_id is null or h.wilayah_id = u.wilayah_id) and h.berlaku_sampai >= v_hari_ini - 30),
    'petani', case when v_pengumpul then
        (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kode', p.kode, 'nama', p.nama, 'desa', p.desa,
                  'no_hp', p.no_hp, 'status', p.status, 'digabung_ke', p.digabung_ke,
                  'lahan', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'komoditas', l.komoditas,
                                                                         'luas_ha', l.luas_ha)), '[]'::jsonb)
                              from inti.lahan l where l.petani_id = p.id))), '[]'::jsonb)
           from inti.petani p where p.pengumpul_pj = u.id)
      when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kode', p.kode, 'nama', p.nama, 'desa', p.desa,
                                                      'status', p.status)), '[]'::jsonb)
           from inti.petani p where p.wilayah_id = u.wilayah_id)
      else '[]'::jsonb end,
    'transaksi', case when v_pengumpul then
        (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk, 'petani_id', tb.petani_id,
                  'petani', (select nama from inti.petani where id = tb.petani_id),
                  'komoditas', tb.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                  'harga_per_kg', (select inti.harga_kelas(h, tb.kelas) from inti.harga_acuan h where h.id = tb.harga_id),
                  'harga_versi', (select h.versi from inti.harga_acuan h where h.id = tb.harga_id),
                  'alasan_mutu', (select t.alasan_mutu from inti.transaksi t where t.id = tb.id),
                  'total', inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas), 'dikoreksi', tb.dikoreksi,
                  'diterima_gudang', exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id),
                  'waktu_perangkat', tb.waktu_perangkat) order by tb.waktu_perangkat desc), '[]'::jsonb)
           from inti.transaksi_berlaku tb
          where tb.pengumpul_id = u.id and tb.waktu_perangkat > now() - interval '90 days')
      when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk,
                  'pengumpul_id', tb.pengumpul_id, 'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                  'petani', (select nama from inti.petani where id = tb.petani_id),
                  'komoditas', tb.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                  'waktu_perangkat', tb.waktu_perangkat) order by tb.waktu_perangkat), '[]'::jsonb)
           from inti.transaksi_berlaku tb
          where tb.wilayah_id = u.wilayah_id
            and not exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id))
      else '[]'::jsonb end,
    'koreksi', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'transaksi_id', k.transaksi_id, 'jenis', k.jenis,
                  'nilai_baru', k.nilai_baru, 'status', k.status, 'alasan_keputusan', k.alasan_keputusan,
                  'diajukan_pada', k.diajukan_pada)), '[]'::jsonb)
                  from inti.koreksi k where k.pengaju = u.id and k.diajukan_pada > now() - interval '90 days'),
    'pengajuan_petani', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'petani_id', a.petani_id,
                  'jenis', a.jenis, 'status', a.status, 'alasan_keputusan', a.alasan_keputusan)), '[]'::jsonb)
                  from inti.pengajuan_petani a where a.pengaju = u.id and a.diajukan_pada > now() - interval '90 days'),
    'stok', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('komoditas', s.komoditas, 'kelas', s.kelas, 'berat_gram', s.g)), '[]'::jsonb)
           from (select komoditas, kelas, sum(berat_gram) g from inti.mutasi_stok
                  where wilayah_id = u.wilayah_id group by 1, 2) s)
      else '[]'::jsonb end,
    'penerimaan', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'pengumpul', (select nama from inti.pengguna where id = r.pengumpul_id),
                  'komoditas', r.komoditas, 'kelas', r.kelas, 'berat_tercatat_gram', r.berat_tercatat_gram,
                  'berat_timbang_gram', r.berat_timbang_gram, 'selisih_persen', r.selisih_persen,
                  'perlu_periksa', r.perlu_periksa, 'waktu', r.waktu_perangkat) order by r.waktu_perangkat desc), '[]'::jsonb)
           from (select * from inti.penerimaan where wilayah_id = u.wilayah_id order by waktu_perangkat desc limit 100) r)
      else '[]'::jsonb end,
    'opname', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'periode', o.periode, 'mode', o.mode, 'status', o.status,
                  'baris', o.baris) order by o.periode desc), '[]'::jsonb)
           from inti.opname o where o.wilayah_id = u.wilayah_id)
      else '[]'::jsonb end,
    'saldo_awal_ada', exists (select 1 from inti.opname o where o.wilayah_id = u.wilayah_id and o.mode = 'saldo_awal')
                      or exists (select 1 from inti.mutasi_stok m where m.wilayah_id = u.wilayah_id));
end
$$;

-- lapor_sinkron kini juga menerima jumlah data tertunda di HP (monitor P14).
drop function api_v1.lapor_sinkron(text, timestamptz);
create function api_v1.lapor_sinkron(p_versi_app text, p_jam_perangkat timestamptz, p_tertunda int default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('perangkat.aktivasi_sendiri');
  v_perangkat uuid := inti.perangkat_dari_header();
  v_min text := (select nilai from inti.parameter where kunci = 'versi_app_minimum');
  v_ambang int := (select nilai::int from inti.parameter where kunci = 'ambang_selisih_jam_menit');
  v_selisih numeric := abs(extract(epoch from (now() - p_jam_perangkat))) / 60;
  v_curiga boolean := v_selisih > v_ambang;
  v_perlu_update boolean;
begin
  begin
    v_perlu_update := string_to_array(split_part(coalesce(p_versi_app, '0.0.0'), '+', 1), '.')::int[]
                      < string_to_array(v_min, '.')::int[];
  exception when others then
    v_perlu_update := true;
  end;
  update inti.perangkat
     set terakhir_sinkron = now(), versi_app = left(p_versi_app, 20), jam_perangkat_terakhir = p_jam_perangkat,
         tertunda_dilaporkan = greatest(p_tertunda, 0)
   where id = v_perangkat;
  if v_curiga then
    perform inti.catat_audit(u.id, 'jam_perangkat_mencurigakan', 'perangkat', v_perangkat::text, null,
                             jsonb_build_object('jam_perangkat', p_jam_perangkat, 'selisih_menit', round(v_selisih)), null);
  end if;
  return jsonb_build_object('waktu_server', now(), 'versi_minimum', v_min, 'perlu_update', v_perlu_update,
                            'jam_mencurigakan', v_curiga,
                            'parameter', (select jsonb_object_agg(p.kunci, p.nilai) from inti.parameter p));
end
$$;

-- Akun nonaktif mencatat waktunya (batas penerimaan data tertunda).
create or replace function api_v1.ubah_status_pengguna(p_pengguna_id uuid, p_aktif boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  t inti.pengguna;
begin
  select * into t from inti.pengguna where id = p_pengguna_id for update;
  if not found then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  if t.id = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  if t.aktif = p_aktif then
    return;
  end if;
  update inti.pengguna set aktif = p_aktif, alasan_nonaktif = case when p_aktif then null else v_alasan end,
                           nonaktif_pada = case when p_aktif then null else now() end
   where id = t.id;
  if not p_aktif then
    update inti.kode_aktivasi set dibatalkan_pada = now()
     where pengguna_id = t.id and dipakai_pada is null and dibatalkan_pada is null;
  end if;
  perform inti.catat_audit(u.id, case when p_aktif then 'aktifkan_pengguna' else 'nonaktifkan_pengguna' end,
                           'pengguna', t.id::text, jsonb_build_object('aktif', t.aktif),
                           jsonb_build_object('aktif', p_aktif), v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- API web: petani (P7)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_petani(p_cari text default null, p_hanya_ganda boolean default false)
returns table (id uuid, kode text, nama text, desa text, wilayah_id smallint, no_hp text, pengumpul text,
               status text, kemungkinan_ganda boolean, digabung_ke uuid, jumlah_transaksi bigint,
               luas_ha numeric, dibuat_pada timestamptz, persetujuan_cara text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('petani.baca_semua');
  return query
    select p.id, p.kode, p.nama, p.desa, p.wilayah_id, p.no_hp, g.nama, p.status, p.kemungkinan_ganda, p.digabung_ke,
           (select count(*) from inti.transaksi t where t.petani_id = p.id),
           (select sum(l.luas_ha) from inti.lahan l where l.petani_id = p.id), p.dibuat_pada, p.persetujuan_cara
      from inti.petani p left join inti.pengguna g on g.id = p.pengumpul_pj
     where (p_cari is null or p.nama ilike '%' || p_cari || '%' or p.kode ilike '%' || p_cari || '%'
            or p.desa ilike '%' || p_cari || '%')
       and (not coalesce(p_hanya_ganda, false) or (p.kemungkinan_ganda and p.status = 'aktif'))
     order by p.wilayah_id, p.nama
     limit 2000;
end
$$;

-- Impor data petani lama (masa transisi). Baris: {nama, desa, no_hp?, komoditas?, luas_ha?}.
-- Persetujuan dicatat "kertas" (formulir persetujuan dikumpulkan saat impor).
create function api_v1.impor_petani(p_baris jsonb, p_wilayah_id smallint, p_pengumpul_pj uuid, p_alasan text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  b jsonb;
  v_no int := 0;
  v_masuk int := 0;
  v_ganda int := 0;
  v_galat jsonb := '[]'::jsonb;
  v_id uuid;
  v_hp text;
  v_ada boolean;
begin
  if jsonb_typeof(p_baris) <> 'array' or jsonb_array_length(p_baris) > 5000 then
    raise exception 'input_tidak_valid:baris' using errcode = '22023';
  end if;
  if p_pengumpul_pj is not null and not exists (
    select 1 from inti.peran_pengguna pp join inti.pengguna g on g.id = pp.pengguna_id
     where pp.pengguna_id = p_pengumpul_pj and pp.peran = 'pengumpul' and g.wilayah_id = p_wilayah_id) then
    raise exception 'input_tidak_valid:pengumpul_pj' using errcode = '22023';
  end if;
  for b in select * from jsonb_array_elements(p_baris) loop
    v_no := v_no + 1;
    begin
      v_hp := case when coalesce(b ->> 'no_hp', '') = '' then null else inti.normalisasi_hp(b ->> 'no_hp') end;
      v_ada := exists (select 1 from inti.petani p
                        where p.wilayah_id = p_wilayah_id and p.status = 'aktif'
                          and ((lower(p.nama) = lower(btrim(b ->> 'nama')) and lower(p.desa) = lower(btrim(b ->> 'desa')))
                               or (v_hp is not null and p.no_hp = v_hp)));
      v_id := gen_random_uuid();
      insert into inti.petani (id, kode, nama, desa, wilayah_id, no_hp, pengumpul_pj, persetujuan_pada, persetujuan_cara,
                               kemungkinan_ganda, dibuat_oleh)
      values (v_id, 'P' || p_wilayah_id || '-' || lpad(nextval('inti.nomor_petani')::text, 5, '0'),
              inti.teks(b, 'nama', 2, 80), inti.teks(b, 'desa', 2, 80), p_wilayah_id, v_hp, p_pengumpul_pj,
              now(), 'kertas', v_ada, u.id);
      if coalesce(b ->> 'komoditas', '') <> '' then
        insert into inti.lahan (id, petani_id, komoditas, luas_ha)
        values (gen_random_uuid(), v_id, b ->> 'komoditas', coalesce(nullif(b ->> 'luas_ha', '')::numeric, 0.01));
      end if;
      v_masuk := v_masuk + 1;
      if v_ada then v_ganda := v_ganda + 1; end if;
    exception when others then
      v_galat := v_galat || jsonb_build_object('baris', v_no, 'galat', sqlerrm);
    end;
  end loop;
  perform inti.catat_audit(u.id, 'impor_petani', 'petani', null, null,
                           jsonb_build_object('masuk', v_masuk, 'kemungkinan_ganda', v_ganda,
                                              'gagal', jsonb_array_length(v_galat), 'wilayah_id', p_wilayah_id), v_alasan);
  return jsonb_build_object('masuk', v_masuk, 'kemungkinan_ganda', v_ganda, 'gagal', v_galat);
end
$$;

-- Gabung data ganda: duplikat diarsip dan menunjuk ke data utama; transaksi
-- lama tetap merujuk duplikat tetapi dihitung atas nama petani utama.
create function api_v1.gabung_petani(p_utama uuid, p_duplikat uuid, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if p_utama = p_duplikat or not exists (select 1 from inti.petani where id = p_utama and status = 'aktif')
     or not exists (select 1 from inti.petani where id = p_duplikat and status = 'aktif') then
    raise exception 'input_tidak_valid:petani' using errcode = '22023';
  end if;
  update inti.petani set status = 'arsip', digabung_ke = p_utama, diubah_pada = now() where id = p_duplikat;
  update inti.petani set kemungkinan_ganda = false, diubah_pada = now() where id = p_utama;
  perform inti.catat_audit(u.id, 'gabung_petani', 'petani', p_duplikat::text, null,
                           jsonb_build_object('digabung_ke', p_utama), v_alasan);
end
$$;

create function api_v1.tandai_bukan_ganda(p_petani uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  update inti.petani set kemungkinan_ganda = false, diubah_pada = now() where id = p_petani;
  perform inti.catat_audit(u.id, 'tandai_bukan_ganda', 'petani', p_petani::text, null, null, v_alasan);
end
$$;

create function api_v1.daftar_pengajuan_petani(p_status text default 'menunggu')
returns table (id uuid, petani_id uuid, petani text, kode text, jenis text, nilai_baru jsonb, keterangan text,
               pengaju text, status text, diajukan_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('petani.setujui_ubah_sensitif');
  return query
    select a.id, a.petani_id, p.nama, p.kode, a.jenis, a.nilai_baru, a.keterangan, g.nama, a.status, a.diajukan_pada
      from inti.pengajuan_petani a join inti.petani p on p.id = a.petani_id join inti.pengguna g on g.id = a.pengaju
     where p_status is null or a.status = p_status
     order by a.diajukan_pada;
end
$$;

create function api_v1.putuskan_pengajuan_petani(p_id uuid, p_setuju boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.setujui_ubah_sensitif');
  v_alasan text := inti.wajib_alasan(p_alasan);
  a inti.pengajuan_petani;
begin
  select * into a from inti.pengajuan_petani where id = p_id and status = 'menunggu' for update;
  if not found then
    raise exception 'input_tidak_valid:pengajuan' using errcode = '22023';
  end if;
  if a.pengaju = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  update inti.pengajuan_petani set status = case when p_setuju then 'disetujui' else 'ditolak' end,
         penyetuju = u.id, alasan_keputusan = v_alasan, diputuskan_pada = now() where id = a.id;
  if p_setuju and a.jenis = 'nama' then
    update inti.petani set nama = btrim(a.nilai_baru ->> 'nama'), diubah_pada = now() where id = a.petani_id;
  elsif p_setuju and a.jenis = 'rekening' then
    update inti.petani set rekening_bank = a.nilai_baru ->> 'bank', rekening_no = a.nilai_baru ->> 'nomor',
           rekening_nama = a.nilai_baru ->> 'atas_nama', diubah_pada = now() where id = a.petani_id;
  end if;
  perform inti.catat_audit(u.id, case when p_setuju then 'setujui_ubah_petani' else 'tolak_ubah_petani' end,
                           'petani', a.petani_id::text, null, jsonb_build_object('jenis', a.jenis), v_alasan);
end
$$;

-- Rekening hanya untuk keuangan; setiap pembacaan diaudit (N9).
create function api_v1.baca_rekening_petani(p_petani uuid)
returns table (bank text, nomor text, atas_nama text)
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.baca_rekening');
begin
  perform inti.catat_audit(u.id, 'baca_rekening', 'petani', p_petani::text, null, null, null);
  return query select p.rekening_bank, p.rekening_no, p.rekening_nama from inti.petani p where p.id = p_petani;
end
$$;

-- ---------------------------------------------------------------------------
-- API web: harga acuan
-- ---------------------------------------------------------------------------
create function api_v1.daftar_harga()
returns table (id bigint, komoditas text, versi int, wilayah_id smallint, harga_a bigint, harga_b bigint, harga_c bigint,
               berlaku_dari date, berlaku_sampai date, dibuat_oleh text, dibuat_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('harga.baca');
  return query
    select h.id, h.komoditas, h.versi, h.wilayah_id, h.harga_a, h.harga_b, h.harga_c, h.berlaku_dari, h.berlaku_sampai,
           g.nama, h.dibuat_pada
      from inti.harga_acuan h left join inti.pengguna g on g.id = h.dibuat_oleh
     order by h.komoditas, h.berlaku_dari desc, h.versi desc;
end
$$;

-- Versi baru tidak boleh mulai sebelum versi terakhir berakhir (tidak tumpang
-- tindih). Perubahan > 15% butuh konfirmasi kedua (p_konfirmasi).
create function api_v1.terbitkan_harga(p_komoditas text, p_a bigint, p_b bigint, p_c bigint, p_dari date, p_sampai date,
                                       p_alasan text, p_konfirmasi boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_lama inti.harga_acuan;
  v_versi int;
  v_id bigint;
begin
  if not exists (select 1 from inti.komoditas where kode = p_komoditas) then
    raise exception 'input_tidak_valid:komoditas' using errcode = '22023';
  end if;
  if coalesce(p_a, 0) <= 0 or coalesce(p_b, 0) <= 0 or coalesce(p_c, 0) <= 0 then
    raise exception 'input_tidak_valid:harga' using errcode = '22023';
  end if;
  if not (p_a >= p_b and p_b >= p_c) then
    raise exception 'input_tidak_valid:urutan_harga' using errcode = '22023';
  end if;
  if p_dari is null or p_sampai is null or p_sampai < p_dari then
    raise exception 'input_tidak_valid:periode' using errcode = '22023';
  end if;
  select * into v_lama from inti.harga_acuan where komoditas = p_komoditas and wilayah_id is null
   order by versi desc limit 1 for update;
  if v_lama.id is not null and p_dari <= v_lama.berlaku_sampai then
    raise exception 'input_tidak_valid:periode_tumpang_tindih' using errcode = '22023';
  end if;
  if v_lama.id is not null and not coalesce(p_konfirmasi, false)
     and (abs(p_a - v_lama.harga_a) * 100 > v_lama.harga_a * 15 or abs(p_b - v_lama.harga_b) * 100 > v_lama.harga_b * 15
          or abs(p_c - v_lama.harga_c) * 100 > v_lama.harga_c * 15) then
    raise exception 'perlu_konfirmasi_harga' using errcode = 'P0001';
  end if;
  v_versi := coalesce((select max(versi) from inti.harga_acuan where komoditas = p_komoditas), 0) + 1;
  insert into inti.harga_acuan (komoditas, versi, harga_a, harga_b, harga_c, berlaku_dari, berlaku_sampai, dibuat_oleh)
  values (p_komoditas, v_versi, p_a, p_b, p_c, p_dari, p_sampai, u.id) returning id into v_id;
  perform inti.catat_audit(u.id, 'terbitkan_harga', 'harga_acuan', v_id::text,
                           case when v_lama.id is null then null else jsonb_build_object('a', v_lama.harga_a, 'b', v_lama.harga_b, 'c', v_lama.harga_c) end,
                           jsonb_build_object('komoditas', p_komoditas, 'versi', v_versi, 'a', p_a, 'b', p_b, 'c', p_c,
                                              'dari', p_dari, 'sampai', p_sampai), v_alasan);
  return jsonb_build_object('id', v_id, 'versi', v_versi);
end
$$;

-- ---------------------------------------------------------------------------
-- API web: transaksi, koreksi, stok, opname, monitor
-- ---------------------------------------------------------------------------
create function api_v1.daftar_transaksi(p_dari date default null, p_sampai date default null, p_wilayah smallint default null)
returns table (id uuid, kode_struk text, waktu timestamptz, waktu_server timestamptz, wilayah_id smallint, pengumpul text,
               petani text, petani_kode text, komoditas text, kelas text, berat_gram bigint, harga_per_kg bigint,
               total bigint, dikoreksi boolean, diterima_gudang boolean, tanda text[], sumber text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('transaksi.baca_semua');
  return query
    select tb.id, tb.kode_struk, tb.waktu_perangkat, tb.waktu_server, tb.wilayah_id, g.nama, p.nama, p.kode,
           tb.komoditas, tb.kelas, tb.berat_gram, inti.harga_kelas(h, tb.kelas),
           inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas), tb.dikoreksi,
           exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id), tb.tanda, tb.sumber
      from inti.transaksi_berlaku tb
      join inti.pengguna g on g.id = tb.pengumpul_id
      join inti.petani p on p.id = tb.petani_id
      join inti.harga_acuan h on h.id = tb.harga_id
     where (p_dari is null or tb.waktu_perangkat >= p_dari)
       and (p_sampai is null or tb.waktu_perangkat < p_sampai + 1)
       and (p_wilayah is null or tb.wilayah_id = p_wilayah)
     order by tb.waktu_perangkat desc
     limit 5000;
end
$$;

create function api_v1.daftar_koreksi(p_status text default 'menunggu')
returns table (id uuid, transaksi_id uuid, kode_struk text, pengaju text, pengaju_id uuid, petani text, jenis text,
               nilai_lama jsonb, nilai_baru jsonb, keterangan text, ada_foto boolean, status text,
               alasan_keputusan text, diajukan_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui');
  return query
    select k.id, k.transaksi_id, t.kode_struk, g.nama, k.pengaju, p.nama, k.jenis,
           jsonb_build_object('berat_gram', tb.berat_gram, 'kelas', tb.kelas, 'petani_id', tb.petani_id),
           k.nilai_baru, k.keterangan, k.foto_bukti is not null, k.status, k.alasan_keputusan, k.diajukan_pada
      from inti.koreksi k
      join inti.transaksi t on t.id = k.transaksi_id
      join inti.transaksi_berlaku tb on tb.id = k.transaksi_id
      join inti.pengguna g on g.id = k.pengaju
      join inti.petani p on p.id = tb.petani_id
     where p_status is null or k.status = p_status
     order by k.diajukan_pada;
end
$$;

create function api_v1.foto_bukti_koreksi(p_id uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui');
  return (select encode(foto_bukti, 'base64') from inti.koreksi where id = p_id);
end
$$;

-- Disetujui admin yang BUKAN pengaju (P10). Pembayaran belum ada di Rilis 1,
-- sehingga aturan "sudah dibayar butuh keuangan" diterapkan di Rilis 2.
create function api_v1.putuskan_koreksi(p_id uuid, p_setuju boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('koreksi.setujui');
  v_alasan text := inti.wajib_alasan(p_alasan);
  k inti.koreksi;
begin
  select * into k from inti.koreksi where id = p_id and status = 'menunggu' for update;
  if not found then
    raise exception 'input_tidak_valid:koreksi' using errcode = '22023';
  end if;
  if k.pengaju = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  update inti.koreksi set status = case when p_setuju then 'disetujui' else 'ditolak' end, penyetuju = u.id,
         alasan_keputusan = v_alasan, diputuskan_pada = clock_timestamp() where id = k.id;
  perform inti.catat_audit(u.id, case when p_setuju then 'setujui_koreksi' else 'tolak_koreksi' end, 'transaksi',
                           k.transaksi_id::text, null, jsonb_build_object('jenis', k.jenis, 'nilai_baru', k.nilai_baru), v_alasan);
end
$$;

create function api_v1.lihat_stok(p_wilayah smallint default null)
returns table (wilayah_id smallint, gudang text, komoditas text, kelas text, berat_gram bigint)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('stok.baca');
  return query
    select m.wilayah_id, w.gudang, m.komoditas, m.kelas, sum(m.berat_gram)::bigint
      from inti.mutasi_stok m join inti.wilayah w on w.id = m.wilayah_id
     where p_wilayah is null or m.wilayah_id = p_wilayah
     group by 1, 2, 3, 4 order by 1, 3, 4;
end
$$;

create function api_v1.daftar_opname(p_status text default null)
returns table (id uuid, wilayah_id smallint, gudang text, periode date, mode text, baris jsonb, dicatat_oleh text,
               status text, ttd_keuangan text, ttd_keuangan_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('stok.baca');
  return query
    select o.id, o.wilayah_id, w.gudang, o.periode, o.mode, o.baris, g.nama, o.status, k.nama, o.ttd_keuangan_pada
      from inti.opname o join inti.wilayah w on w.id = o.wilayah_id join inti.pengguna g on g.id = o.dicatat_oleh
      left join inti.pengguna k on k.id = o.ttd_keuangan_oleh
     where p_status is null or o.status = p_status
     order by o.dibuat_pada desc;
end
$$;

-- Ttd keuangan mengunci opname dan membukukan selisih (bulanan) atau saldo
-- awal. Stok sistem dihitung ulang saat ttd supaya mutasi yang terjadi di
-- antara pencatatan & ttd tidak hilang.
create function api_v1.ttd_opname(p_id uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('opname.ttd_keuangan');
  o inti.opname;
  b jsonb;
  v_sistem bigint;
  v_selisih bigint;
begin
  select * into o from inti.opname where id = p_id and status = 'menunggu_ttd' for update;
  if not found then
    raise exception 'input_tidak_valid:opname' using errcode = '22023';
  end if;
  if o.dicatat_oleh = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  for b in select * from jsonb_array_elements(o.baris) loop
    if o.mode = 'saldo_awal' then
      if (b ->> 'fisik_gram')::bigint > 0 then
        insert into inti.mutasi_stok (id, wilayah_id, jenis, komoditas, kelas, berat_gram, rujukan, alasan, dicatat_oleh)
        values (gen_random_uuid(), o.wilayah_id, 'saldo_awal', b ->> 'komoditas', b ->> 'kelas', (b ->> 'fisik_gram')::bigint,
                'opname:' || o.id, 'Saldo awal go-live', u.id);
      end if;
    else
      v_sistem := inti.stok_gram(o.wilayah_id, b ->> 'komoditas', b ->> 'kelas');
      v_selisih := (b ->> 'fisik_gram')::bigint - v_sistem;
      if v_selisih <> 0 then
        insert into inti.mutasi_stok (id, wilayah_id, jenis, komoditas, kelas, berat_gram, rujukan, alasan, dicatat_oleh)
        values (gen_random_uuid(), o.wilayah_id, 'penyesuaian', b ->> 'komoditas', b ->> 'kelas', v_selisih,
                'opname:' || o.id, coalesce(nullif(b ->> 'alasan', ''), 'Selisih opname'), u.id);
      end if;
    end if;
  end loop;
  update inti.opname set status = 'terkunci', ttd_keuangan_oleh = u.id, ttd_keuangan_pada = now() where id = o.id;
  perform inti.catat_audit(u.id, 'ttd_opname', 'opname', o.id::text, null, jsonb_build_object('mode', o.mode), null);
end
$$;

-- Monitor sinkron per perangkat (P14).
create function api_v1.monitor_sinkron()
returns table (perangkat_id uuid, pengguna text, peran inti.peran[], wilayah_id smallint, model text, versi_app text,
               terakhir_sinkron timestamptz, tertunda int, kiriman_24j bigint, ditolak_7h bigint,
               jam_perangkat_terakhir timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('perangkat.kelola');
  return query
    select d.id, u.nama, inti.peran_milik(u.id), u.wilayah_id, d.model, d.versi_app, d.terakhir_sinkron,
           d.tertunda_dilaporkan,
           (select count(*) from inti.kiriman k where k.perangkat_id = d.id and k.waktu_server > now() - interval '24 hours'),
           (select count(*) from inti.kiriman k where k.perangkat_id = d.id and k.hasil = 'ditolak'
                                                and k.waktu_server > now() - interval '7 days'),
           d.jam_perangkat_terakhir
      from inti.perangkat d join inti.pengguna u on u.id = d.pengguna_id
     where d.status = 'aktif'
     order by d.terakhir_sinkron nulls first;
end
$$;

create function api_v1.kiriman_ditolak(p_perangkat uuid)
returns table (id_klien uuid, jenis text, galat text, waktu_perangkat timestamptz, waktu_server timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('perangkat.kelola');
  return query select k.id_klien, k.jenis, k.galat, k.waktu_perangkat, k.waktu_server from inti.kiriman k
                where k.perangkat_id = p_perangkat and k.hasil = 'ditolak' order by k.waktu_server desc limit 200;
end
$$;

create function api_v1.daftar_wilayah() returns table (id smallint, provinsi text, kecamatan text, gudang text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin(null);
  return query select w.id, w.provinsi, w.kecamatan, w.gudang from inti.wilayah w order by w.id;
end
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil
-- ---------------------------------------------------------------------------
revoke execute on all functions in schema api_v1 from public, anon, authenticated, service_role;
revoke execute on all functions in schema inti from public;

grant execute on function
  api_v1.saya(),
  api_v1.daftar_parameter(),
  api_v1.ubah_parameter(text, text, text, text),
  api_v1.daftar_pengguna(),
  api_v1.buat_pengguna(text, text, text[], smallint),
  api_v1.ubah_peran_pengguna(uuid, text[], smallint, text),
  api_v1.terbitkan_kode_aktivasi(uuid, text, text, text),
  api_v1.ubah_status_pengguna(uuid, boolean, text),
  api_v1.cabut_perangkat(uuid, text),
  api_v1.keluar_perangkat(int),
  api_v1.lapor_sinkron(text, timestamptz, int),
  api_v1.baca_audit(int, bigint),
  api_v1.verifikasi_audit(),
  api_v1.kirim_antrean(jsonb),
  api_v1.tarik_data(),
  api_v1.daftar_petani(text, boolean),
  api_v1.impor_petani(jsonb, smallint, uuid, text),
  api_v1.gabung_petani(uuid, uuid, text),
  api_v1.tandai_bukan_ganda(uuid, text),
  api_v1.daftar_pengajuan_petani(text),
  api_v1.putuskan_pengajuan_petani(uuid, boolean, text),
  api_v1.baca_rekening_petani(uuid),
  api_v1.daftar_harga(),
  api_v1.terbitkan_harga(text, bigint, bigint, bigint, date, date, text, boolean),
  api_v1.daftar_transaksi(date, date, smallint),
  api_v1.daftar_koreksi(text),
  api_v1.foto_bukti_koreksi(uuid),
  api_v1.putuskan_koreksi(uuid, boolean, text),
  api_v1.lihat_stok(smallint),
  api_v1.daftar_opname(text),
  api_v1.ttd_opname(uuid),
  api_v1.monitor_sinkron(),
  api_v1.kiriman_ditolak(uuid),
  api_v1.daftar_wilayah()
to authenticated;

grant execute on function api_v1.status_perangkat(uuid) to anon, authenticated;

grant execute on function
  api_v1.tukar_kode_aktivasi(text, text, text, text, text, text),
  api_v1.tautkan_auth(uuid, uuid, text)
to service_role;

-- ===== migrations\20261216000700_data_acuan_audit.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261216000800_audit_bidang_mutasi.sql =====
-- Rilis 1 (lanjutan, 16 Des 2026):
--  1. Audit per bidang: admin melihat semua; peran lain hanya catatan bidangnya (keputusan pengguna 16 Des 2026).
--  2. Foto bukti koreksi: base64 tanpa baris baru (encode() PostgreSQL memotong tiap 76 karakter).
--  3. Riwayat mutasi stok (F3 "stok = saldo awal + mutasi"): ke HP gudang (tarik_data) dan web (daftar_mutasi).

-- 1. Audit per bidang ----------------------------------------------------------
create function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname')
             when 'pendamping' then p_objek = 'petani' and p_aksi <> 'baca_rekening'
             else false
           end)
$$;

create or replace function api_v1.baca_audit(p_batas int default 50, p_sebelum_id bigint default null)
returns table (id bigint, waktu timestamptz, pelaku uuid, nama_pelaku text, peran inti.peran, izin text, aksi text,
               objek text, objek_id text, sebelum jsonb, sesudah jsonb, alasan text, hash text)
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('audit.baca');
begin
  return query
    select a.id, a.waktu, a.pelaku, g.nama, a.peran, a.izin, a.aksi, a.objek, a.objek_id, a.sebelum, a.sesudah,
           a.alasan, encode(a.hash, 'hex')
      from inti.audit a left join inti.pengguna g on g.id = a.pelaku
     where (p_sebelum_id is null or a.id < p_sebelum_id)
       and inti.audit_terlihat(u.id, a.objek, a.aksi)
     order by a.id desc
     limit least(greatest(coalesce(p_batas, 50), 1), 500);
end
$$;

-- 2. Foto bukti ------------------------------------------------------------------
create or replace function api_v1.foto_bukti_koreksi(p_id uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui');
  return (select translate(encode(foto_bukti, 'base64'), E'\n\r', '') from inti.koreksi where id = p_id);
end
$$;

-- 3. Riwayat mutasi stok ------------------------------------------------------------
create function inti.riwayat_mutasi(p_wilayah smallint, p_batas int)
returns table (id uuid, wilayah_id smallint, gudang text, jenis text, komoditas text, kelas text, berat_gram bigint,
               keterangan text, dicatat_oleh text, waktu timestamptz)
language sql stable set search_path = '' as $$
  select m.id, m.wilayah_id, w.gudang, m.jenis, m.komoditas, m.kelas, m.berat_gram,
         case m.jenis
           when 'keluar' then 'Ke ' || coalesce(m.rujukan, '-') || coalesce(' · ' || nullif(m.alasan, ''), '')
           when 'masuk' then 'Dari ' || coalesce((select g.nama from inti.penerimaan r join inti.pengguna g on g.id = r.pengumpul_id
                                                   where 'penerimaan:' || r.id = m.rujukan), 'pengumpul')
           else coalesce(m.alasan, m.jenis)
         end,
         d.nama, coalesce(m.waktu_perangkat, m.waktu_server)
    from inti.mutasi_stok m
    join inti.wilayah w on w.id = m.wilayah_id
    left join inti.pengguna d on d.id = m.dicatat_oleh
   where p_wilayah is null or m.wilayah_id = p_wilayah
   order by coalesce(m.waktu_perangkat, m.waktu_server) desc, m.waktu_server desc
   limit least(greatest(coalesce(p_batas, 200), 1), 2000)
$$;

create function api_v1.daftar_mutasi(p_wilayah smallint default null, p_batas int default 500)
returns table (id uuid, wilayah_id smallint, gudang text, jenis text, komoditas text, kelas text, berat_gram bigint,
               keterangan text, dicatat_oleh text, waktu timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('stok.baca');
  return query select * from inti.riwayat_mutasi(p_wilayah, p_batas);
end
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
  v_pengumpul boolean := inti.punya_izin(u.id, 'transaksi.catat');
  v_gudang boolean := inti.punya_izin(u.id, 'stok.kelola');
  v_hari_ini date := inti.tanggal_lokal(now(), u.wilayah_id);
begin
  return jsonb_build_object(
    'waktu_server', now(),
    'harga', (select coalesce(jsonb_agg(to_jsonb(h) order by h.komoditas, h.berlaku_dari desc), '[]'::jsonb)
                from inti.harga_acuan h
               where (h.wilayah_id is null or h.wilayah_id = u.wilayah_id) and h.berlaku_sampai >= v_hari_ini - 30),
    'petani', case when v_pengumpul then
        (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kode', p.kode, 'nama', p.nama, 'desa', p.desa,
                  'no_hp', p.no_hp, 'status', p.status, 'digabung_ke', p.digabung_ke,
                  'lahan', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'komoditas', l.komoditas,
                                                                         'luas_ha', l.luas_ha)), '[]'::jsonb)
                              from inti.lahan l where l.petani_id = p.id))), '[]'::jsonb)
           from inti.petani p where p.pengumpul_pj = u.id)
      when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kode', p.kode, 'nama', p.nama, 'desa', p.desa,
                                                      'status', p.status)), '[]'::jsonb)
           from inti.petani p where p.wilayah_id = u.wilayah_id)
      else '[]'::jsonb end,
    'transaksi', case when v_pengumpul then
        (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk, 'petani_id', tb.petani_id,
                  'petani', (select nama from inti.petani where id = tb.petani_id),
                  'komoditas', tb.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                  'harga_per_kg', (select inti.harga_kelas(h, tb.kelas) from inti.harga_acuan h where h.id = tb.harga_id),
                  'harga_versi', (select h.versi from inti.harga_acuan h where h.id = tb.harga_id),
                  'alasan_mutu', (select t.alasan_mutu from inti.transaksi t where t.id = tb.id),
                  'total', inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas), 'dikoreksi', tb.dikoreksi,
                  'diterima_gudang', exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id),
                  'waktu_perangkat', tb.waktu_perangkat) order by tb.waktu_perangkat desc), '[]'::jsonb)
           from inti.transaksi_berlaku tb
          where tb.pengumpul_id = u.id and tb.waktu_perangkat > now() - interval '90 days')
      when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk,
                  'pengumpul_id', tb.pengumpul_id, 'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                  'petani', (select nama from inti.petani where id = tb.petani_id),
                  'komoditas', tb.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                  'waktu_perangkat', tb.waktu_perangkat) order by tb.waktu_perangkat), '[]'::jsonb)
           from inti.transaksi_berlaku tb
          where tb.wilayah_id = u.wilayah_id
            and not exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id))
      else '[]'::jsonb end,
    'koreksi', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'transaksi_id', k.transaksi_id, 'jenis', k.jenis,
                  'nilai_baru', k.nilai_baru, 'status', k.status, 'alasan_keputusan', k.alasan_keputusan,
                  'diajukan_pada', k.diajukan_pada)), '[]'::jsonb)
                  from inti.koreksi k where k.pengaju = u.id and k.diajukan_pada > now() - interval '90 days'),
    'pengajuan_petani', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'petani_id', a.petani_id,
                  'jenis', a.jenis, 'status', a.status, 'alasan_keputusan', a.alasan_keputusan)), '[]'::jsonb)
                  from inti.pengajuan_petani a where a.pengaju = u.id and a.diajukan_pada > now() - interval '90 days'),
    'stok', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('komoditas', s.komoditas, 'kelas', s.kelas, 'berat_gram', s.g)), '[]'::jsonb)
           from (select komoditas, kelas, sum(berat_gram) g from inti.mutasi_stok
                  where wilayah_id = u.wilayah_id group by 1, 2) s)
      else '[]'::jsonb end,
    'penerimaan', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'pengumpul', (select nama from inti.pengguna where id = r.pengumpul_id),
                  'komoditas', r.komoditas, 'kelas', r.kelas, 'berat_tercatat_gram', r.berat_tercatat_gram,
                  'berat_timbang_gram', r.berat_timbang_gram, 'selisih_persen', r.selisih_persen,
                  'perlu_periksa', r.perlu_periksa, 'waktu', r.waktu_perangkat) order by r.waktu_perangkat desc), '[]'::jsonb)
           from (select * from inti.penerimaan where wilayah_id = u.wilayah_id order by waktu_perangkat desc limit 100) r)
      else '[]'::jsonb end,
    'opname', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'periode', o.periode, 'mode', o.mode, 'status', o.status,
                  'baris', o.baris) order by o.periode desc), '[]'::jsonb)
           from inti.opname o where o.wilayah_id = u.wilayah_id)
      else '[]'::jsonb end,
    'mutasi', case when v_gudang then
        (select coalesce(jsonb_agg(to_jsonb(m) order by m.waktu desc), '[]'::jsonb)
           from (select * from inti.riwayat_mutasi(u.wilayah_id, 100)) m)
      else '[]'::jsonb end,
    'saldo_awal_ada', exists (select 1 from inti.opname o where o.wilayah_id = u.wilayah_id and o.mode = 'saldo_awal')
                      or exists (select 1 from inti.mutasi_stok m where m.wilayah_id = u.wilayah_id));
end
$$;

revoke execute on function inti.audit_terlihat(uuid, text, text), inti.riwayat_mutasi(smallint, int) from public;
revoke execute on function api_v1.daftar_mutasi(smallint, int) from public, anon, authenticated, service_role;
grant execute on function api_v1.daftar_mutasi(smallint, int) to authenticated;

-- ===== migrations\20261217000900_r2_harga_wilayah_panduan.sql =====
-- Rilis 2, bagian 1 (dokumen v3.2: P9, F13, F7)
--  * P9  Harga acuan berversi per komoditas & wilayah, dengan draf sebelum terbit.
--        harga_acuan tetap hanya berisi harga TERBIT (tidak pernah diubah); draf disimpan terpisah
--        sehingga aturan transaksi, harga_pada, dan tarik_data tidak berubah.
--  * F13 Papan harga gudang: harga yang berlaku hari ini per wilayah (dicetak dari web).
--  * F7  Panduan foto kelas mutu per komoditas & kelas; HP mengunduh hanya yang berubah lalu
--        membukanya tanpa sinyal.

-- P9: draf harga --------------------------------------------------------------------
create table inti.draf_harga (
  id bigint generated always as identity primary key,
  komoditas text not null references inti.komoditas (kode),
  wilayah_id smallint references inti.wilayah (id),      -- null = semua wilayah
  harga_a bigint not null check (harga_a > 0),
  harga_b bigint not null check (harga_b > 0),
  harga_c bigint not null check (harga_c > 0),
  berlaku_dari date not null,
  berlaku_sampai date not null,
  catatan text,
  status text not null default 'draf' check (status in ('draf', 'terbit', 'batal')),
  harga_id bigint references inti.harga_acuan (id),
  dibuat_oleh uuid not null references inti.pengguna (id),
  dibuat_pada timestamptz not null default now(),
  diputuskan_oleh uuid references inti.pengguna (id),
  diputuskan_pada timestamptz,
  check (harga_a >= harga_b and harga_b >= harga_c),
  check (berlaku_sampai >= berlaku_dari)
);
alter table inti.draf_harga enable row level security;

-- Inti penerbitan, dipakai terbitkan_harga (nasional), simpan_harga, dan terbitkan_draf_harga.
-- Versi bernomor per komoditas (unik); tumpang tindih & konfirmasi >15% dihitung per wilayah.
create function inti.terbitkan_harga_inti(u inti.pengguna, p_komoditas text, p_wilayah smallint, p_a bigint, p_b bigint,
                                          p_c bigint, p_dari date, p_sampai date, p_alasan text, p_konfirmasi boolean)
returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_lama inti.harga_acuan;
  v_banding inti.harga_acuan;
  v_versi int;
  v_id bigint;
begin
  if not exists (select 1 from inti.komoditas where kode = p_komoditas) then
    raise exception 'input_tidak_valid:komoditas' using errcode = '22023';
  end if;
  if p_wilayah is not null and not exists (select 1 from inti.wilayah where id = p_wilayah) then
    raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end if;
  if coalesce(p_a, 0) <= 0 or coalesce(p_b, 0) <= 0 or coalesce(p_c, 0) <= 0 then
    raise exception 'input_tidak_valid:harga' using errcode = '22023';
  end if;
  if not (p_a >= p_b and p_b >= p_c) then
    raise exception 'input_tidak_valid:urutan_harga' using errcode = '22023';
  end if;
  if p_dari is null or p_sampai is null or p_sampai < p_dari then
    raise exception 'input_tidak_valid:periode' using errcode = '22023';
  end if;
  -- Kunci baris komoditas supaya dua penerbitan bersamaan tidak mendapat versi yang sama.
  perform 1 from inti.komoditas where kode = p_komoditas for update;
  select * into v_lama from inti.harga_acuan
   where komoditas = p_komoditas and wilayah_id is not distinct from p_wilayah
   order by versi desc limit 1;
  if v_lama.id is not null and p_dari <= v_lama.berlaku_sampai then
    raise exception 'input_tidak_valid:periode_tumpang_tindih' using errcode = '22023';
  end if;
  -- Harga wilayah pertama dibandingkan dengan harga nasional yang berlaku saat itu.
  -- (coalesce tidak dipakai: variabel baris kosong tetap dianggap bukan NULL.)
  if v_lama.id is not null then
    v_banding := v_lama;
  else
    v_banding := inti.harga_pada(p_komoditas, p_wilayah, p_dari);
  end if;
  if v_banding.id is not null and not coalesce(p_konfirmasi, false)
     and (abs(p_a - v_banding.harga_a) * 100 > v_banding.harga_a * 15 or abs(p_b - v_banding.harga_b) * 100 > v_banding.harga_b * 15
          or abs(p_c - v_banding.harga_c) * 100 > v_banding.harga_c * 15) then
    raise exception 'perlu_konfirmasi_harga' using errcode = 'P0001';
  end if;
  v_versi := coalesce((select max(versi) from inti.harga_acuan where komoditas = p_komoditas), 0) + 1;
  insert into inti.harga_acuan (komoditas, versi, wilayah_id, harga_a, harga_b, harga_c, berlaku_dari, berlaku_sampai, dibuat_oleh)
  values (p_komoditas, v_versi, p_wilayah, p_a, p_b, p_c, p_dari, p_sampai, u.id) returning id into v_id;
  perform inti.catat_audit(u.id, 'terbitkan_harga', 'harga_acuan', v_id::text,
                           case when v_banding.id is null then null
                                else jsonb_build_object('versi', v_banding.versi, 'a', v_banding.harga_a, 'b', v_banding.harga_b,
                                                        'c', v_banding.harga_c) end,
                           jsonb_build_object('komoditas', p_komoditas, 'wilayah_id', p_wilayah, 'versi', v_versi, 'a', p_a,
                                              'b', p_b, 'c', p_c, 'dari', p_dari, 'sampai', p_sampai), p_alasan);
  return jsonb_build_object('id', v_id, 'versi', v_versi);
end
$$;

-- API lama (Rilis 1) tetap ada: harga nasional langsung terbit.
create or replace function api_v1.terbitkan_harga(p_komoditas text, p_a bigint, p_b bigint, p_c bigint, p_dari date,
                                                  p_sampai date, p_alasan text, p_konfirmasi boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  return inti.terbitkan_harga_inti(u, p_komoditas, null, p_a, p_b, p_c, p_dari, p_sampai, v_alasan, p_konfirmasi);
end
$$;

-- Simpan harga untuk satu wilayah (atau semua): sebagai draf, atau langsung terbit.
create function api_v1.simpan_harga(p_komoditas text, p_wilayah smallint, p_a bigint, p_b bigint, p_c bigint, p_dari date,
                                    p_sampai date, p_alasan text, p_draf boolean default false,
                                    p_konfirmasi boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_id bigint;
begin
  if not coalesce(p_draf, false) then
    return inti.terbitkan_harga_inti(u, p_komoditas, p_wilayah, p_a, p_b, p_c, p_dari, p_sampai, v_alasan, p_konfirmasi);
  end if;
  if not exists (select 1 from inti.komoditas where kode = p_komoditas)
     or (p_wilayah is not null and not exists (select 1 from inti.wilayah where id = p_wilayah)) then
    raise exception 'input_tidak_valid:komoditas' using errcode = '22023';
  end if;
  if coalesce(p_a, 0) <= 0 or coalesce(p_b, 0) <= 0 or coalesce(p_c, 0) <= 0 then
    raise exception 'input_tidak_valid:harga' using errcode = '22023';
  end if;
  if not (p_a >= p_b and p_b >= p_c) then
    raise exception 'input_tidak_valid:urutan_harga' using errcode = '22023';
  end if;
  if p_dari is null or p_sampai is null or p_sampai < p_dari then
    raise exception 'input_tidak_valid:periode' using errcode = '22023';
  end if;
  insert into inti.draf_harga (komoditas, wilayah_id, harga_a, harga_b, harga_c, berlaku_dari, berlaku_sampai, catatan, dibuat_oleh)
  values (p_komoditas, p_wilayah, p_a, p_b, p_c, p_dari, p_sampai, v_alasan, u.id) returning id into v_id;
  perform inti.catat_audit(u.id, 'simpan_draf_harga', 'harga_acuan', 'draf:' || v_id, null,
                           jsonb_build_object('komoditas', p_komoditas, 'wilayah_id', p_wilayah, 'a', p_a, 'b', p_b, 'c', p_c,
                                              'dari', p_dari, 'sampai', p_sampai), v_alasan);
  return jsonb_build_object('id_draf', v_id);
end
$$;

create function api_v1.daftar_draf_harga()
returns table (id bigint, komoditas text, wilayah_id smallint, harga_a bigint, harga_b bigint, harga_c bigint,
               berlaku_dari date, berlaku_sampai date, catatan text, dibuat_oleh text, dibuat_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('harga.kelola');
  return query
    select d.id, d.komoditas, d.wilayah_id, d.harga_a, d.harga_b, d.harga_c, d.berlaku_dari, d.berlaku_sampai, d.catatan,
           g.nama, d.dibuat_pada
      from inti.draf_harga d join inti.pengguna g on g.id = d.dibuat_oleh
     where d.status = 'draf'
     order by d.berlaku_dari, d.komoditas;
end
$$;

create function api_v1.terbitkan_draf_harga(p_id bigint, p_alasan text, p_konfirmasi boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  d inti.draf_harga;
  r jsonb;
begin
  select * into d from inti.draf_harga where id = p_id and status = 'draf' for update;
  if not found then
    raise exception 'input_tidak_valid:draf' using errcode = '22023';
  end if;
  r := inti.terbitkan_harga_inti(u, d.komoditas, d.wilayah_id, d.harga_a, d.harga_b, d.harga_c, d.berlaku_dari,
                                 d.berlaku_sampai, v_alasan, p_konfirmasi);
  update inti.draf_harga set status = 'terbit', harga_id = (r ->> 'id')::bigint, diputuskan_oleh = u.id,
         diputuskan_pada = now() where id = d.id;
  return r;
end
$$;

create function api_v1.batalkan_draf_harga(p_id bigint, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  update inti.draf_harga set status = 'batal', diputuskan_oleh = u.id, diputuskan_pada = now()
   where id = p_id and status = 'draf';
  if not found then
    raise exception 'input_tidak_valid:draf' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'batalkan_draf_harga', 'harga_acuan', 'draf:' || p_id, null, null, v_alasan);
end
$$;

-- F13: papan harga = harga yang berlaku hari ini (zona waktu wilayah) per komoditas.
create function api_v1.papan_harga(p_wilayah smallint)
returns table (komoditas text, nama_komoditas text, versi int, berlaku_untuk text, harga_a bigint, harga_b bigint,
               harga_c bigint, berlaku_dari date, berlaku_sampai date)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_hari date;
begin
  perform inti.wajib_izin('harga.baca');
  if not exists (select 1 from inti.wilayah where id = p_wilayah) then
    raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end if;
  v_hari := inti.tanggal_lokal(now(), p_wilayah);
  return query
    select k.kode, k.nama, h.versi, case when h.wilayah_id is null then 'Semua wilayah' else 'Wilayah ini' end,
           h.harga_a, h.harga_b, h.harga_c, h.berlaku_dari, h.berlaku_sampai
      from inti.komoditas k
      cross join lateral (select * from inti.harga_pada(k.kode, p_wilayah, v_hari)) h
     where h.id is not null
     order by k.kode;
end
$$;

-- F7: panduan foto kelas mutu --------------------------------------------------------
create table inti.panduan_mutu (
  komoditas text not null references inti.komoditas (kode),
  kelas text not null check (inti.cek_kelas(kelas)),
  ciri text not null check (length(ciri) between 5 and 600),
  foto bytea check (foto is null or octet_length(foto) <= 300000),
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz not null default clock_timestamp(),
  primary key (komoditas, kelas)
);
alter table inti.panduan_mutu enable row level security;

create function api_v1.simpan_panduan_mutu(p_komoditas text, p_kelas text, p_ciri text, p_foto_base64 text, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_foto bytea;
  v_ciri text := btrim(coalesce(p_ciri, ''));
begin
  if not exists (select 1 from inti.komoditas where kode = p_komoditas) or not coalesce(inti.cek_kelas(p_kelas), false) then
    raise exception 'input_tidak_valid:komoditas' using errcode = '22023';
  end if;
  if length(v_ciri) < 5 or length(v_ciri) > 600 then
    raise exception 'input_tidak_valid:ciri' using errcode = '22023';
  end if;
  if p_foto_base64 is not null then
    begin
      v_foto := decode(p_foto_base64, 'base64');
    exception when others then
      raise exception 'input_tidak_valid:foto' using errcode = '22023';
    end;
    -- Hanya JPEG atau PNG, maksimal 300 KB (HP kelas bawah).
    if octet_length(v_foto) > 300000
       or not (substr(v_foto, 1, 3) = '\xffd8ff'::bytea or substr(v_foto, 1, 4) = '\x89504e47'::bytea) then
      raise exception 'input_tidak_valid:foto' using errcode = '22023';
    end if;
  end if;
  insert into inti.panduan_mutu (komoditas, kelas, ciri, foto, diubah_oleh)
  values (p_komoditas, p_kelas, v_ciri, v_foto, u.id)
  on conflict (komoditas, kelas) do update
    set ciri = excluded.ciri, foto = coalesce(excluded.foto, inti.panduan_mutu.foto), diubah_oleh = excluded.diubah_oleh,
        diubah_pada = clock_timestamp();
  perform inti.catat_audit(u.id, 'ubah_panduan_mutu', 'panduan_mutu', p_komoditas || ':' || p_kelas, null,
                           jsonb_build_object('ciri', v_ciri, 'foto_baru', v_foto is not null), v_alasan);
end
$$;

-- p_sejak = diubah_pada terbesar yang sudah dimiliki HP (dari server, bukan jam HP).
create function api_v1.panduan_mutu(p_sejak timestamptz default null)
returns table (komoditas text, kelas text, ciri text, foto text, diubah_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('harga.baca');
  return query
    select m.komoditas, m.kelas, m.ciri, translate(encode(m.foto, 'base64'), E'\n\r', ''), m.diubah_pada
      from inti.panduan_mutu m
     where p_sejak is null or m.diubah_pada > p_sejak
     order by m.komoditas, m.kelas;
end
$$;

-- Hak panggil ------------------------------------------------------------------------
revoke execute on function inti.terbitkan_harga_inti(inti.pengguna, text, smallint, bigint, bigint, bigint, date, date, text, boolean)
  from public;
revoke execute on function
  api_v1.simpan_harga(text, smallint, bigint, bigint, bigint, date, date, text, boolean, boolean),
  api_v1.daftar_draf_harga(),
  api_v1.terbitkan_draf_harga(bigint, text, boolean),
  api_v1.batalkan_draf_harga(bigint, text),
  api_v1.papan_harga(smallint),
  api_v1.simpan_panduan_mutu(text, text, text, text, text),
  api_v1.panduan_mutu(timestamptz)
from public, anon, authenticated, service_role;
grant execute on function
  api_v1.simpan_harga(text, smallint, bigint, bigint, bigint, date, date, text, boolean, boolean),
  api_v1.daftar_draf_harga(),
  api_v1.terbitkan_draf_harga(bigint, text, boolean),
  api_v1.batalkan_draf_harga(bigint, text),
  api_v1.papan_harga(smallint),
  api_v1.simpan_panduan_mutu(text, text, text, text, text),
  api_v1.panduan_mutu(timestamptz)
to authenticated;

-- ===== migrations\20261217001000_data_acuan_r2.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('bayar.serah_tunai'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261217001100_r2_bayar_fee.sql =====
-- Rilis 2, bagian 2 (dokumen v3.2: F5, F6, P2; aturan koreksi transaksi yang sudah dibayar)
--  * F5  Status pembayaran petani: keuangan menjadwalkan, lalu lunas lewat transfer (ditandai manual atau
--        cocok dari impor mutasi bank) atau tunai lewat pengumpul (pengumpul konfirmasi serah terima di HP,
--        keputusan pengguna 15 Des 2026). Petani dibayar sesuai struk (nilai berlaku setelah koreksi).
--  * F6  Ekspor daftar bayar (CSV, berita transfer = kode bayar) dan impor mutasi bank -> cocok / tidak cocok.
--  * P2  Fee pengumpul = fee_basis_poin × nilai berdasarkan berat DITERIMA gudang; selisih timbang > ambang
--        menahan fee sampai diperiksa keuangan; belum sampai gudang = "menyusul"; dibayar mingguan.
--  * Koreksi transaksi yang sudah dibayar: disetujui admin, lalu juga keuangan (izin koreksi.setujui_dibayar).
--        Selisih ditagihkan lagi (kurang bayar) atau tampil sebagai lebih bayar di rekonsiliasi.

-- ---------------------------------------------------------------------------
-- Tabel
-- ---------------------------------------------------------------------------
create table inti.bayar (
  id uuid primary key default gen_random_uuid(),
  kode text not null unique check (kode ~ '^NR[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$'),  -- berita transfer
  petani_id uuid not null references inti.petani (id),
  cara text not null check (cara in ('transfer', 'tunai')),
  pengumpul_id uuid references inti.pengguna (id),          -- wajib untuk tunai: yang menyerahkan uang
  jumlah bigint not null check (jumlah > 0),
  status text not null default 'dijadwalkan' check (status in ('dijadwalkan', 'dibayar', 'batal')),
  tanggal_jadwal date not null,
  catatan text,
  dijadwalkan_oleh uuid not null references inti.pengguna (id),
  dijadwalkan_pada timestamptz not null default now(),
  dibayar_pada timestamptz,
  dibayar_oleh uuid references inti.pengguna (id),
  sumber_lunas text check (sumber_lunas in ('manual', 'impor', 'hp')),
  rujukan text,
  dibatalkan_oleh uuid references inti.pengguna (id),
  check (cara <> 'tunai' or pengumpul_id is not null),
  check ((status = 'dibayar') = (dibayar_pada is not null))
);
alter table inti.bayar enable row level security;

create table inti.bayar_transaksi (
  bayar_id uuid not null references inti.bayar (id),
  transaksi_id uuid not null references inti.transaksi (id),
  jumlah bigint not null check (jumlah > 0),
  primary key (bayar_id, transaksi_id)
);
create index on inti.bayar_transaksi (transaksi_id);
alter table inti.bayar_transaksi enable row level security;

-- Baris mutasi bank yang pernah diimpor (impor ulang berkas yang sama tidak melunasi dua kali).
create table inti.mutasi_bank (
  id bigint generated always as identity primary key,
  tanggal date not null,
  jumlah bigint not null,
  keterangan text not null default '',
  rujukan text not null default '',
  hasil text not null,
  bayar_id uuid references inti.bayar (id),
  diimpor_oleh uuid not null references inti.pengguna (id),
  diimpor_pada timestamptz not null default now()
);
create unique index mutasi_bank_unik on inti.mutasi_bank (tanggal, jumlah, keterangan, rujukan);
alter table inti.mutasi_bank enable row level security;

create table inti.fee_bayar (
  id uuid primary key default gen_random_uuid(),
  pengumpul_id uuid not null references inti.pengguna (id),
  jumlah bigint not null check (jumlah > 0),
  rujukan text,
  dibayar_oleh uuid not null references inti.pengguna (id),
  dibayar_pada timestamptz not null default now()
);
alter table inti.fee_bayar enable row level security;

create table inti.fee_bayar_transaksi (
  transaksi_id uuid primary key references inti.transaksi (id),   -- fee satu transaksi dibayar sekali
  fee_bayar_id uuid not null references inti.fee_bayar (id),
  jumlah bigint not null check (jumlah >= 0)
);
alter table inti.fee_bayar_transaksi enable row level security;

-- Penerimaan bertanda selisih yang sudah diperiksa keuangan: fee-nya tidak ditahan lagi.
create table inti.periksa_penerimaan (
  penerimaan_id uuid primary key references inti.penerimaan (id),
  oleh uuid not null references inti.pengguna (id),
  alasan text not null,
  waktu timestamptz not null default now()
);
alter table inti.periksa_penerimaan enable row level security;

create trigger bayar_transaksi_append_only before update or delete on inti.bayar_transaksi
  for each row execute function inti.tolak_ubah();
create trigger mutasi_bank_append_only before update or delete on inti.mutasi_bank
  for each row execute function inti.tolak_ubah();
create trigger fee_bayar_append_only before update or delete on inti.fee_bayar
  for each row execute function inti.tolak_ubah();
create trigger fee_bayar_transaksi_append_only before update or delete on inti.fee_bayar_transaksi
  for each row execute function inti.tolak_ubah();
create trigger periksa_penerimaan_append_only before update or delete on inti.periksa_penerimaan
  for each row execute function inti.tolak_ubah();

-- ---------------------------------------------------------------------------
-- Status bayar & fee per transaksi
-- ---------------------------------------------------------------------------
create view inti.status_bayar as
select tb.id as transaksi_id,
       inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas) as total,
       coalesce(sum(bt.jumlah) filter (where b.status = 'dibayar'), 0)::bigint as terbayar,
       coalesce(sum(bt.jumlah) filter (where b.status = 'dijadwalkan'), 0)::bigint as dijadwalkan,
       max(b.dibayar_pada) filter (where b.status = 'dibayar') as dibayar_pada,
       (array_agg(b.cara order by b.dijadwalkan_pada desc) filter (where b.status <> 'batal'))[1] as cara
  from inti.transaksi_berlaku tb
  left join inti.bayar_transaksi bt on bt.transaksi_id = tb.id
  left join inti.bayar b on b.id = bt.bayar_id
 group by tb.id, tb.berat_gram, tb.harga_id, tb.kelas;

create function inti.label_bayar(p_total bigint, p_terbayar bigint, p_dijadwalkan bigint) returns text
language sql immutable set search_path = '' as $$
  select case when p_terbayar > p_total then 'lebih_bayar'
              when p_terbayar = p_total then 'dibayar'
              when p_dijadwalkan > 0 then 'dijadwalkan'
              when p_terbayar > 0 then 'sebagian'
              else 'belum' end
$$;

-- Sama persis dengan feeTransaksi() di packages/nr_core (pembulatan ke rupiah terdekat).
create function inti.fee_transaksi(p_total bigint, p_tercatat bigint, p_timbang bigint) returns bigint
language sql stable set search_path = '' as $$
  select case when coalesce(p_tercatat, 0) <= 0 then 0::bigint else
    floor((p_total::numeric * (select nilai::int from inti.parameter where kunci = 'fee_basis_poin')
           * least(p_timbang, p_tercatat) * 2 + p_tercatat::numeric * 10000) / (p_tercatat::numeric * 10000 * 2))::bigint end
$$;

create view inti.fee_rinci as
select tb.id as transaksi_id, tb.kode_struk, tb.pengumpul_id, tb.wilayah_id, tb.waktu_perangkat,
       inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas) as total,
       r.id as penerimaan_id, r.selisih_persen, r.perlu_periksa,
       (pr.penerimaan_id is not null) as diperiksa,
       coalesce(fb.jumlah, case when r.id is null then 0
                                else inti.fee_transaksi(inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas),
                                                        r.berat_tercatat_gram, r.berat_timbang_gram) end) as fee,
       fb.fee_bayar_id,
       case when fb.transaksi_id is not null then 'dibayar'
            when r.id is null then 'menyusul'
            when r.perlu_periksa and pr.penerimaan_id is null then 'ditahan'
            else 'siap' end as status
  from inti.transaksi_berlaku tb
  left join inti.penerimaan_transaksi pt on pt.transaksi_id = tb.id
  left join inti.penerimaan r on r.id = pt.penerimaan_id
  left join inti.periksa_penerimaan pr on pr.penerimaan_id = r.id
  left join inti.fee_bayar_transaksi fb on fb.transaksi_id = tb.id;

create function inti.kode_bayar() returns text
language plpgsql volatile set search_path = '' as $$
declare
  v text;
begin
  loop
    select 'NR' || string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
      into v from generate_series(1, 6);
    exit when not exists (select 1 from inti.bayar where kode = v);
  end loop;
  return v;
end
$$;

-- Audit per bidang: keuangan juga melihat pembayaran & fee.
create or replace function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan',
                                               'pembayaran', 'fee')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname')
             when 'pendamping' then p_objek = 'petani' and p_aksi <> 'baca_rekening'
             else false
           end)
$$;

-- ---------------------------------------------------------------------------
-- F5/F6: pembayaran petani (web keuangan)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_tagihan(p_wilayah smallint default null)
returns table (transaksi_id uuid, kode_struk text, waktu timestamptz, wilayah_id smallint, petani_id uuid, petani text,
               pengumpul_id uuid, pengumpul text, total bigint, terbayar bigint, sisa bigint, umur_hari int,
               rekening_ada boolean, dikoreksi boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('bayar.kelola');
  return query
    select tb.id, tb.kode_struk, tb.waktu_perangkat, tb.wilayah_id, tb.petani_id, p.nama, tb.pengumpul_id, g.nama,
           s.total, s.terbayar, s.total - s.terbayar, (current_date - tb.waktu_perangkat::date)::int,
           (p.rekening_no is not null and p.rekening_bank is not null), tb.dikoreksi
      from inti.transaksi_berlaku tb
      join inti.status_bayar s on s.transaksi_id = tb.id
      join inti.petani p on p.id = tb.petani_id
      join inti.pengguna g on g.id = tb.pengumpul_id
     where s.total > s.terbayar and s.dijadwalkan = 0
       and (p_wilayah is null or tb.wilayah_id = p_wilayah)
     order by tb.waktu_perangkat;
end
$$;

create function api_v1.jadwalkan_bayar(p_transaksi uuid[], p_cara text, p_tanggal date default null, p_catatan text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  g record;
  v_id uuid;
  v_kode text;
  v_keluar jsonb := '[]'::jsonb;
begin
  if p_cara not in ('transfer', 'tunai') then
    raise exception 'input_tidak_valid:cara' using errcode = '22023';
  end if;
  if coalesce(cardinality(p_transaksi), 0) = 0 or cardinality(p_transaksi) > 500 then
    raise exception 'input_tidak_valid:tagihan' using errcode = '22023';
  end if;
  -- Kunci transaksi supaya dua keuangan tidak menjadwalkan tagihan yang sama bersamaan.
  perform 1 from inti.transaksi where id = any (p_transaksi) order by id for update;
  if (select count(*) from inti.transaksi where id = any (p_transaksi)) <> cardinality(array(select distinct unnest(p_transaksi)))
     or exists (select 1 from inti.status_bayar s where s.transaksi_id = any (p_transaksi)
                 and (s.total <= s.terbayar or s.dijadwalkan > 0)) then
    raise exception 'input_tidak_valid:tagihan' using errcode = '22023';
  end if;
  -- Satu pembayaran per petani (transfer) atau per petani + pengumpul penyerah (tunai).
  for g in
    select tb.petani_id, case when p_cara = 'tunai' then tb.pengumpul_id end as pengumpul_id,
           sum(s.total - s.terbayar)::bigint as jumlah, array_agg(tb.id) as ids
      from inti.transaksi_berlaku tb join inti.status_bayar s on s.transaksi_id = tb.id
     where tb.id = any (p_transaksi)
     group by 1, 2
  loop
    if p_cara = 'transfer' and not exists (select 1 from inti.petani p where p.id = g.petani_id
                                            and p.rekening_no is not null and p.rekening_bank is not null) then
      raise exception 'rekening_kosong' using errcode = 'P0001';
    end if;
    v_kode := inti.kode_bayar();
    insert into inti.bayar (kode, petani_id, cara, pengumpul_id, jumlah, tanggal_jadwal, catatan, dijadwalkan_oleh)
    values (v_kode, g.petani_id, p_cara, g.pengumpul_id, g.jumlah, coalesce(p_tanggal, current_date), nullif(btrim(p_catatan), ''), u.id)
    returning id into v_id;
    insert into inti.bayar_transaksi (bayar_id, transaksi_id, jumlah)
    select v_id, s.transaksi_id, s.total - s.terbayar from inti.status_bayar s where s.transaksi_id = any (g.ids);
    perform inti.catat_audit(u.id, 'jadwalkan_bayar', 'pembayaran', v_kode, null,
                             jsonb_build_object('cara', p_cara, 'jumlah', g.jumlah, 'transaksi', to_jsonb(g.ids)), p_catatan);
    v_keluar := v_keluar || jsonb_build_object('id', v_id, 'kode', v_kode, 'jumlah', g.jumlah, 'cara', p_cara,
                                               'petani', (select nama from inti.petani where id = g.petani_id));
  end loop;
  return v_keluar;
end
$$;

create function api_v1.daftar_bayar(p_status text default null, p_batas int default 500)
returns table (id uuid, kode text, petani_id uuid, petani text, cara text, pengumpul text, jumlah bigint, status text,
               tanggal_jadwal date, dijadwalkan_oleh text, dibayar_pada timestamptz, sumber_lunas text, rujukan text,
               struk text[], catatan text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('bayar.kelola');
  return query
    select b.id, b.kode, b.petani_id, p.nama, b.cara, g.nama, b.jumlah, b.status, b.tanggal_jadwal, d.nama,
           b.dibayar_pada, b.sumber_lunas, b.rujukan,
           array(select t.kode_struk from inti.bayar_transaksi bt join inti.transaksi t on t.id = bt.transaksi_id
                  where bt.bayar_id = b.id order by t.kode_struk), b.catatan
      from inti.bayar b
      join inti.petani p on p.id = b.petani_id
      join inti.pengguna d on d.id = b.dijadwalkan_oleh
      left join inti.pengguna g on g.id = b.pengumpul_id
     where p_status is null or b.status = p_status
     order by b.dijadwalkan_pada desc
     limit least(greatest(coalesce(p_batas, 500), 1), 2000);
end
$$;

-- Daftar untuk bank: rekening tampil lengkap hanya di sini (keuangan) dan tercatat di audit.
create function api_v1.ekspor_daftar_bayar()
returns table (kode text, petani text, bank text, nomor_rekening text, atas_nama text, jumlah bigint, tanggal_jadwal date)
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  v_n int;
begin
  if not inti.punya_izin(u.id, 'petani.baca_rekening', current_setting('nr.kanal', true)) then
    raise exception 'izin_ditolak:petani.baca_rekening' using errcode = '42501';
  end if;
  select count(*) into v_n from inti.bayar where status = 'dijadwalkan' and cara = 'transfer';
  perform inti.catat_audit(u.id, 'ekspor_daftar_bayar', 'pembayaran', null, null, jsonb_build_object('baris', v_n), null);
  return query
    select b.kode, p.nama, p.rekening_bank, p.rekening_no, p.rekening_nama, b.jumlah, b.tanggal_jadwal
      from inti.bayar b join inti.petani p on p.id = b.petani_id
     where b.status = 'dijadwalkan' and b.cara = 'transfer'
     order by b.tanggal_jadwal, p.nama;
end
$$;

create function api_v1.tandai_dibayar(p_bayar uuid, p_rujukan text, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  b inti.bayar;
begin
  select * into b from inti.bayar where id = p_bayar and status = 'dijadwalkan' for update;
  if not found then
    raise exception 'input_tidak_valid:bayar' using errcode = '22023';
  end if;
  -- Tunai hanya dilunasi oleh pengumpul yang menyerahkan (konfirmasi di HP).
  if b.cara <> 'transfer' then
    raise exception 'input_tidak_valid:cara' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_rujukan, ''))) < 3 then
    raise exception 'input_tidak_valid:rujukan' using errcode = '22023';
  end if;
  update inti.bayar set status = 'dibayar', dibayar_pada = now(), dibayar_oleh = u.id, sumber_lunas = 'manual',
         rujukan = btrim(p_rujukan) where id = b.id;
  perform inti.catat_audit(u.id, 'tandai_dibayar', 'pembayaran', b.kode, null,
                           jsonb_build_object('jumlah', b.jumlah, 'rujukan', btrim(p_rujukan)), v_alasan);
end
$$;

create function api_v1.batalkan_bayar(p_bayar uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  b inti.bayar;
begin
  select * into b from inti.bayar where id = p_bayar and status = 'dijadwalkan' for update;
  if not found then
    raise exception 'input_tidak_valid:bayar' using errcode = '22023';
  end if;
  update inti.bayar set status = 'batal', dibatalkan_oleh = u.id where id = b.id;
  perform inti.catat_audit(u.id, 'batalkan_bayar', 'pembayaran', b.kode, jsonb_build_object('jumlah', b.jumlah), null, v_alasan);
end
$$;

-- p_baris: [{tanggal, jumlah, keterangan, rujukan}] hasil baca CSV mutasi bank di peramban.
create function api_v1.impor_mutasi_bank(p_baris jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  r jsonb;
  i int := 0;
  v_tgl date;
  v_jml bigint;
  v_ket text;
  v_ruj text;
  v_kode text;
  v_hasil text;
  b inti.bayar;
  v_keluar jsonb := '[]'::jsonb;
  v_cocok int := 0;
begin
  if jsonb_typeof(p_baris) <> 'array' or jsonb_array_length(p_baris) > 2000 then
    raise exception 'input_tidak_valid:baris' using errcode = '22023';
  end if;
  for r in select * from jsonb_array_elements(p_baris) loop
    i := i + 1;
    b := null;
    v_kode := null;
    begin
      v_tgl := (r ->> 'tanggal')::date;
      v_jml := abs(round((r ->> 'jumlah')::numeric))::bigint;
      v_ket := left(btrim(coalesce(r ->> 'keterangan', '')), 300);
      v_ruj := left(btrim(coalesce(r ->> 'rujukan', '')), 100);
      if v_tgl is null or v_jml <= 0 then
        raise exception 'x';
      end if;
    exception when others then
      v_keluar := v_keluar || jsonb_build_object('baris', i, 'hasil', 'baris_tidak_valid');
      continue;
    end;
    if exists (select 1 from inti.mutasi_bank m where m.tanggal = v_tgl and m.jumlah = v_jml and m.keterangan = v_ket
                and m.rujukan = v_ruj) then
      v_keluar := v_keluar || jsonb_build_object('baris', i, 'tanggal', v_tgl, 'jumlah', v_jml, 'keterangan', v_ket,
                                                 'hasil', 'sudah_diimpor');
      continue;
    end if;
    v_kode := substring(upper(v_ket) from 'NR[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}');
    if v_kode is not null then
      select * into b from inti.bayar where kode = v_kode for update;
    end if;
    v_hasil := case when b.id is null then 'kode_tidak_ditemukan'
                    when b.status = 'dibayar' then 'sudah_dibayar'
                    when b.status = 'batal' then 'bayar_dibatalkan'
                    when b.cara <> 'transfer' then 'bukan_transfer'
                    when b.jumlah <> v_jml then 'jumlah_beda'
                    else 'cocok' end;
    if v_hasil = 'cocok' then
      update inti.bayar set status = 'dibayar', dibayar_pada = (v_tgl + time '12:00') at time zone 'Asia/Jakarta',
             dibayar_oleh = u.id, sumber_lunas = 'impor', rujukan = nullif(v_ruj, '') where id = b.id;
      v_cocok := v_cocok + 1;
    end if;
    insert into inti.mutasi_bank (tanggal, jumlah, keterangan, rujukan, hasil, bayar_id, diimpor_oleh)
    values (v_tgl, v_jml, v_ket, v_ruj, v_hasil, b.id, u.id);
    v_keluar := v_keluar || jsonb_build_object('baris', i, 'tanggal', v_tgl, 'jumlah', v_jml, 'keterangan', v_ket, 'kode', v_kode,
                                               'hasil', v_hasil, 'jumlah_bayar', b.jumlah,
                                               'petani', (select nama from inti.petani where id = b.petani_id));
  end loop;
  perform inti.catat_audit(u.id, 'impor_mutasi_bank', 'pembayaran', null, null,
                           jsonb_build_object('baris', i, 'cocok', v_cocok), null);
  return v_keluar;
end
$$;

-- Rekonsiliasi: rata-rata hari bayar (target Gate 3: ≤ 8 hari), tunggakan, lebih bayar setelah koreksi.
create function api_v1.ringkasan_bayar(p_hari int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_hari int := least(greatest(coalesce(p_hari, 30), 1), 366);
begin
  perform inti.wajib_izin('bayar.kelola');
  return jsonb_build_object(
    'rata_hari_bayar', (select round(avg(extract(epoch from (b.dibayar_pada - t.waktu_perangkat)) / 86400)::numeric, 1)
                          from inti.bayar b join inti.bayar_transaksi bt on bt.bayar_id = b.id
                          join inti.transaksi t on t.id = bt.transaksi_id
                         where b.status = 'dibayar' and b.dibayar_pada > now() - make_interval(days => v_hari)),
    'dibayar_jumlah', (select coalesce(sum(jumlah), 0) from inti.bayar
                        where status = 'dibayar' and dibayar_pada > now() - make_interval(days => v_hari)),
    'tagihan_belum', (select coalesce(sum(s.total - s.terbayar - s.dijadwalkan), 0) from inti.status_bayar s
                       where s.total > s.terbayar + s.dijadwalkan),
    'dijadwalkan', (select coalesce(sum(jumlah), 0) from inti.bayar where status = 'dijadwalkan'),
    'lewat_8_hari', (select count(*) from inti.status_bayar s join inti.transaksi t on t.id = s.transaksi_id
                      where s.total > s.terbayar and t.waktu_perangkat < now() - interval '8 days'),
    'lebih_bayar', (select coalesce(jsonb_agg(jsonb_build_object('transaksi_id', s.transaksi_id, 'kode_struk', t.kode_struk,
                                                                 'petani', p.nama, 'total', s.total, 'terbayar', s.terbayar,
                                                                 'selisih', s.terbayar - s.total)), '[]'::jsonb)
                      from inti.status_bayar s join inti.transaksi_berlaku t on t.id = s.transaksi_id
                      join inti.petani p on p.id = t.petani_id
                     where s.terbayar > s.total));
end
$$;

-- ---------------------------------------------------------------------------
-- Koreksi transaksi yang sudah dibayar: admin lalu keuangan
-- ---------------------------------------------------------------------------
alter table inti.koreksi drop constraint koreksi_status_check;
alter table inti.koreksi add constraint koreksi_status_check
  check (status in ('menunggu', 'menunggu_keuangan', 'disetujui', 'ditolak', 'ditarik'));
alter table inti.koreksi add column penyetuju_keuangan uuid references inti.pengguna (id),
                         add column diputuskan_keuangan_pada timestamptz,
                         add constraint koreksi_keuangan_bukan_pengaju check (penyetuju_keuangan is null or penyetuju_keuangan <> pengaju);
drop index inti.koreksi_satu_menunggu;
create unique index koreksi_satu_menunggu on inti.koreksi (transaksi_id) where status in ('menunggu', 'menunggu_keuangan');

create or replace function api_v1.putuskan_koreksi(p_id uuid, p_setuju boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('koreksi.setujui');
  v_alasan text := inti.wajib_alasan(p_alasan);
  k inti.koreksi;
  s inti.status_bayar;
  v_status text;
begin
  select * into k from inti.koreksi where id = p_id and status = 'menunggu' for update;
  if not found then
    raise exception 'input_tidak_valid:koreksi' using errcode = '22023';
  end if;
  if k.pengaju = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  select * into s from inti.status_bayar where transaksi_id = k.transaksi_id;
  if p_setuju and s.dijadwalkan > 0 then
    -- Jumlah yang dijadwalkan akan berubah: batalkan jadwal bayar dulu supaya bank tidak membayar nilai lama.
    raise exception 'bayar_terjadwal' using errcode = 'P0001';
  end if;
  v_status := case when not p_setuju then 'ditolak' when s.terbayar > 0 then 'menunggu_keuangan' else 'disetujui' end;
  update inti.koreksi set status = v_status, penyetuju = u.id, alasan_keputusan = v_alasan,
         diputuskan_pada = clock_timestamp() where id = k.id;
  perform inti.catat_audit(u.id, case v_status when 'disetujui' then 'setujui_koreksi' when 'ditolak' then 'tolak_koreksi'
                                               else 'setujui_koreksi_admin' end, 'transaksi',
                           k.transaksi_id::text, null, jsonb_build_object('jenis', k.jenis, 'nilai_baru', k.nilai_baru), v_alasan);
end
$$;

create function api_v1.daftar_koreksi_dibayar()
returns table (id uuid, transaksi_id uuid, kode_struk text, pengaju text, petani text, jenis text, nilai_lama jsonb,
               nilai_baru jsonb, keterangan text, ada_foto boolean, disetujui_admin text, alasan_admin text,
               total_lama bigint, terbayar bigint, diajukan_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui_dibayar');
  return query
    select k.id, k.transaksi_id, t.kode_struk, g.nama, p.nama, k.jenis,
           jsonb_build_object('berat_gram', tb.berat_gram, 'kelas', tb.kelas, 'petani_id', tb.petani_id),
           k.nilai_baru, k.keterangan, k.foto_bukti is not null, a.nama, k.alasan_keputusan, s.total, s.terbayar, k.diajukan_pada
      from inti.koreksi k
      join inti.transaksi t on t.id = k.transaksi_id
      join inti.transaksi_berlaku tb on tb.id = k.transaksi_id
      join inti.status_bayar s on s.transaksi_id = k.transaksi_id
      join inti.pengguna g on g.id = k.pengaju
      join inti.pengguna a on a.id = k.penyetuju
      join inti.petani p on p.id = tb.petani_id
     where k.status = 'menunggu_keuangan'
     order by k.diputuskan_pada;
end
$$;

create function api_v1.foto_bukti_koreksi_dibayar(p_id uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui_dibayar');
  return (select translate(encode(foto_bukti, 'base64'), E'\n\r', '') from inti.koreksi
           where id = p_id and status = 'menunggu_keuangan');
end
$$;

create function api_v1.putuskan_koreksi_dibayar(p_id uuid, p_setuju boolean, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('koreksi.setujui_dibayar');
  v_alasan text := inti.wajib_alasan(p_alasan);
  k inti.koreksi;
begin
  select * into k from inti.koreksi where id = p_id and status = 'menunggu_keuangan' for update;
  if not found then
    raise exception 'input_tidak_valid:koreksi' using errcode = '22023';
  end if;
  if k.pengaju = u.id or k.penyetuju = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  update inti.koreksi set status = case when p_setuju then 'disetujui' else 'ditolak' end, penyetuju_keuangan = u.id,
         diputuskan_keuangan_pada = clock_timestamp() where id = k.id;
  perform inti.catat_audit(u.id, case when p_setuju then 'setujui_koreksi_dibayar' else 'tolak_koreksi_dibayar' end, 'koreksi',
                           k.id::text, null, jsonb_build_object('transaksi_id', k.transaksi_id, 'jenis', k.jenis,
                                                                'nilai_baru', k.nilai_baru), v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- P2: fee pengumpul (web keuangan)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_fee()
returns table (pengumpul_id uuid, pengumpul text, wilayah_id smallint, siap bigint, n_siap bigint, ditahan bigint, n_ditahan bigint,
               menyusul bigint, n_menyusul bigint, dibayar bigint, terakhir_dibayar timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('fee.kelola');
  return query
    select g.id, g.nama, g.wilayah_id,
           coalesce(sum(f.fee) filter (where f.status = 'siap'), 0)::bigint, count(*) filter (where f.status = 'siap'),
           coalesce(sum(f.fee) filter (where f.status = 'ditahan'), 0)::bigint, count(*) filter (where f.status = 'ditahan'),
           coalesce(sum(inti.fee_transaksi(f.total, 1, 1)) filter (where f.status = 'menyusul'), 0)::bigint,
           count(*) filter (where f.status = 'menyusul'),
           coalesce(sum(f.fee) filter (where f.status = 'dibayar'), 0)::bigint,
           (select max(b.dibayar_pada) from inti.fee_bayar b where b.pengumpul_id = g.id)
      from inti.pengguna g join inti.fee_rinci f on f.pengumpul_id = g.id
     group by g.id, g.nama, g.wilayah_id
     order by g.nama;
end
$$;

create function api_v1.rinci_fee(p_pengumpul uuid)
returns table (transaksi_id uuid, kode_struk text, waktu timestamptz, total bigint, fee bigint, status text,
               penerimaan_id uuid, selisih_persen numeric, diperiksa boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('fee.kelola');
  return query
    select f.transaksi_id, f.kode_struk, f.waktu_perangkat, f.total, f.fee, f.status, f.penerimaan_id, f.selisih_persen, f.diperiksa
      from inti.fee_rinci f where f.pengumpul_id = p_pengumpul
     order by f.waktu_perangkat desc;
end
$$;

create function api_v1.bayar_fee(p_pengumpul uuid, p_rujukan text, p_alasan text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('fee.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_id uuid;
  v_jumlah bigint;
  v_n int;
begin
  if u.id = p_pengumpul then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  -- Kunci per pengumpul supaya fee tidak terbayar dua kali.
  perform 1 from inti.pengguna where id = p_pengumpul for update;
  select coalesce(sum(fee), 0), count(*) into v_jumlah, v_n from inti.fee_rinci where pengumpul_id = p_pengumpul and status = 'siap';
  if v_jumlah <= 0 then
    raise exception 'input_tidak_valid:fee_kosong' using errcode = '22023';
  end if;
  insert into inti.fee_bayar (pengumpul_id, jumlah, rujukan, dibayar_oleh)
  values (p_pengumpul, v_jumlah, nullif(btrim(p_rujukan), ''), u.id) returning id into v_id;
  insert into inti.fee_bayar_transaksi (transaksi_id, fee_bayar_id, jumlah)
  select transaksi_id, v_id, fee from inti.fee_rinci where pengumpul_id = p_pengumpul and status = 'siap';
  perform inti.catat_audit(u.id, 'bayar_fee', 'fee', p_pengumpul::text, null,
                           jsonb_build_object('jumlah', v_jumlah, 'transaksi', v_n, 'rujukan', p_rujukan), v_alasan);
  return jsonb_build_object('id', v_id, 'jumlah', v_jumlah, 'transaksi', v_n);
end
$$;

create function api_v1.lepas_tahan_fee(p_penerimaan uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('fee.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if not exists (select 1 from inti.penerimaan where id = p_penerimaan and perlu_periksa) then
    raise exception 'input_tidak_valid:penerimaan' using errcode = '22023';
  end if;
  insert into inti.periksa_penerimaan (penerimaan_id, oleh, alasan) values (p_penerimaan, u.id, v_alasan)
  on conflict (penerimaan_id) do nothing;
  perform inti.catat_audit(u.id, 'lepas_tahan_fee', 'fee', p_penerimaan::text, null, null, v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- HP: serah tunai (antrean) + status bayar & fee di tarik_data
-- ---------------------------------------------------------------------------
create function inti.proses_serah_tunai(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  b inti.bayar;
begin
  select * into b from inti.bayar where id = (j ->> 'bayar_id')::uuid for update;
  if not found or b.cara <> 'tunai' or b.pengumpul_id <> u.id then
    raise exception 'input_tidak_valid:bayar' using errcode = '22023';
  end if;
  if b.status <> 'dijadwalkan' then
    raise exception 'input_tidak_valid:status_bayar' using errcode = '22023';
  end if;
  update inti.bayar set status = 'dibayar', dibayar_pada = least(p_waktu, now()), dibayar_oleh = u.id, sumber_lunas = 'hp'
   where id = b.id;
  perform inti.catat_audit(u.id, 'serah_tunai', 'pembayaran', b.kode, null, jsonb_build_object('jumlah', b.jumlah), null);
  return jsonb_build_object('kode', b.kode);
end
$$;

create or replace function api_v1.kirim_antrean(p_item jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
  v_perangkat uuid := inti.perangkat_dari_header();
  it jsonb;
  v_id uuid;
  v_jenis text;
  v_waktu timestamptz;
  v_izin text;
  v_hasil jsonb;
  v_ada inti.kiriman;
  v_keluar jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(p_item) <> 'array' or jsonb_array_length(p_item) > 200 then
    raise exception 'input_tidak_valid:item' using errcode = '22023';
  end if;
  for it in select * from jsonb_array_elements(p_item) loop
    begin
      v_id := (it ->> 'id_klien')::uuid;
      v_jenis := it ->> 'jenis';
      v_waktu := (it ->> 'waktu_perangkat')::timestamptz;
    exception when others then
      v_keluar := v_keluar || jsonb_build_object('id_klien', it ->> 'id_klien', 'hasil', 'ditolak', 'galat', 'input_tidak_valid:item');
      continue;
    end;
    select * into v_ada from inti.kiriman where id_klien = v_id;
    if found then
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', v_ada.hasil, 'galat', v_ada.galat, 'ulang', true);
      continue;
    end if;
    v_izin := case v_jenis
      when 'petani_daftar' then 'petani.daftar'
      when 'petani_ubah_kontak' then 'petani.ubah_kontak'
      when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
      when 'transaksi' then 'transaksi.catat'
      when 'cetak_struk' then 'transaksi.catat'
      when 'koreksi_ajukan' then 'koreksi.ajukan'
      when 'koreksi_tarik' then 'koreksi.ajukan'
      when 'penerimaan' then 'stok.kelola'
      when 'mutasi_keluar' then 'stok.kelola'
      when 'opname' then 'opname.kelola'
      when 'serah_tunai' then 'bayar.serah_tunai'
    end;
    begin
      if v_izin is null then
        raise exception 'input_tidak_valid:jenis' using errcode = '22023';
      end if;
      if not inti.punya_izin(u.id, v_izin) then
        raise exception 'izin_ditolak:%', v_izin using errcode = '42501';
      end if;
      if not u.aktif and (u.nonaktif_pada is null or v_waktu > u.nonaktif_pada) then
        raise exception 'akun_nonaktif' using errcode = '42501';
      end if;
      perform set_config('nr.izin', v_izin, true);
      v_hasil := case v_jenis
        when 'petani_daftar' then inti.proses_petani_daftar(u, it -> 'isi', v_waktu)
        when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, it -> 'isi')
        when 'petani_ajukan' then inti.proses_petani_ajukan(u, it -> 'isi')
        when 'transaksi' then inti.proses_transaksi(u, it -> 'isi', v_waktu, v_perangkat)
        when 'cetak_struk' then inti.proses_cetak_struk(u, it -> 'isi', v_waktu)
        when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, it -> 'isi', v_waktu)
        when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, it -> 'isi')
        when 'penerimaan' then inti.proses_penerimaan(u, it -> 'isi', v_waktu)
        when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, it -> 'isi', v_waktu)
        when 'opname' then inti.proses_opname(u, it -> 'isi', v_waktu)
        when 'serah_tunai' then inti.proses_serah_tunai(u, it -> 'isi', v_waktu)
      end;
      insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, waktu_perangkat)
      values (v_id, u.id, v_perangkat, v_jenis, 'diterima', v_waktu);
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'diterima', 'data', v_hasil);
    exception when others then
      if sqlstate in ('22023', '42501', '23505', '23503', '23514', '22P02', '22003', 'P0001') then
        insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, galat, waktu_perangkat)
        values (v_id, u.id, v_perangkat, coalesce(v_jenis, '?'), 'ditolak',
                case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                     when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end, v_waktu);
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'ditolak',
                      'galat', case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                                    when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end);
      else
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'coba_lagi');
      end if;
    end;
  end loop;
  perform set_config('nr.izin', '', true);
  update inti.perangkat set terakhir_sinkron = now() where id = v_perangkat;
  return v_keluar;
end
$$;

-- Data bayar & fee untuk HP pengumpul (ditambahkan ke tarik_data lewat fungsi terpisah supaya
-- tarik_data cukup digabung, tidak ditulis ulang).
create function inti.data_bayar_pengumpul(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'status_bayar', (select coalesce(jsonb_agg(jsonb_build_object('transaksi_id', s.transaksi_id,
                        'status', inti.label_bayar(s.total, s.terbayar, s.dijadwalkan), 'terbayar', s.terbayar,
                        'cara', s.cara, 'dibayar_pada', s.dibayar_pada)), '[]'::jsonb)
                       from inti.status_bayar s join inti.transaksi t on t.id = s.transaksi_id
                      where t.pengumpul_id = u.id and t.waktu_perangkat > now() - interval '90 days'),
    'bayar_tunai', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'kode', b.kode, 'petani', p.nama,
                        'jumlah', b.jumlah, 'status', b.status, 'tanggal_jadwal', b.tanggal_jadwal, 'dibayar_pada', b.dibayar_pada,
                        'struk', array(select t.kode_struk from inti.bayar_transaksi bt join inti.transaksi t on t.id = bt.transaksi_id
                                        where bt.bayar_id = b.id order by t.kode_struk))
                        order by b.tanggal_jadwal), '[]'::jsonb)
                      from inti.bayar b join inti.petani p on p.id = b.petani_id
                     where b.cara = 'tunai' and b.pengumpul_id = u.id
                       and (b.status = 'dijadwalkan' or (b.status = 'dibayar' and b.dibayar_pada > now() - interval '14 days'))),
    'fee', jsonb_build_object(
      'basis_poin', (select nilai::int from inti.parameter where kunci = 'fee_basis_poin'),
      'rinci', (select coalesce(jsonb_agg(jsonb_build_object('transaksi_id', f.transaksi_id, 'fee', f.fee, 'status', f.status)),
                                '[]'::jsonb)
                  from inti.fee_rinci f where f.pengumpul_id = u.id and f.waktu_perangkat > now() - interval '90 days'),
      'menyusul_perkiraan', (select coalesce(sum(inti.fee_transaksi(f.total, 1, 1)), 0) from inti.fee_rinci f
                              where f.pengumpul_id = u.id and f.status = 'menyusul'),
      'dibayar', (select coalesce(jsonb_agg(jsonb_build_object('jumlah', b.jumlah, 'rujukan', b.rujukan, 'dibayar_pada', b.dibayar_pada,
                                  'transaksi', (select count(*) from inti.fee_bayar_transaksi x where x.fee_bayar_id = b.id))
                                  order by b.dibayar_pada desc), '[]'::jsonb)
                    from (select * from inti.fee_bayar where pengumpul_id = u.id order by dibayar_pada desc limit 12) b)))
$$;

-- tarik_data versi Rilis 2 = versi sebelumnya + data bayar & fee untuk pengumpul.
alter function api_v1.tarik_data() rename to tarik_data_r1;
revoke execute on function api_v1.tarik_data_r1() from public, anon, authenticated, service_role;
alter function api_v1.tarik_data_r1() set schema inti;

create function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end;
end
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil
-- ---------------------------------------------------------------------------
revoke execute on function inti.label_bayar(bigint, bigint, bigint), inti.fee_transaksi(bigint, bigint, bigint), inti.kode_bayar(),
  inti.proses_serah_tunai(inti.pengguna, jsonb, timestamptz), inti.data_bayar_pengumpul(inti.pengguna), inti.tarik_data_r1()
  from public;
revoke execute on function
  api_v1.daftar_tagihan(smallint), api_v1.jadwalkan_bayar(uuid[], text, date, text), api_v1.daftar_bayar(text, int),
  api_v1.ekspor_daftar_bayar(), api_v1.tandai_dibayar(uuid, text, text), api_v1.batalkan_bayar(uuid, text),
  api_v1.impor_mutasi_bank(jsonb), api_v1.ringkasan_bayar(int), api_v1.daftar_koreksi_dibayar(),
  api_v1.foto_bukti_koreksi_dibayar(uuid), api_v1.putuskan_koreksi_dibayar(uuid, boolean, text), api_v1.daftar_fee(),
  api_v1.rinci_fee(uuid), api_v1.bayar_fee(uuid, text, text), api_v1.lepas_tahan_fee(uuid, text), api_v1.tarik_data()
from public, anon, authenticated, service_role;
grant execute on function
  api_v1.daftar_tagihan(smallint), api_v1.jadwalkan_bayar(uuid[], text, date, text), api_v1.daftar_bayar(text, int),
  api_v1.ekspor_daftar_bayar(), api_v1.tandai_dibayar(uuid, text, text), api_v1.batalkan_bayar(uuid, text),
  api_v1.impor_mutasi_bank(jsonb), api_v1.ringkasan_bayar(int), api_v1.daftar_koreksi_dibayar(),
  api_v1.foto_bukti_koreksi_dibayar(uuid), api_v1.putuskan_koreksi_dibayar(uuid, boolean, text), api_v1.daftar_fee(),
  api_v1.rinci_fee(uuid), api_v1.bayar_fee(uuid, text, text), api_v1.lepas_tahan_fee(uuid, text), api_v1.tarik_data()
to authenticated;

-- ===== migrations\20261217001200_r2_slip_ringkasan.sql =====
-- Rilis 2, bagian 3 (dokumen v3.2: F10, P12 bagian ringkasan bulanan)
--  * F10  Slip transaksi: dikirim pengumpul lewat WhatsApp (pengganti SMS berbayar, keputusan Rilis 1).
--         Setiap kiriman dicatat supaya "slip terkirim ≥ 95%" (Gate 3) bisa diukur; kirim ulang dari riwayat.
--         Slip koreksi dikirim setelah koreksi disetujui.
--  * P12  Ringkasan bulanan tiap tanggal 1 untuk petani binaan: jumlah transaksi, berat, nilai, dibayar, sisa.
--  Catatan jujur: "terkirim" = pengumpul membuka WhatsApp berisi slip untuk nomor petani; sampainya pesan
--  tidak bisa dipastikan aplikasi (tanpa layanan berbayar).
--  Zona waktu bulan: Maluku = WIT (Asia/Jayapura).

create table inti.slip (
  id uuid primary key,                                      -- id_klien antrean (idempoten)
  jenis text not null check (jenis in ('transaksi', 'koreksi', 'ringkasan')),
  transaksi_id uuid references inti.transaksi (id),
  koreksi_id uuid references inti.koreksi (id),
  petani_id uuid not null references inti.petani (id),
  bulan date check (bulan is null or extract(day from bulan) = 1),
  saluran text not null default 'whatsapp' check (saluran in ('whatsapp', 'sms')),
  pengirim uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  dicatat_pada timestamptz not null default now(),
  check ((jenis = 'transaksi') = (transaksi_id is not null and koreksi_id is null and bulan is null)
     and (jenis = 'koreksi') = (koreksi_id is not null and bulan is null)
     and (jenis = 'ringkasan') = (bulan is not null and transaksi_id is null and koreksi_id is null))
);
create index on inti.slip (transaksi_id);
create index on inti.slip (petani_id, bulan);
alter table inti.slip enable row level security;
create trigger slip_append_only before update or delete on inti.slip
  for each row execute function inti.tolak_ubah();

create function inti.bulan_wit(p timestamptz) returns date
language sql immutable set search_path = '' as $$
  select date_trunc('month', p at time zone 'Asia/Jayapura')::date
$$;

-- Ringkasan bulanan satu petani untuk satu bulan (semua pengumpul; nilai berlaku setelah koreksi).
create function inti.ringkasan_petani(p_petani uuid, p_bulan date) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('petani_id', p_petani, 'bulan', p_bulan,
           'transaksi', count(*), 'berat_gram', coalesce(sum(tb.berat_gram), 0),
           'total', coalesce(sum(s.total), 0), 'terbayar', coalesce(sum(least(s.terbayar, s.total)), 0))
    from inti.transaksi_berlaku tb join inti.status_bayar s on s.transaksi_id = tb.id
   where tb.petani_id = p_petani and inti.bulan_wit(tb.waktu_perangkat) = p_bulan
$$;

create function inti.proses_slip(u inti.pengguna, j jsonb, p_id uuid, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_jenis text := j ->> 'jenis';
  v_petani uuid;
  v_trx uuid;
  v_kor uuid;
  v_bulan date;
begin
  if v_jenis = 'transaksi' then
    select t.id, tb.petani_id into v_trx, v_petani
      from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
     where t.id = (j ->> 'transaksi_id')::uuid and t.pengumpul_id = u.id;
  elsif v_jenis = 'koreksi' then
    select k.id, tb.petani_id into v_kor, v_petani
      from inti.koreksi k join inti.transaksi t on t.id = k.transaksi_id join inti.transaksi_berlaku tb on tb.id = t.id
     where k.id = (j ->> 'koreksi_id')::uuid and k.status = 'disetujui' and t.pengumpul_id = u.id;
  elsif v_jenis = 'ringkasan' then
    v_bulan := (j ->> 'bulan')::date;
    if v_bulan is null or extract(day from v_bulan) <> 1 or v_bulan >= inti.bulan_wit(now()) then
      raise exception 'input_tidak_valid:bulan' using errcode = '22023';
    end if;
    select p.id into v_petani from inti.petani p where p.id = (j ->> 'petani_id')::uuid and p.pengumpul_pj = u.id;
  else
    raise exception 'input_tidak_valid:jenis_slip' using errcode = '22023';
  end if;
  if v_petani is null then
    raise exception 'input_tidak_valid:slip' using errcode = '22023';
  end if;
  insert into inti.slip (id, jenis, transaksi_id, koreksi_id, petani_id, bulan, saluran, pengirim, waktu_perangkat)
  values (p_id, v_jenis, v_trx, v_kor, v_petani, v_bulan, coalesce(j ->> 'saluran', 'whatsapp'), u.id, least(p_waktu, now()));
  return null;
end
$$;

-- ---------------------------------------------------------------------------
-- kirim_antrean: jenis -> izin dan jenis -> proses dipisah ke fungsi sendiri, supaya jenis baru di
-- rilis berikutnya cukup mengganti dua fungsi kecil ini (bukan menulis ulang seluruh kirim_antrean).
-- ---------------------------------------------------------------------------
create function inti.izin_jenis_antrean(p_jenis text) returns text
language sql immutable set search_path = '' as $$
  select case p_jenis
    when 'petani_daftar' then 'petani.daftar'
    when 'petani_ubah_kontak' then 'petani.ubah_kontak'
    when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
    when 'transaksi' then 'transaksi.catat'
    when 'cetak_struk' then 'transaksi.catat'
    when 'slip' then 'transaksi.catat'
    when 'koreksi_ajukan' then 'koreksi.ajukan'
    when 'koreksi_tarik' then 'koreksi.ajukan'
    when 'penerimaan' then 'stok.kelola'
    when 'mutasi_keluar' then 'stok.kelola'
    when 'opname' then 'opname.kelola'
    when 'serah_tunai' then 'bayar.serah_tunai'
  end
$$;

create function inti.proses_item_antrean(u inti.pengguna, p_jenis text, p_isi jsonb, p_id uuid, p_waktu timestamptz,
                                         p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
begin
  return case p_jenis
    when 'petani_daftar' then inti.proses_petani_daftar(u, p_isi, p_waktu)
    when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, p_isi)
    when 'petani_ajukan' then inti.proses_petani_ajukan(u, p_isi)
    when 'transaksi' then inti.proses_transaksi(u, p_isi, p_waktu, p_perangkat)
    when 'cetak_struk' then inti.proses_cetak_struk(u, p_isi, p_waktu)
    when 'slip' then inti.proses_slip(u, p_isi, p_id, p_waktu)
    when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, p_isi, p_waktu)
    when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, p_isi)
    when 'penerimaan' then inti.proses_penerimaan(u, p_isi, p_waktu)
    when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, p_isi, p_waktu)
    when 'opname' then inti.proses_opname(u, p_isi, p_waktu)
    when 'serah_tunai' then inti.proses_serah_tunai(u, p_isi, p_waktu)
  end;
end
$$;

create or replace function api_v1.kirim_antrean(p_item jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
  v_perangkat uuid := inti.perangkat_dari_header();
  it jsonb;
  v_id uuid;
  v_jenis text;
  v_waktu timestamptz;
  v_izin text;
  v_hasil jsonb;
  v_ada inti.kiriman;
  v_keluar jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(p_item) <> 'array' or jsonb_array_length(p_item) > 200 then
    raise exception 'input_tidak_valid:item' using errcode = '22023';
  end if;
  for it in select * from jsonb_array_elements(p_item) loop
    begin
      v_id := (it ->> 'id_klien')::uuid;
      v_jenis := it ->> 'jenis';
      v_waktu := (it ->> 'waktu_perangkat')::timestamptz;
    exception when others then
      v_keluar := v_keluar || jsonb_build_object('id_klien', it ->> 'id_klien', 'hasil', 'ditolak', 'galat', 'input_tidak_valid:item');
      continue;
    end;
    select * into v_ada from inti.kiriman where id_klien = v_id;
    if found then
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', v_ada.hasil, 'galat', v_ada.galat, 'ulang', true);
      continue;
    end if;
    v_izin := inti.izin_jenis_antrean(v_jenis);
    begin
      if v_izin is null then
        raise exception 'input_tidak_valid:jenis' using errcode = '22023';
      end if;
      if not inti.punya_izin(u.id, v_izin) then
        raise exception 'izin_ditolak:%', v_izin using errcode = '42501';
      end if;
      if not u.aktif and (u.nonaktif_pada is null or v_waktu > u.nonaktif_pada) then
        raise exception 'akun_nonaktif' using errcode = '42501';
      end if;
      perform set_config('nr.izin', v_izin, true);
      v_hasil := inti.proses_item_antrean(u, v_jenis, it -> 'isi', v_id, v_waktu, v_perangkat);
      insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, waktu_perangkat)
      values (v_id, u.id, v_perangkat, v_jenis, 'diterima', v_waktu);
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'diterima', 'data', v_hasil);
    exception when others then
      if sqlstate in ('22023', '42501', '23505', '23503', '23514', '22P02', '22003', 'P0001') then
        insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, galat, waktu_perangkat)
        values (v_id, u.id, v_perangkat, coalesce(v_jenis, '?'), 'ditolak',
                case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                     when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end, v_waktu);
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'ditolak',
                      'galat', case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                                    when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end);
      else
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'coba_lagi');
      end if;
    end;
  end loop;
  perform set_config('nr.izin', '', true);
  update inti.perangkat set terakhir_sinkron = now() where id = v_perangkat;
  return v_keluar;
end
$$;

-- ---------------------------------------------------------------------------
-- Data slip & ringkasan untuk HP pengumpul
-- ---------------------------------------------------------------------------
create function inti.data_slip_pengumpul(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'slip', (select coalesce(jsonb_agg(jsonb_build_object('jenis', x.jenis, 'transaksi_id', x.transaksi_id, 'koreksi_id', x.koreksi_id,
                                                          'petani_id', x.petani_id, 'bulan', x.bulan, 'kali', x.kali, 'terakhir', x.terakhir)),
                             '[]'::jsonb)
               from (select jenis, transaksi_id, koreksi_id, petani_id, bulan, count(*) as kali, max(waktu_perangkat) as terakhir
                       from inti.slip where pengirim = u.id and dicatat_pada > now() - interval '120 days'
                      group by 1, 2, 3, 4, 5) x),
    'ringkasan_bulanan', (select coalesce(jsonb_agg(inti.ringkasan_petani(p.id, b.bulan)
                                                    || jsonb_build_object('petani', p.nama, 'no_hp', p.no_hp)
                                                    order by p.nama), '[]'::jsonb)
                            from inti.petani p
                            cross join (select (inti.bulan_wit(now()) - interval '1 month')::date as bulan) b
                           where p.pengumpul_pj = u.id and p.status = 'aktif' and p.digabung_ke is null
                             and exists (select 1 from inti.transaksi_berlaku tb
                                          where tb.petani_id = p.id and inti.bulan_wit(tb.waktu_perangkat) = b.bulan)))
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'transaksi.catat') then inti.data_slip_pengumpul(u)
                 else jsonb_build_object('slip', '[]'::jsonb, 'ringkasan_bulanan', '[]'::jsonb) end;
end
$$;

-- ---------------------------------------------------------------------------
-- Ukuran Gate 3 "slip terkirim ≥ 95%" (web: dasbor)
-- ---------------------------------------------------------------------------
create function api_v1.ringkasan_slip(p_hari int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_dari timestamptz := now() - make_interval(days => least(greatest(coalesce(p_hari, 30), 1), 366));
begin
  perform inti.wajib_izin('dasbor.baca');
  return (
    with t as (
      select t.id, t.pengumpul_id, exists (select 1 from inti.slip s where s.transaksi_id = t.id) as terkirim
        from inti.transaksi t where t.waktu_perangkat > v_dari and t.sumber = 'aplikasi'),
    k as (
      select k.id, exists (select 1 from inti.slip s where s.koreksi_id = k.id) as terkirim
        from inti.koreksi k where k.status = 'disetujui' and coalesce(k.diputuskan_keuangan_pada, k.diputuskan_pada) > v_dari),
    r as (
      select p.id, exists (select 1 from inti.slip s where s.jenis = 'ringkasan' and s.petani_id = p.id
                            and s.bulan = (inti.bulan_wit(now()) - interval '1 month')::date) as terkirim
        from inti.petani p
       where p.status = 'aktif' and p.digabung_ke is null and p.pengumpul_pj is not null
         and exists (select 1 from inti.transaksi_berlaku tb where tb.petani_id = p.id
                      and inti.bulan_wit(tb.waktu_perangkat) = (inti.bulan_wit(now()) - interval '1 month')::date))
    select jsonb_build_object(
      'transaksi', (select count(*) from t),
      'terkirim', (select count(*) from t where terkirim),
      'persen', (select case when count(*) = 0 then null
                             else round(100.0 * count(*) filter (where terkirim) / count(*), 1) end from t),
      'koreksi', (select count(*) from k), 'koreksi_terkirim', (select count(*) from k where terkirim),
      'ringkasan_bulan', (inti.bulan_wit(now()) - interval '1 month')::date,
      'ringkasan_petani', (select count(*) from r), 'ringkasan_terkirim', (select count(*) from r where terkirim),
      'per_pengumpul', (select coalesce(jsonb_agg(jsonb_build_object('pengumpul', g.nama, 'transaksi', x.n, 'terkirim', x.ok)
                                                  order by x.ok::numeric / x.n, g.nama), '[]'::jsonb)
                          from (select pengumpul_id, count(*) n, count(*) filter (where terkirim) ok from t group by 1) x
                          join inti.pengguna g on g.id = x.pengumpul_id))
  );
end
$$;

revoke execute on function inti.bulan_wit(timestamptz), inti.ringkasan_petani(uuid, date),
  inti.proses_slip(inti.pengguna, jsonb, uuid, timestamptz), inti.izin_jenis_antrean(text),
  inti.proses_item_antrean(inti.pengguna, text, jsonb, uuid, timestamptz, uuid), inti.data_slip_pengumpul(inti.pengguna)
  from public;
revoke execute on function api_v1.ringkasan_slip(int) from public, anon, authenticated, service_role;
grant execute on function api_v1.ringkasan_slip(int) to authenticated;

-- ===== migrations\20261217001300_r2_portal_petani_aduan.sql =====
-- Rilis 2, bagian 4 (dokumen v3.2: P3, P12 riwayat, P4)
--  * P3  Verifikasi struk (publik, tanpa login): kode struk / isi QR "NRS1:KODE" -> sah atau tidak, nilai berlaku
--        setelah koreksi, status bayar. Tanpa data pribadi (nama petani disamarkan).
--  * P12 Riwayat transaksi petani di web. Pengganti kode SMS berbayar (keputusan pengguna 15 Des 2026):
--        masuk dengan kode salah satu struk miliknya + 4 digit terakhir nomor HP terdaftar -> sesi 30 menit.
--  * P4  Pengaduan multi-kanal: web (boleh tanpa nama), SMS/lisan dicatat pendamping/admin. Status
--        baru -> ditindaklanjuti -> selesai, penanggung jawab, tenggat 3 hari kerja, tidak bisa dihapus,
--        penanda "berulang" untuk sprint review. Keuangan membaca pengaduan terkait pembayaran.
--        Catatan: balasan SMS "ADUAN" otomatis butuh gerbang SMS berbayar -> tidak dibangun; diganti
--        tautan pengaduan web (dicatat di v3.3).
--  * Pembatasan laju per IP untuk semua endpoint publik (dokumen: "pembatasan laju per IP pada verifikasi
--        struk, pengaduan, dan kode").

-- ---------------------------------------------------------------------------
-- Pembatasan laju endpoint publik
-- ---------------------------------------------------------------------------
create table inti.percobaan_publik (
  id bigint generated always as identity primary key,
  jenis text not null,            -- verifikasi | masuk_petani | aduan | cek_aduan
  ip text not null,
  kunci text,                     -- mis. kode struk untuk masuk_petani
  berhasil boolean not null,
  waktu timestamptz not null default now()
);
create index on inti.percobaan_publik (jenis, ip, waktu);
create index on inti.percobaan_publik (jenis, kunci, waktu);
alter table inti.percobaan_publik enable row level security;

create function inti.ip_peminta() returns text
language sql stable set search_path = '' as $$
  select coalesce(nullif(btrim(split_part(
           nullif(current_setting('request.headers', true), '')::json ->> 'x-forwarded-for', ',', 1)), ''), 'tanpa-ip')
$$;

-- true bila percobaan [jenis] dari IP ini (atau kunci ini) sudah mencapai batas dalam jendela waktu.
create function inti.lewat_batas(p_jenis text, p_maks_ip int, p_menit int, p_kunci text default null, p_maks_kunci int default null,
                                 p_hanya_gagal boolean default false) returns boolean
language sql stable set search_path = '' as $$
  select (select count(*) from inti.percobaan_publik
           where jenis = p_jenis and ip = inti.ip_peminta() and waktu > now() - make_interval(mins => p_menit)
             and (not p_hanya_gagal or not berhasil)) >= p_maks_ip
      or (p_kunci is not null and
          (select count(*) from inti.percobaan_publik
            where jenis = p_jenis and kunci = p_kunci and waktu > now() - make_interval(mins => p_menit)
              and (not p_hanya_gagal or not berhasil)) >= p_maks_kunci)
$$;

create function inti.catat_percobaan(p_jenis text, p_berhasil boolean, p_kunci text default null) returns void
language sql set search_path = '' as $$
  delete from inti.percobaan_publik where waktu < now() - interval '2 days';
  insert into inti.percobaan_publik (jenis, ip, kunci, berhasil) values (p_jenis, inti.ip_peminta(), p_kunci, p_berhasil);
$$;

create function inti.kode_struk_bersih(p text) returns text
language sql immutable set search_path = '' as $$
  select upper(regexp_replace(regexp_replace(coalesce(p, ''), '^\s*NRS1:', '', 'i'), '[^A-Za-z0-9]', '', 'g'))
$$;

create function inti.samarkan_nama(p text) returns text
language sql immutable set search_path = '' as $$
  select string_agg(left(w, 1) || repeat('*', least(greatest(length(w) - 1, 1), 4)), ' ')
    from regexp_split_to_table(btrim(coalesce(p, '')), '\s+') w
$$;

-- ---------------------------------------------------------------------------
-- P3 verifikasi struk
-- ---------------------------------------------------------------------------
create function api_v1.verifikasi_struk(p_kode text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_kode text := inti.kode_struk_bersih(p_kode);
  r record;
  v_ada boolean;
begin
  if inti.lewat_batas('verifikasi', 30, 10) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select t.kode_struk, t.waktu_perangkat, t.komoditas, tb.kelas, tb.berat_gram, t.harga_per_kg, s.total, tb.dikoreksi,
         inti.label_bayar(s.total, s.terbayar, s.dijadwalkan) as status_bayar, s.dibayar_pada, p.nama, w.kecamatan || ' (' || w.gudang || ')' as wilayah,
         g.nama as pengumpul, t.sumber
    into r
    from inti.transaksi t
    join inti.transaksi_berlaku tb on tb.id = t.id
    join inti.status_bayar s on s.transaksi_id = t.id
    join inti.petani p on p.id = tb.petani_id
    join inti.pengguna g on g.id = t.pengumpul_id
    left join inti.wilayah w on w.id = t.wilayah_id
   where t.kode_struk = v_kode;
  -- Catatan: PERFORM mengubah FOUND, jadi hasil pencarian disimpan dulu.
  v_ada := found;
  perform inti.catat_percobaan('verifikasi', v_ada);
  if not v_ada then
    return jsonb_build_object('sah', false);
  end if;
  return jsonb_build_object('sah', true, 'kode_struk', r.kode_struk, 'waktu', r.waktu_perangkat, 'komoditas', r.komoditas,
    'kelas', r.kelas, 'berat_gram', r.berat_gram, 'harga_per_kg', r.harga_per_kg, 'total', r.total, 'dikoreksi', r.dikoreksi,
    'status_bayar', r.status_bayar, 'dibayar_pada', r.dibayar_pada, 'petani', inti.samarkan_nama(r.nama), 'wilayah', r.wilayah,
    'pengumpul', inti.samarkan_nama(r.pengumpul), 'sumber', r.sumber);
end
$$;

-- ---------------------------------------------------------------------------
-- P12 riwayat petani: masuk dengan kode struk + 4 digit akhir HP
-- ---------------------------------------------------------------------------
create table inti.sesi_petani (
  token_hash bytea primary key,
  petani_id uuid not null references inti.petani (id),
  dibuat_pada timestamptz not null default now(),
  kedaluwarsa timestamptz not null
);
alter table inti.sesi_petani enable row level security;

create function api_v1.masuk_petani(p_kode_struk text, p_hp4 text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_kode text := inti.kode_struk_bersih(p_kode_struk);
  v_petani inti.petani;
  v_token text;
begin
  -- Galat dikembalikan sebagai nilai supaya catatan percobaan gagal tidak ikut dibatalkan.
  if inti.lewat_batas('masuk_petani', 10, 15, v_kode, 5, true) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select p.* into v_petani
    from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id join inti.petani p on p.id = tb.petani_id
   where t.kode_struk = v_kode;
  if not found or v_petani.no_hp is null or p_hp4 !~ '^[0-9]{4}$' or right(v_petani.no_hp, 4) <> p_hp4 then
    perform inti.catat_percobaan('masuk_petani', false, v_kode);
    return jsonb_build_object('galat', case when v_petani.id is not null and v_petani.no_hp is null then 'hp_belum_terdaftar'
                                            else 'data_tidak_cocok' end);
  end if;
  if v_petani.status <> 'aktif' then
    perform inti.catat_percobaan('masuk_petani', false, v_kode);
    return jsonb_build_object('galat', 'data_tidak_cocok');
  end if;
  perform inti.catat_percobaan('masuk_petani', true, v_kode);
  delete from inti.sesi_petani where kedaluwarsa < now();
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into inti.sesi_petani (token_hash, petani_id, kedaluwarsa)
  values (pg_catalog.sha256(convert_to(v_token, 'UTF8')), v_petani.id, now() + interval '30 minutes');
  return jsonb_build_object('token', v_token, 'nama', v_petani.nama, 'kode', v_petani.kode, 'berlaku_menit', 30);
end
$$;

create function inti.petani_dari_token(p_token text) returns uuid
language sql stable set search_path = '' as $$
  select petani_id from inti.sesi_petani
   where token_hash = pg_catalog.sha256(convert_to(coalesce(p_token, ''), 'UTF8')) and kedaluwarsa > now()
$$;

create function api_v1.riwayat_petani(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_petani uuid := inti.petani_dari_token(p_token);
begin
  if v_petani is null then
    raise exception 'sesi_petani_habis' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'transaksi', (select coalesce(jsonb_agg(jsonb_build_object('kode_struk', t.kode_struk, 'waktu', t.waktu_perangkat,
                      'komoditas', t.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram, 'harga_per_kg', t.harga_per_kg,
                      'total', s.total, 'terbayar', s.terbayar, 'dikoreksi', tb.dikoreksi,
                      'status_bayar', inti.label_bayar(s.total, s.terbayar, s.dijadwalkan), 'dibayar_pada', s.dibayar_pada)
                      order by t.waktu_perangkat desc), '[]'::jsonb)
                    from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
                    join inti.status_bayar s on s.transaksi_id = t.id
                   where tb.petani_id = v_petani and t.waktu_perangkat > now() - interval '13 months'),
    'aduan', (select coalesce(jsonb_agg(jsonb_build_object('kode', a.kode, 'jenis', a.jenis, 'status', a.status,
                      'dibuat_pada', a.dibuat_pada) order by a.dibuat_pada desc), '[]'::jsonb)
                from inti.aduan a where a.petani_id = v_petani));
end
$$;

create function api_v1.keluar_petani(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from inti.sesi_petani where token_hash = pg_catalog.sha256(convert_to(coalesce(p_token, ''), 'UTF8'));
$$;

-- ---------------------------------------------------------------------------
-- P4 pengaduan
-- ---------------------------------------------------------------------------
create table inti.aduan (
  id uuid primary key default gen_random_uuid(),
  kode text not null unique check (kode ~ '^AD[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$'),
  kanal text not null check (kanal in ('web', 'sms', 'lisan')),
  jenis text not null check (jenis in ('bayar', 'timbang', 'harga', 'mutu', 'perilaku', 'data', 'lainnya')),
  isi text not null check (length(btrim(isi)) between 10 and 2000),
  transaksi_id uuid references inti.transaksi (id),
  petani_id uuid references inti.petani (id),
  kontak text check (kontak is null or length(kontak) <= 100),
  penanggung_jawab uuid references inti.pengguna (id),
  tenggat date not null,
  status text not null default 'baru' check (status in ('baru', 'ditindaklanjuti', 'selesai')),
  berulang boolean not null default false,
  dicatat_oleh uuid references inti.pengguna (id),           -- null = dikirim petani/publik lewat web
  dibuat_pada timestamptz not null default now(),
  diubah_pada timestamptz not null default now(),
  check (kanal = 'web' or dicatat_oleh is not null)
);
create index on inti.aduan (status, tenggat);
alter table inti.aduan enable row level security;
create trigger aduan_tidak_dihapus before delete on inti.aduan for each row execute function inti.tolak_ubah();

create table inti.aduan_tindak (
  id bigint generated always as identity primary key,
  aduan_id uuid not null references inti.aduan (id),
  oleh uuid not null references inti.pengguna (id),
  status text not null,
  catatan text not null,
  waktu timestamptz not null default now()
);
alter table inti.aduan_tindak enable row level security;
create trigger aduan_tindak_append_only before update or delete on inti.aduan_tindak
  for each row execute function inti.tolak_ubah();

-- Tenggat = tanggal + n hari kerja (Senin–Jumat; libur nasional belum dihitung).
create function inti.tambah_hari_kerja(p_tgl date, p_n int) returns date
language plpgsql immutable set search_path = '' as $$
declare
  d date := p_tgl;
  n int := 0;
begin
  while n < p_n loop
    d := d + 1;
    if extract(isodow from d) < 6 then
      n := n + 1;
    end if;
  end loop;
  return d;
end
$$;

create function inti.kode_aduan() returns text
language plpgsql volatile set search_path = '' as $$
declare
  v text;
begin
  loop
    select 'AD' || string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
      into v from generate_series(1, 6);
    exit when not exists (select 1 from inti.aduan where kode = v);
  end loop;
  return v;
end
$$;

create function inti.buat_aduan(p_kanal text, p_jenis text, p_isi text, p_kode_struk text, p_petani uuid, p_kontak text,
                                p_pencatat uuid) returns inti.aduan
language plpgsql set search_path = '' as $$
declare
  v_trx uuid;
  v_petani uuid := p_petani;
  a inti.aduan;
begin
  if p_jenis not in ('bayar', 'timbang', 'harga', 'mutu', 'perilaku', 'data', 'lainnya') then
    raise exception 'input_tidak_valid:jenis' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_isi, ''))) < 10 then
    raise exception 'input_tidak_valid:isi' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_kode_struk, '')), '') is not null then
    select t.id, tb.petani_id into v_trx, v_petani from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
     where t.kode_struk = inti.kode_struk_bersih(p_kode_struk);
    if v_trx is null then
      raise exception 'input_tidak_valid:kode_struk' using errcode = '22023';
    end if;
  end if;
  insert into inti.aduan (kode, kanal, jenis, isi, transaksi_id, petani_id, kontak, tenggat, dicatat_oleh)
  values (inti.kode_aduan(), p_kanal, p_jenis, left(btrim(p_isi), 2000), v_trx, v_petani,
          nullif(left(btrim(coalesce(p_kontak, '')), 100), ''), inti.tambah_hari_kerja((now() at time zone 'Asia/Jayapura')::date, 3),
          p_pencatat)
  returning * into a;
  return a;
end
$$;

-- Web publik (boleh tanpa nama). Bila petani sedang masuk riwayat (p_token), pengaduan terhubung ke dirinya.
create function api_v1.kirim_aduan(p_jenis text, p_isi text, p_kode_struk text default null, p_kontak text default null,
                                   p_token text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  a inti.aduan;
begin
  if inti.lewat_batas('aduan', 5, 60) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  a := inti.buat_aduan('web', p_jenis, p_isi, p_kode_struk, inti.petani_dari_token(p_token), p_kontak, null);
  perform inti.catat_percobaan('aduan', true);
  return jsonb_build_object('kode', a.kode, 'tenggat', a.tenggat);
end
$$;

create function api_v1.cek_aduan(p_kode text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  a inti.aduan;
begin
  if inti.lewat_batas('cek_aduan', 30, 10) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select * into a from inti.aduan where kode = upper(btrim(coalesce(p_kode, '')));
  perform inti.catat_percobaan('cek_aduan', a.id is not null);
  if a.id is null then
    return jsonb_build_object('ada', false);
  end if;
  return jsonb_build_object('ada', true, 'kode', a.kode, 'jenis', a.jenis, 'status', a.status, 'tenggat', a.tenggat,
    'dibuat_pada', a.dibuat_pada,
    'tindak', (select coalesce(jsonb_agg(jsonb_build_object('status', t.status, 'catatan', t.catatan, 'waktu', t.waktu)
                                         order by t.waktu), '[]'::jsonb)
                 from inti.aduan_tindak t where t.aduan_id = a.id));
end
$$;

-- Pendamping/admin mencatat pengaduan SMS atau lisan.
create function api_v1.catat_aduan(p_kanal text, p_jenis text, p_isi text, p_kode_struk text default null,
                                   p_petani uuid default null, p_kontak text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('aduan.catat');
  a inti.aduan;
begin
  if p_kanal not in ('sms', 'lisan') then
    raise exception 'input_tidak_valid:kanal' using errcode = '22023';
  end if;
  a := inti.buat_aduan(p_kanal, p_jenis, p_isi, p_kode_struk, p_petani, p_kontak, u.id);
  perform inti.catat_audit(u.id, 'catat_aduan', 'aduan', a.kode, null, jsonb_build_object('kanal', p_kanal, 'jenis', p_jenis), null);
  return jsonb_build_object('kode', a.kode, 'tenggat', a.tenggat);
end
$$;

create function api_v1.daftar_aduan(p_status text default null)
returns table (id uuid, kode text, kanal text, jenis text, isi text, kode_struk text, petani text, kontak text,
               penanggung_jawab_id uuid, penanggung_jawab text, tenggat date, lewat_tenggat boolean, status text, berulang boolean,
               dicatat_oleh text, dibuat_pada timestamptz, tindak jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
  v_semua boolean := inti.punya_izin(u.id, 'aduan.kelola', current_setting('nr.kanal', true));
begin
  -- aduan.kelola: semua; aduan.baca_bayar (keuangan): hanya jenis bayar.
  perform inti.wajib_izin(case when v_semua then 'aduan.kelola' else 'aduan.baca_bayar' end);
  return query
    select a.id, a.kode, a.kanal, a.jenis, a.isi, t.kode_struk, p.nama, a.kontak, a.penanggung_jawab, pj.nama, a.tenggat,
           a.status <> 'selesai' and a.tenggat < (now() at time zone 'Asia/Jayapura')::date, a.status, a.berulang, c.nama, a.dibuat_pada,
           (select coalesce(jsonb_agg(jsonb_build_object('status', x.status, 'catatan', x.catatan, 'oleh', o.nama, 'waktu', x.waktu)
                                      order by x.waktu), '[]'::jsonb)
              from inti.aduan_tindak x join inti.pengguna o on o.id = x.oleh where x.aduan_id = a.id)
      from inti.aduan a
      left join inti.transaksi t on t.id = a.transaksi_id
      left join inti.petani p on p.id = a.petani_id
      left join inti.pengguna pj on pj.id = a.penanggung_jawab
      left join inti.pengguna c on c.id = a.dicatat_oleh
     where (v_semua or a.jenis = 'bayar') and (p_status is null or a.status = p_status)
     order by a.status = 'selesai', a.tenggat, a.dibuat_pada;
end
$$;

create function api_v1.tindak_aduan(p_id uuid, p_status text, p_catatan text, p_penanggung_jawab uuid default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('aduan.kelola');
  v_catatan text := inti.wajib_alasan(p_catatan);
  a inti.aduan;
begin
  select * into a from inti.aduan where id = p_id for update;
  if not found then
    raise exception 'input_tidak_valid:aduan' using errcode = '22023';
  end if;
  if p_status not in ('baru', 'ditindaklanjuti', 'selesai') then
    raise exception 'input_tidak_valid:status' using errcode = '22023';
  end if;
  if p_penanggung_jawab is not null and not exists (select 1 from inti.pengguna where id = p_penanggung_jawab and aktif) then
    raise exception 'input_tidak_valid:penanggung_jawab' using errcode = '22023';
  end if;
  update inti.aduan set status = p_status, penanggung_jawab = coalesce(p_penanggung_jawab, penanggung_jawab, u.id), diubah_pada = now()
   where id = a.id;
  insert into inti.aduan_tindak (aduan_id, oleh, status, catatan) values (a.id, u.id, p_status, v_catatan);
  perform inti.catat_audit(u.id, 'tindak_aduan', 'aduan', a.kode, jsonb_build_object('status', a.status),
                           jsonb_build_object('status', p_status), v_catatan);
end
$$;

create function api_v1.tandai_aduan_berulang(p_id uuid, p_berulang boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('aduan.kelola');
  v_kode text;
begin
  update inti.aduan set berulang = p_berulang, diubah_pada = now() where id = p_id returning kode into v_kode;
  if v_kode is null then
    raise exception 'input_tidak_valid:aduan' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'tandai_aduan_berulang', 'aduan', v_kode, null, jsonb_build_object('berulang', p_berulang), null);
end
$$;

-- Calon penanggung jawab: pengguna web berizin aduan.kelola.
create function api_v1.daftar_penanggung_jawab_aduan() returns table (id uuid, nama text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('aduan.kelola');
  return query select g.id, g.nama from inti.pengguna g
                where g.aktif and inti.punya_izin(g.id, 'aduan.kelola', 'web') order by g.nama;
end
$$;

-- Audit per bidang: pendamping juga melihat pengaduan.
create or replace function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan',
                                               'pembayaran', 'fee')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname')
             when 'pendamping' then (p_objek = 'petani' and p_aksi <> 'baca_rekening') or p_objek = 'aduan'
             else false
           end)
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil: verifikasi, masuk/riwayat petani, kirim/cek pengaduan terbuka untuk anon (publik).
-- ---------------------------------------------------------------------------
revoke execute on function inti.ip_peminta(), inti.lewat_batas(text, int, int, text, int, boolean), inti.catat_percobaan(text, boolean, text),
  inti.kode_struk_bersih(text), inti.samarkan_nama(text), inti.petani_dari_token(text), inti.tambah_hari_kerja(date, int),
  inti.kode_aduan(), inti.buat_aduan(text, text, text, text, uuid, text, uuid)
  from public;
revoke execute on function
  api_v1.verifikasi_struk(text), api_v1.masuk_petani(text, text), api_v1.riwayat_petani(text), api_v1.keluar_petani(text),
  api_v1.kirim_aduan(text, text, text, text, text), api_v1.cek_aduan(text), api_v1.catat_aduan(text, text, text, text, uuid, text),
  api_v1.daftar_aduan(text), api_v1.tindak_aduan(uuid, text, text, uuid), api_v1.tandai_aduan_berulang(uuid, boolean),
  api_v1.daftar_penanggung_jawab_aduan()
from public, anon, authenticated, service_role;
grant execute on function
  api_v1.verifikasi_struk(text), api_v1.masuk_petani(text, text), api_v1.riwayat_petani(text), api_v1.keluar_petani(text),
  api_v1.kirim_aduan(text, text, text, text, text), api_v1.cek_aduan(text)
to anon, authenticated;
grant execute on function
  api_v1.catat_aduan(text, text, text, text, uuid, text), api_v1.daftar_aduan(text), api_v1.tindak_aduan(uuid, text, text, uuid),
  api_v1.tandai_aduan_berulang(uuid, boolean), api_v1.daftar_penanggung_jawab_aduan()
to authenticated;

-- ===== migrations\20261217001400_r2_nota_kertas.sql =====
-- Rilis 2, bagian 5 (dokumen v3.2: P11 nota kertas masa transisi; F3 "≥ 98% cocok dengan nota")
--  * Petugas gudang memasukkan nota kertas dari HP/tablet gudang (bisa tanpa sinyal, lewat antrean):
--    nomor nota, tanggal di nota, pengumpul, petani, komoditas, kelas, berat, foto nota (wajib).
--  * Harga mengikuti versi yang berlaku pada TANGGAL DI NOTA (dihitung server). Nomor nota yang sama per
--    pengumpul ditolak — juga bila nomor itu sudah tercatat di transaksi aplikasi (uji paralel), supaya
--    satu pembelian tidak terhitung dua kali.
--  * Disimpan sebagai transaksi sumber 'kertas' (dihitung terpisah); lewat tanggal akhir (parameter
--    akhir_nota_kertas, usulan 17 Nov 2027) input wajib menyertakan nomor pengecualian tertulis manajer.
--  * Uji paralel: pengumpul boleh mengisi nomor nota kertasnya di transaksi aplikasi; gudang mencocokkan
--    tiap hari (cocok / tidak cocok + catatan). Target ≥ 98% cocok.

-- ---------------------------------------------------------------------------
-- Parameter bertipe tanggal
-- ---------------------------------------------------------------------------
alter table inti.parameter drop constraint parameter_tipe_check;
alter table inti.parameter add constraint parameter_tipe_check check (tipe in ('bulat', 'versi', 'tanggal'));

create or replace function api_v1.ubah_parameter(p_kunci text, p_nilai text, p_alasan text, p_no_keputusan text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('parameter.ubah');
  p inti.parameter;
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_nilai text := btrim(coalesce(p_nilai, ''));
begin
  select * into p from inti.parameter where kunci = p_kunci for update;
  if not found then
    raise exception 'input_tidak_valid:kunci' using errcode = '22023';
  end if;
  if p.tipe = 'bulat' then
    if v_nilai !~ '^[0-9]{1,9}$'
       or (p.min_nilai is not null and v_nilai::int < p.min_nilai)
       or (p.maks_nilai is not null and v_nilai::int > p.maks_nilai) then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
    v_nilai := (v_nilai::int)::text;
  elsif p.tipe = 'tanggal' then
    begin
      if v_nilai !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or v_nilai::date::text <> v_nilai then
        v_nilai := null;
      end if;
    exception when others then
      v_nilai := null;
    end;
    if v_nilai is null then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
  elsif v_nilai !~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' then
    raise exception 'input_tidak_valid:nilai' using errcode = '22023';
  end if;
  if p.butuh_keputusan_board and length(btrim(coalesce(p_no_keputusan, ''))) = 0 then
    raise exception 'no_keputusan_wajib' using errcode = '22023';
  end if;
  update inti.parameter
     set nilai = v_nilai, no_keputusan = nullif(btrim(coalesce(p_no_keputusan, '')), ''),
         diubah_oleh = u.id, diubah_pada = now()
   where kunci = p_kunci;
  perform inti.catat_audit(u.id, 'ubah_parameter', 'parameter', p_kunci,
                           jsonb_build_object('nilai', p.nilai, 'no_keputusan', p.no_keputusan),
                           jsonb_build_object('nilai', v_nilai, 'no_keputusan', nullif(btrim(coalesce(p_no_keputusan, '')), '')),
                           v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- Nota kertas
-- ---------------------------------------------------------------------------
create table inti.nota_kertas (
  transaksi_id uuid primary key references inti.transaksi (id),
  tanggal_nota date not null,
  foto bytea not null check (octet_length(foto) <= 400000),
  pengecualian text check (pengecualian is null or length(pengecualian) between 3 and 60),
  dicatat_oleh uuid not null references inti.pengguna (id),
  perangkat_id uuid references inti.perangkat (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now()
);
alter table inti.nota_kertas enable row level security;
create trigger nota_kertas_append_only before update or delete on inti.nota_kertas
  for each row execute function inti.tolak_ubah();

-- Satu nomor nota per pengumpul untuk transaksi kertas (yang aplikasi dicek di proses_nota_kertas).
create unique index transaksi_nota_kertas_unik on inti.transaksi (pengumpul_id, upper(no_nota)) where sumber = 'kertas';
create index on inti.transaksi (pengumpul_id, upper(no_nota)) where no_nota is not null;

create function inti.akhir_nota_kertas() returns date
language sql stable set search_path = '' as $$
  select coalesce((select nilai::date from inti.parameter where kunci = 'akhir_nota_kertas'), date '2027-11-17')
$$;

create function inti.proses_nota_kertas(u inti.pengguna, j jsonb, p_waktu timestamptz, p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid := (j ->> 'id')::uuid;
  v_pengumpul uuid := (j ->> 'pengumpul_id')::uuid;
  v_petani inti.petani;
  v_komoditas text := j ->> 'komoditas';
  v_kelas text := j ->> 'kelas';
  v_berat bigint := (j ->> 'berat_gram')::bigint;
  v_no text := upper(btrim(coalesce(j ->> 'no_nota', '')));
  v_tgl date;
  v_hari_ini date := inti.tanggal_lokal(now(), u.wilayah_id);
  v_harga inti.harga_acuan;
  v_per_kg bigint;
  v_foto bytea;
  v_kecuali text := nullif(btrim(coalesce(j ->> 'pengecualian', '')), '');
  v_tanda text[] := array['nota_kertas'];
  v_zona text := (select zona_waktu from inti.wilayah where id = u.wilayah_id);
begin
  if not exists (select 1 from inti.pengguna g join inti.peran_pengguna pp on pp.pengguna_id = g.id
                  where g.id = v_pengumpul and pp.peran = 'pengumpul' and g.wilayah_id = u.wilayah_id) then
    perform inti.galat('input_tidak_valid:pengumpul');
  end if;
  select * into v_petani from inti.petani where id = (j ->> 'petani_id')::uuid;
  if v_petani.id is null or v_petani.status <> 'aktif' or v_petani.wilayah_id is distinct from u.wilayah_id then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  if v_no !~ '^[A-Z0-9/-]{1,20}$' then
    perform inti.galat('input_tidak_valid:no_nota');
  end if;
  begin
    v_tgl := (j ->> 'tanggal_nota')::date;
  exception when others then
    v_tgl := null;
  end;
  if v_tgl is null or v_tgl > v_hari_ini or v_tgl < v_hari_ini - 90 then
    perform inti.galat('input_tidak_valid:tanggal_nota');
  end if;
  if v_berat is null or v_berat <= 0 or v_berat > (select nilai::int from inti.parameter where kunci = 'batas_berat_kg') * 1000 * 4 then
    perform inti.galat('input_tidak_valid:berat');
  end if;
  if not inti.cek_kelas(v_kelas) then
    perform inti.galat('input_tidak_valid:kelas');
  end if;
  begin
    v_foto := decode(nullif(j ->> 'foto_base64', ''), 'base64');
  exception when others then
    v_foto := null;
  end;
  if v_foto is null or octet_length(v_foto) > 400000 then
    perform inti.galat('input_tidak_valid:foto');
  end if;
  if v_hari_ini > inti.akhir_nota_kertas() then
    if v_kecuali is null or length(v_kecuali) < 3 then
      perform inti.galat('nota_kertas_ditutup');
    end if;
    v_tanda := array_append(v_tanda, 'pengecualian');
  end if;
  if exists (select 1 from inti.transaksi where pengumpul_id = v_pengumpul and upper(no_nota) = v_no) then
    perform inti.galat('nota_ganda');
  end if;
  v_harga := inti.harga_pada(v_komoditas, u.wilayah_id, v_tgl);
  if v_harga.id is null then
    perform inti.galat('harga_tidak_ada_pada_tanggal');
  end if;
  v_per_kg := inti.harga_kelas(v_harga, v_kelas);
  -- Waktu transaksi = tanggal di nota pukul 12.00 waktu setempat (laporan per tanggal tetap benar).
  insert into inti.transaksi (id, kode_struk, pengumpul_id, perangkat_id, wilayah_id, petani_id, komoditas, kelas, alasan_mutu,
                              berat_gram, harga_id, harga_per_kg, total, sumber, no_nota, tanda, waktu_perangkat)
  values (v_id, j ->> 'kode_struk', v_pengumpul, p_perangkat, u.wilayah_id, v_petani.id, v_komoditas, v_kelas, '{}',
          v_berat, v_harga.id, v_per_kg, (v_berat * v_per_kg + 500) / 1000, 'kertas', v_no, v_tanda,
          (v_tgl + time '12:00') at time zone coalesce(v_zona, 'Asia/Jayapura'));
  insert into inti.nota_kertas (transaksi_id, tanggal_nota, foto, pengecualian, dicatat_oleh, perangkat_id, waktu_perangkat)
  values (v_id, v_tgl, v_foto, left(v_kecuali, 60), u.id, p_perangkat, p_waktu);
  perform inti.catat_audit(u.id, 'input_nota_kertas', 'transaksi', v_id::text, null,
                           jsonb_build_object('no_nota', v_no, 'tanggal_nota', v_tgl, 'pengumpul_id', v_pengumpul,
                                              'berat_gram', v_berat, 'kelas', v_kelas, 'pengecualian', v_kecuali), null);
  return jsonb_build_object('harga_per_kg', v_per_kg, 'total', (v_berat * v_per_kg + 500) / 1000, 'harga_versi', v_harga.versi);
end
$$;

-- ---------------------------------------------------------------------------
-- Pencocokan harian aplikasi vs nota (uji paralel)
-- ---------------------------------------------------------------------------
create table inti.cocok_nota (
  transaksi_id uuid primary key references inti.transaksi (id),
  cocok boolean not null,
  catatan text check (catatan is null or length(catatan) <= 200),
  oleh uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now(),
  check (cocok or length(btrim(coalesce(catatan, ''))) >= 3)
);
alter table inti.cocok_nota enable row level security;
create trigger cocok_nota_append_only before update or delete on inti.cocok_nota
  for each row execute function inti.tolak_ubah();

create function inti.proses_cocok_nota(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_trx uuid := (j ->> 'transaksi_id')::uuid;
begin
  if not exists (select 1 from inti.transaksi where id = v_trx and wilayah_id = u.wilayah_id and sumber = 'aplikasi'
                                               and no_nota is not null) then
    perform inti.galat('input_tidak_valid:transaksi');
  end if;
  if not (j ? 'cocok') or jsonb_typeof(j -> 'cocok') <> 'boolean' then
    perform inti.galat('input_tidak_valid:cocok');
  end if;
  if not (j ->> 'cocok')::boolean and length(btrim(coalesce(j ->> 'catatan', ''))) < 3 then
    perform inti.galat('input_tidak_valid:catatan');
  end if;
  -- Sudah dicocokkan (mis. dari HP gudang lain) = abaikan; hasil pertama yang berlaku.
  insert into inti.cocok_nota (transaksi_id, cocok, catatan, oleh, waktu_perangkat)
  values (v_trx, (j ->> 'cocok')::boolean, nullif(left(btrim(coalesce(j ->> 'catatan', '')), 200), ''), u.id, p_waktu)
  on conflict (transaksi_id) do nothing;
  return '{}'::jsonb;
end
$$;

-- ---------------------------------------------------------------------------
-- Antrean: jenis baru
-- ---------------------------------------------------------------------------
create or replace function inti.izin_jenis_antrean(p_jenis text) returns text
language sql immutable set search_path = '' as $$
  select case p_jenis
    when 'petani_daftar' then 'petani.daftar'
    when 'petani_ubah_kontak' then 'petani.ubah_kontak'
    when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
    when 'transaksi' then 'transaksi.catat'
    when 'cetak_struk' then 'transaksi.catat'
    when 'slip' then 'transaksi.catat'
    when 'koreksi_ajukan' then 'koreksi.ajukan'
    when 'koreksi_tarik' then 'koreksi.ajukan'
    when 'penerimaan' then 'stok.kelola'
    when 'mutasi_keluar' then 'stok.kelola'
    when 'opname' then 'opname.kelola'
    when 'serah_tunai' then 'bayar.serah_tunai'
    when 'nota_kertas' then 'nota_kertas.input'
    when 'cocok_nota' then 'nota_kertas.input'
  end
$$;

create or replace function inti.proses_item_antrean(u inti.pengguna, p_jenis text, p_isi jsonb, p_id uuid, p_waktu timestamptz,
                                                    p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
begin
  return case p_jenis
    when 'petani_daftar' then inti.proses_petani_daftar(u, p_isi, p_waktu)
    when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, p_isi)
    when 'petani_ajukan' then inti.proses_petani_ajukan(u, p_isi)
    when 'transaksi' then inti.proses_transaksi(u, p_isi, p_waktu, p_perangkat)
    when 'cetak_struk' then inti.proses_cetak_struk(u, p_isi, p_waktu)
    when 'slip' then inti.proses_slip(u, p_isi, p_id, p_waktu)
    when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, p_isi, p_waktu)
    when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, p_isi)
    when 'penerimaan' then inti.proses_penerimaan(u, p_isi, p_waktu)
    when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, p_isi, p_waktu)
    when 'opname' then inti.proses_opname(u, p_isi, p_waktu)
    when 'serah_tunai' then inti.proses_serah_tunai(u, p_isi, p_waktu)
    when 'nota_kertas' then inti.proses_nota_kertas(u, p_isi, p_waktu, p_perangkat)
    when 'cocok_nota' then inti.proses_cocok_nota(u, p_isi, p_waktu)
  end;
end
$$;

-- ---------------------------------------------------------------------------
-- Data HP gudang: daftar pengumpul, nota kertas terakhir, transaksi aplikasi yang perlu dicocokkan
-- ---------------------------------------------------------------------------
create function inti.data_nota_gudang(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'akhir_nota_kertas', inti.akhir_nota_kertas(),
    'pengumpul_wilayah', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nama', g.nama) order by g.nama), '[]'::jsonb)
                            from inti.pengguna g
                           where g.aktif and g.wilayah_id = u.wilayah_id
                             and exists (select 1 from inti.peran_pengguna pp where pp.pengguna_id = g.id and pp.peran = 'pengumpul')),
    'nota_kertas', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kode_struk', t.kode_struk, 'no_nota', t.no_nota,
                        'tanggal_nota', n.tanggal_nota, 'pengumpul_id', t.pengumpul_id,
                        'pengumpul', (select nama from inti.pengguna where id = t.pengumpul_id),
                        'petani', (select nama from inti.petani where id = t.petani_id),
                        'komoditas', t.komoditas, 'kelas', t.kelas, 'berat_gram', t.berat_gram, 'harga_per_kg', t.harga_per_kg,
                        'total', t.total, 'pengecualian', n.pengecualian) order by n.waktu_server desc), '[]'::jsonb)
                      from inti.nota_kertas n join inti.transaksi t on t.id = n.transaksi_id
                     where t.wilayah_id = u.wilayah_id and n.waktu_server > now() - interval '60 days'),
    'nota_dipakai', (select coalesce(jsonb_agg(jsonb_build_array(t.pengumpul_id, upper(t.no_nota))), '[]'::jsonb)
                       from inti.transaksi t
                      where t.wilayah_id = u.wilayah_id and t.no_nota is not null and t.waktu_perangkat > now() - interval '180 days'),
    'perlu_cocok', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kode_struk', t.kode_struk, 'no_nota', t.no_nota,
                        'pengumpul', (select nama from inti.pengguna where id = t.pengumpul_id),
                        'petani', (select nama from inti.petani where id = tb.petani_id),
                        'komoditas', t.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                        'waktu_perangkat', t.waktu_perangkat) order by t.waktu_perangkat), '[]'::jsonb)
                      from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
                     where t.wilayah_id = u.wilayah_id and t.sumber = 'aplikasi' and t.no_nota is not null
                       and t.waktu_perangkat > now() - interval '30 days'
                       and not exists (select 1 from inti.cocok_nota c where c.transaksi_id = t.id)))
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'transaksi.catat') then inti.data_slip_pengumpul(u)
                 else jsonb_build_object('slip', '[]'::jsonb, 'ringkasan_bulanan', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'nota_kertas.input') then inti.data_nota_gudang(u)
                 else jsonb_build_object('akhir_nota_kertas', inti.akhir_nota_kertas(), 'pengumpul_wilayah', '[]'::jsonb,
                                         'nota_kertas', '[]'::jsonb, 'nota_dipakai', '[]'::jsonb, 'perlu_cocok', '[]'::jsonb) end;
end
$$;

-- ---------------------------------------------------------------------------
-- Web: dasbor memisahkan aplikasi vs kertas; foto nota
-- ---------------------------------------------------------------------------
create function api_v1.ringkasan_nota(p_hari int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_dari timestamptz := now() - make_interval(days => least(greatest(coalesce(p_hari, 30), 1), 366));
begin
  perform inti.wajib_izin('dasbor.baca');
  return jsonb_build_object(
    'akhir_nota_kertas', inti.akhir_nota_kertas(),
    'per_sumber', (select coalesce(jsonb_agg(jsonb_build_object('sumber', x.sumber, 'transaksi', x.n, 'berat_gram', x.g, 'nilai', x.v)
                                             order by x.sumber), '[]'::jsonb)
                     from (select tb.sumber, count(*) n, sum(tb.berat_gram) g,
                                  sum(inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas)) v
                             from inti.transaksi_berlaku tb where tb.waktu_perangkat > v_dari group by 1) x),
    'pengecualian', (select count(*) from inti.nota_kertas n where n.waktu_server > v_dari and n.pengecualian is not null),
    'dicocokkan', (select count(*) from inti.cocok_nota c where c.waktu_server > v_dari),
    'cocok', (select count(*) from inti.cocok_nota c where c.waktu_server > v_dari and c.cocok),
    'persen_cocok', (select case when count(*) = 0 then null else round(100.0 * count(*) filter (where c.cocok) / count(*), 1) end
                       from inti.cocok_nota c where c.waktu_server > v_dari),
    'belum_dicocokkan', (select count(*) from inti.transaksi t
                          where t.sumber = 'aplikasi' and t.no_nota is not null and t.waktu_perangkat > v_dari
                            and not exists (select 1 from inti.cocok_nota c where c.transaksi_id = t.id)),
    'tidak_cocok', (select coalesce(jsonb_agg(jsonb_build_object('kode_struk', t.kode_struk, 'no_nota', t.no_nota,
                        'pengumpul', g.nama, 'catatan', c.catatan, 'waktu', c.waktu_server) order by c.waktu_server desc), '[]'::jsonb)
                      from inti.cocok_nota c join inti.transaksi t on t.id = c.transaksi_id join inti.pengguna g on g.id = t.pengumpul_id
                     where not c.cocok and c.waktu_server > v_dari));
end
$$;

create function api_v1.foto_nota(p_transaksi uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('transaksi.baca_semua');
  return (select encode(foto, 'base64') from inti.nota_kertas where transaksi_id = p_transaksi);
end
$$;

-- Daftar transaksi web: tambah nomor nota (jenis kembalian berubah -> buat ulang).
drop function api_v1.daftar_transaksi(date, date, smallint);
create function api_v1.daftar_transaksi(p_dari date default null, p_sampai date default null, p_wilayah smallint default null)
returns table (id uuid, kode_struk text, waktu timestamptz, waktu_server timestamptz, wilayah_id smallint, pengumpul text,
               petani text, petani_kode text, komoditas text, kelas text, berat_gram bigint, harga_per_kg bigint,
               total bigint, dikoreksi boolean, diterima_gudang boolean, tanda text[], sumber text, no_nota text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('transaksi.baca_semua');
  return query
    select tb.id, tb.kode_struk, tb.waktu_perangkat, tb.waktu_server, tb.wilayah_id, g.nama, p.nama, p.kode,
           tb.komoditas, tb.kelas, tb.berat_gram, inti.harga_kelas(h, tb.kelas),
           inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas), tb.dikoreksi,
           exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id), tb.tanda, tb.sumber, t.no_nota
      from inti.transaksi_berlaku tb
      join inti.transaksi t on t.id = tb.id
      join inti.pengguna g on g.id = tb.pengumpul_id
      join inti.petani p on p.id = tb.petani_id
      join inti.harga_acuan h on h.id = tb.harga_id
     where (p_dari is null or tb.waktu_perangkat >= p_dari)
       and (p_sampai is null or tb.waktu_perangkat < p_sampai + 1)
       and (p_wilayah is null or tb.wilayah_id = p_wilayah)
     order by tb.waktu_perangkat desc
     limit 5000;
end
$$;
revoke execute on function api_v1.daftar_transaksi(date, date, smallint) from public, anon, authenticated, service_role;
grant execute on function api_v1.daftar_transaksi(date, date, smallint) to authenticated;

revoke execute on function inti.akhir_nota_kertas(), inti.proses_nota_kertas(inti.pengguna, jsonb, timestamptz, uuid),
  inti.proses_cocok_nota(inti.pengguna, jsonb, timestamptz), inti.data_nota_gudang(inti.pengguna)
  from public;
revoke execute on function api_v1.ringkasan_nota(int), api_v1.foto_nota(uuid) from public, anon, authenticated, service_role;
grant execute on function api_v1.ringkasan_nota(int), api_v1.foto_nota(uuid) to authenticated;

-- ===== migrations\20261217001500_data_acuan_nota.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('bayar.serah_tunai'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false),
  ('akhir_nota_kertas', '2027-11-17', 'tanggal', null, null, 'Tanggal terakhir nota kertas diterima tanpa pengecualian tertulis manajer', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261217001600_r2_ekspor_csv.sql =====
-- Rilis 2, bagian 6 (dokumen v3.2: P17 "Ekspor CSV di semua daftar"; Bagian 6 "CSV hanya untuk peran yang berhak;
-- setiap unduhan tercatat"; N10 ekspor format terbuka untuk petani, transaksi, stok, pembayaran, pengaduan, audit).
--  * Web membuat CSV dari daftar yang SUDAH ia tampilkan (data tersamar tetap tersamar; rekening lengkap hanya lewat
--    ekspor_daftar_bayar keuangan). Sebelum berkas diunduh, web wajib memanggil catat_ekspor: server memeriksa izin
--    daftar itu (sama dengan izin membaca daftarnya) dan mencatat unduhan di jejak audit. Bila ditolak, tidak ada unduhan.
--  * Baris audit memakai objek bidang daftar itu, sehingga aturan "audit per bidang" yang sudah ada ikut berlaku
--    (mis. keuangan melihat ekspor transaksi & pembayaran, pengurus melihat ekspor pengguna/perangkat).

create function inti.izin_ekspor(p_daftar text) returns table (izin text[], objek text)
language sql immutable set search_path = '' as $$
  select x.izin, x.objek from (values
    ('petani',             array['petani.baca_semua'],                  'petani'),
    ('transaksi',          array['transaksi.baca_semua'],               'transaksi'),
    ('stok',               array['stok.baca'],                          'mutasi_stok'),
    ('mutasi_stok',        array['stok.baca'],                          'mutasi_stok'),
    ('opname',             array['stok.baca'],                          'opname'),
    ('tagihan',            array['bayar.kelola'],                       'pembayaran'),
    ('pembayaran',         array['bayar.kelola'],                       'pembayaran'),
    ('hasil_impor_mutasi', array['bayar.kelola'],                       'pembayaran'),
    ('fee',                array['fee.kelola'],                         'fee'),
    ('rinci_fee',          array['fee.kelola'],                         'fee'),
    ('harga',              array['harga.baca'],                         'harga_acuan'),
    ('aduan',              array['aduan.kelola', 'aduan.baca_bayar'],   'aduan'),
    ('audit',              array['audit.baca'],                         'audit'),
    ('pengguna',           array['pengguna.kelola'],                    'pengguna'),
    ('monitor_sinkron',    array['perangkat.kelola'],                   'perangkat'),
    ('kiriman_ditolak',    array['perangkat.kelola'],                   'perangkat')
  ) as x (daftar, izin, objek)
  where x.daftar = p_daftar
$$;

create function api_v1.catat_ekspor(p_daftar text, p_baris int) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
  v_izin text[];
  v_objek text;
  v_pakai text;
begin
  select e.izin, e.objek into v_izin, v_objek from inti.izin_ekspor(p_daftar) e;
  if v_objek is null then
    perform inti.galat('input_tidak_valid:daftar');
  end if;
  if p_baris is null or p_baris < 0 or p_baris > 100000 then
    perform inti.galat('input_tidak_valid:baris');
  end if;
  select i into v_pakai from unnest(v_izin) i
   where inti.punya_izin(u.id, i, current_setting('nr.kanal', true)) limit 1;
  -- Tanpa izin: wajib_izin menolak dengan izin_ditolak:<izin pertama>.
  perform inti.wajib_izin(coalesce(v_pakai, v_izin[1]));
  perform inti.catat_audit(u.id, 'ekspor_csv', v_objek, p_daftar, null, jsonb_build_object('baris', p_baris), null);
end
$$;

revoke execute on function inti.izin_ekspor(text) from public;
revoke execute on function api_v1.catat_ekspor(text, int) from public, anon, authenticated, service_role;
grant execute on function api_v1.catat_ekspor(text, int) to authenticated;

-- ===== migrations\20261218001700_data_acuan_r3.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('petani.tarik_persetujuan'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('grading.cek'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('bayar.serah_tunai'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false),
  ('akhir_nota_kertas', '2027-11-17', 'tanggal', null, null, 'Tanggal terakhir nota kertas diterima tanpa pengecualian tertulis manajer', false),
  ('retensi_kontak_bulan', '24', 'bulat', 12, 120, 'Bulan tanpa transaksi sebelum kontak & rekening petani disamarkan', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261218001800_r3_celah_r12.sql =====
-- Rilis 3, langkah 1: menutup celah Rilis 1–2 terhadap dokumen v3.3 sebelum fitur Rilis 3.
--  (a) Tarik persetujuan data petani lewat pendamping (Bagian 5 Privasi): kontak & rekening dihapus, status arsip,
--      riwayat transaksi tetap untuk audit. Tidak bisa dibuka lagi tanpa persetujuan baru (daftar ulang).
--  (b) Arsip & pemulihan (Bagian 6.3): admin mengarsipkan / membuka arsip dengan alasan; gabung petani bisa
--      dipulihkan dalam 30 hari.
--  (c) Perangkat cadangan 10% (Bagian 11): inventaris HP cadangan per wilayah.
--  (d) Kesesuaian grading ≥ 90% (F7, Gate 3): petugas mutu memeriksa ulang kelas sampel karung di gudang
--      (kode struk), hasilnya per pengumpul; < 90% ditandai untuk pelatihan ulang. Pemeriksaan "buta": HP mutu
--      tidak menampilkan kelas awal supaya tidak bias; alasan wajib untuk kelas B/C (sama dengan aturan transaksi).
--  (e) Retensi (Bagian 5): kontak & rekening petani tanpa transaksi selama parameter retensi_kontak_bulan
--      (usulan 24) disamarkan; admin melihat pratinjau lalu menjalankan dengan alasan.
--  (f) HP petani tersamar juga di daftar petani web (Bagian 6.3 "Rekening & HP tersamar di semua layar").

alter table inti.petani add column digabung_pada timestamptz;
alter table inti.petani add column disamarkan_pada timestamptz;
update inti.petani p
   set digabung_pada = (select max(a.waktu) from inti.audit a where a.aksi = 'gabung_petani' and a.objek_id = p.id::text)
 where p.digabung_ke is not null;

-- '+6281234567890' -> '+62812*****890'
create function inti.samarkan_hp(p text) returns text
language sql immutable set search_path = '' as $$
  select case when p is null then null
              when length(p) <= 8 then repeat('*', length(p))
              else left(p, 6) || repeat('*', length(p) - 9) || right(p, 3) end
$$;

create or replace function api_v1.daftar_petani(p_cari text default null, p_hanya_ganda boolean default false)
returns table (id uuid, kode text, nama text, desa text, wilayah_id smallint, no_hp text, pengumpul text,
               status text, kemungkinan_ganda boolean, digabung_ke uuid, jumlah_transaksi bigint,
               luas_ha numeric, dibuat_pada timestamptz, persetujuan_cara text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('petani.baca_semua');
  return query
    select p.id, p.kode, p.nama, p.desa, p.wilayah_id, inti.samarkan_hp(p.no_hp), g.nama, p.status, p.kemungkinan_ganda,
           p.digabung_ke,
           (select count(*) from inti.transaksi t where t.petani_id = p.id),
           (select sum(l.luas_ha) from inti.lahan l where l.petani_id = p.id), p.dibuat_pada, p.persetujuan_cara
      from inti.petani p left join inti.pengguna g on g.id = p.pengumpul_pj
     where (p_cari is null or p.nama ilike '%' || p_cari || '%' or p.kode ilike '%' || p_cari || '%'
            or p.desa ilike '%' || p_cari || '%')
       and (not coalesce(p_hanya_ganda, false) or (p.kemungkinan_ganda and p.status = 'aktif'))
     order by p.wilayah_id, p.nama
     limit 2000;
end
$$;

-- Status lengkap untuk layar admin: kenapa arsip, kapan gabung (batas pulih), persetujuan ditarik, disamarkan.
create function api_v1.status_petani(p_petani uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  p inti.petani;
begin
  perform inti.wajib_izin('petani.baca_semua');
  select * into p from inti.petani where id = p_petani;
  if p.id is null then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  return jsonb_build_object(
    'status', p.status, 'digabung_ke', p.digabung_ke,
    'digabung_ke_kode', (select kode from inti.petani where id = p.digabung_ke),
    'digabung_pada', p.digabung_pada,
    'bisa_pulih_sampai', case when p.digabung_pada is not null then p.digabung_pada + interval '30 days' end,
    'ditarik_pada', p.ditarik_pada, 'disamarkan_pada', p.disamarkan_pada,
    'persetujuan_pada', p.persetujuan_pada, 'persetujuan_cara', p.persetujuan_cara);
end
$$;

-- ---------------------------------------------------------------------------
-- (a) Tarik persetujuan
-- ---------------------------------------------------------------------------
create function inti.wilayah_boleh(u inti.pengguna, p_wilayah smallint) returns boolean
language sql stable set search_path = '' as $$
  -- Pengguna web tanpa wilayah (admin) = semua wilayah; pendamping hanya wilayahnya.
  select u.wilayah_id is null or u.wilayah_id = p_wilayah
$$;

create function api_v1.cari_petani_persetujuan(p_kode text)
returns table (id uuid, kode text, nama text, desa text, status text, persetujuan_pada timestamptz,
               persetujuan_cara text, ditarik_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.tarik_persetujuan');
begin
  return query
    select p.id, p.kode, p.nama, p.desa, p.status, p.persetujuan_pada, p.persetujuan_cara, p.ditarik_pada
      from inti.petani p
     where upper(p.kode) = upper(btrim(coalesce(p_kode, ''))) and inti.wilayah_boleh(u, p.wilayah_id);
end
$$;

create function api_v1.tarik_persetujuan_petani(p_petani uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.tarik_persetujuan');
  v_alasan text := inti.wajib_alasan(p_alasan);
  p inti.petani;
begin
  select * into p from inti.petani where id = p_petani for update;
  if p.id is null or not inti.wilayah_boleh(u, p.wilayah_id) then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  if p.ditarik_pada is not null then
    perform inti.galat('persetujuan_sudah_ditarik');
  end if;
  update inti.petani
     set ditarik_pada = now(), no_hp = null, rekening_bank = null, rekening_no = null, rekening_nama = null,
         status = 'arsip', kemungkinan_ganda = false, diubah_pada = now()
   where id = p.id;
  -- Pengajuan ubah nama/rekening yang masih menunggu ikut gugur (bisa berisi data pribadi baru).
  update inti.pengajuan_petani
     set status = 'ditolak', alasan_keputusan = 'persetujuan data ditarik', penyetuju = u.id, diputuskan_pada = now()
   where petani_id = p.id and status = 'menunggu';
  -- Audit tanpa menyalin kontak/rekening (supaya penarikan tidak meninggalkan salinan data pribadi).
  perform inti.catat_audit(u.id, 'tarik_persetujuan', 'petani', p.id::text,
                           jsonb_build_object('status', p.status, 'ada_hp', p.no_hp is not null, 'ada_rekening', p.rekening_no is not null),
                           jsonb_build_object('status', 'arsip'), v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- (b) Arsip, buka arsip, pulihkan gabung (30 hari)
-- ---------------------------------------------------------------------------
create or replace function api_v1.gabung_petani(p_utama uuid, p_duplikat uuid, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if p_utama = p_duplikat or not exists (select 1 from inti.petani where id = p_utama and status = 'aktif')
     or not exists (select 1 from inti.petani where id = p_duplikat and status = 'aktif') then
    raise exception 'input_tidak_valid:petani' using errcode = '22023';
  end if;
  update inti.petani set status = 'arsip', digabung_ke = p_utama, digabung_pada = now(), diubah_pada = now()
   where id = p_duplikat;
  update inti.petani set kemungkinan_ganda = false, diubah_pada = now() where id = p_utama;
  perform inti.catat_audit(u.id, 'gabung_petani', 'petani', p_duplikat::text, null,
                           jsonb_build_object('digabung_ke', p_utama), v_alasan);
end
$$;

create function api_v1.arsipkan_petani(p_petani uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  update inti.petani set status = 'arsip', kemungkinan_ganda = false, diubah_pada = now()
   where id = p_petani and status = 'aktif';
  if not found then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  perform inti.catat_audit(u.id, 'arsipkan_petani', 'petani', p_petani::text, jsonb_build_object('status', 'aktif'),
                           jsonb_build_object('status', 'arsip'), v_alasan);
end
$$;

create function api_v1.buka_arsip_petani(p_petani uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  p inti.petani;
begin
  select * into p from inti.petani where id = p_petani for update;
  if p.id is null or p.status <> 'arsip' then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  if p.ditarik_pada is not null then
    perform inti.galat('persetujuan_ditarik');      -- perlu persetujuan baru: daftarkan ulang
  end if;
  if p.digabung_ke is not null then
    perform inti.galat('pakai_pulihkan_gabung');
  end if;
  update inti.petani set status = 'aktif', diubah_pada = now() where id = p.id;
  perform inti.catat_audit(u.id, 'buka_arsip_petani', 'petani', p.id::text, jsonb_build_object('status', 'arsip'),
                           jsonb_build_object('status', 'aktif'), v_alasan);
end
$$;

create function api_v1.pulihkan_gabung_petani(p_duplikat uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  p inti.petani;
begin
  select * into p from inti.petani where id = p_duplikat for update;
  if p.id is null or p.digabung_ke is null then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  if p.digabung_pada is null or p.digabung_pada < now() - interval '30 days' then
    perform inti.galat('lewat_30_hari');
  end if;
  update inti.petani set status = 'aktif', digabung_ke = null, digabung_pada = null, diubah_pada = now() where id = p.id;
  perform inti.catat_audit(u.id, 'pulihkan_gabung_petani', 'petani', p.id::text,
                           jsonb_build_object('digabung_ke', p.digabung_ke), jsonb_build_object('status', 'aktif'), v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- (e) Retensi kontak
-- ---------------------------------------------------------------------------
create function inti.petani_lewat_retensi() returns setof uuid
language sql stable set search_path = '' as $$
  select p.id from inti.petani p
   where p.disamarkan_pada is null
     and (p.no_hp is not null or p.rekening_no is not null or p.rekening_bank is not null or p.rekening_nama is not null)
     and greatest(p.dibuat_pada, coalesce((select max(t.waktu_server) from inti.transaksi t where t.petani_id = p.id), p.dibuat_pada))
         < now() - make_interval(months => coalesce((select nilai::int from inti.parameter where kunci = 'retensi_kontak_bulan'), 24))
$$;

create function api_v1.pratinjau_retensi() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('petani.kelola');
  return jsonb_build_object(
    'bulan', coalesce((select nilai::int from inti.parameter where kunci = 'retensi_kontak_bulan'), 24),
    'jumlah', (select count(*) from inti.petani_lewat_retensi()),
    'sudah_disamarkan', (select count(*) from inti.petani where disamarkan_pada is not null));
end
$$;

create function api_v1.jalankan_retensi(p_alasan text) returns int
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('petani.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_n int;
begin
  update inti.petani
     set no_hp = null, rekening_bank = null, rekening_no = null, rekening_nama = null, disamarkan_pada = now(), diubah_pada = now()
   where id in (select inti.petani_lewat_retensi());
  get diagnostics v_n = row_count;
  perform inti.catat_audit(u.id, 'retensi_kontak', 'petani', null, null, jsonb_build_object('jumlah', v_n), v_alasan);
  return v_n;
end
$$;

-- ---------------------------------------------------------------------------
-- (c) Perangkat cadangan
-- ---------------------------------------------------------------------------
create table inti.perangkat_cadangan (
  id uuid primary key default gen_random_uuid(),
  label text not null unique check (label ~ '^[A-Za-z0-9 ./-]{2,30}$'),
  model text check (model is null or length(model) <= 60),
  wilayah_id smallint references inti.wilayah (id),
  status text not null check (status in ('siap', 'dipakai', 'rusak', 'hilang')),
  catatan text check (catatan is null or length(catatan) <= 200),
  diubah_oleh uuid not null references inti.pengguna (id),
  diubah_pada timestamptz not null default now()
);
alter table inti.perangkat_cadangan enable row level security;

create function api_v1.daftar_perangkat_cadangan() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_aktif int;
begin
  perform inti.wajib_izin('perangkat.kelola');
  -- Dasar 10%: HP lapangan yang aktif.
  v_aktif := (select count(*) from inti.perangkat where status = 'aktif');
  return jsonb_build_object(
    'perangkat_aktif', v_aktif,
    'target', ceil(v_aktif * 0.10)::int,
    'siap', (select count(*) from inti.perangkat_cadangan where status = 'siap'),
    'daftar', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'label', c.label, 'model', c.model,
                       'wilayah_id', c.wilayah_id, 'status', c.status, 'catatan', c.catatan,
                       'diubah_oleh', g.nama, 'diubah_pada', c.diubah_pada) order by c.label), '[]'::jsonb)
                 from inti.perangkat_cadangan c join inti.pengguna g on g.id = c.diubah_oleh));
end
$$;

create function api_v1.simpan_perangkat_cadangan(p_id uuid, p_label text, p_model text, p_wilayah smallint, p_status text,
                                                 p_catatan text, p_alasan text) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('perangkat.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_lama inti.perangkat_cadangan;
  v_id uuid;
begin
  if coalesce(p_status, '') not in ('siap', 'dipakai', 'rusak', 'hilang') then
    perform inti.galat('input_tidak_valid:status');
  end if;
  if btrim(coalesce(p_label, '')) !~ '^[A-Za-z0-9 ./-]{2,30}$' then
    perform inti.galat('input_tidak_valid:label');
  end if;
  if p_wilayah is not null and not exists (select 1 from inti.wilayah where id = p_wilayah) then
    perform inti.galat('input_tidak_valid:wilayah');
  end if;
  if p_id is null then
    if exists (select 1 from inti.perangkat_cadangan where label = btrim(p_label)) then
      perform inti.galat('input_tidak_valid:label_ganda');
    end if;
    insert into inti.perangkat_cadangan (label, model, wilayah_id, status, catatan, diubah_oleh)
    values (btrim(p_label), nullif(btrim(coalesce(p_model, '')), ''), p_wilayah, p_status,
            nullif(btrim(coalesce(p_catatan, '')), ''), u.id)
    returning id into v_id;
  else
    select * into v_lama from inti.perangkat_cadangan where id = p_id for update;
    if v_lama.id is null then
      perform inti.galat('input_tidak_valid:perangkat');
    end if;
    if exists (select 1 from inti.perangkat_cadangan where label = btrim(p_label) and id <> p_id) then
      perform inti.galat('input_tidak_valid:label_ganda');
    end if;
    update inti.perangkat_cadangan
       set label = btrim(p_label), model = nullif(btrim(coalesce(p_model, '')), ''), wilayah_id = p_wilayah, status = p_status,
           catatan = nullif(btrim(coalesce(p_catatan, '')), ''), diubah_oleh = u.id, diubah_pada = now()
     where id = p_id;
    v_id := p_id;
  end if;
  perform inti.catat_audit(u.id, 'simpan_perangkat_cadangan', 'perangkat', v_id::text,
                           case when v_lama.id is null then null
                                else jsonb_build_object('label', v_lama.label, 'status', v_lama.status, 'wilayah_id', v_lama.wilayah_id) end,
                           jsonb_build_object('label', btrim(p_label), 'status', p_status, 'wilayah_id', p_wilayah), v_alasan);
  return v_id;
end
$$;

-- ---------------------------------------------------------------------------
-- (d) Cek grading oleh petugas mutu (lewat antrean HP, bisa tanpa sinyal)
-- ---------------------------------------------------------------------------
create table inti.cek_grading (
  id uuid primary key,
  transaksi_id uuid not null unique references inti.transaksi (id),   -- satu cek per transaksi
  kelas_awal text not null check (inti.cek_kelas(kelas_awal)),
  kelas_cek text not null check (inti.cek_kelas(kelas_cek)),
  cocok boolean not null,
  alasan text[] not null default '{}' check (inti.cek_alasan_mutu(alasan)),
  oleh uuid not null references inti.pengguna (id),
  perangkat_id uuid references inti.perangkat (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now(),
  check (cocok = (kelas_awal = kelas_cek)),
  check ((kelas_cek = 'A') = (cardinality(alasan) = 0))
);
alter table inti.cek_grading enable row level security;
create trigger cek_grading_append_only before update or delete on inti.cek_grading
  for each row execute function inti.tolak_ubah();

create function inti.proses_cek_grading(u inti.pengguna, j jsonb, p_waktu timestamptz, p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_kode text := inti.kode_struk_bersih(j ->> 'kode_struk');
  v_trx uuid;
  v_kelas_awal text;
  v_kelas text := j ->> 'kelas';
  v_alasan text[] := coalesce((select array_agg(x) from jsonb_array_elements_text(coalesce(j -> 'alasan', '[]')) x), '{}');
begin
  select tb.id, tb.kelas into v_trx, v_kelas_awal
    from inti.transaksi_berlaku tb where tb.kode_struk = v_kode and tb.wilayah_id = u.wilayah_id;
  if v_trx is null then
    perform inti.galat('input_tidak_valid:kode_struk');
  end if;
  if not inti.cek_kelas(v_kelas) then
    perform inti.galat('input_tidak_valid:kelas');
  end if;
  if not inti.cek_alasan_mutu(v_alasan) or (v_kelas = 'A') <> (cardinality(v_alasan) = 0) then
    perform inti.galat('input_tidak_valid:alasan_mutu');
  end if;
  if exists (select 1 from inti.cek_grading where transaksi_id = v_trx) then
    perform inti.galat('sudah_dicek');
  end if;
  insert into inti.cek_grading (id, transaksi_id, kelas_awal, kelas_cek, cocok, alasan, oleh, perangkat_id, waktu_perangkat)
  values ((j ->> 'id')::uuid, v_trx, v_kelas_awal, v_kelas, v_kelas = v_kelas_awal, v_alasan, u.id, p_perangkat, p_waktu);
  perform inti.catat_audit(u.id, 'cek_grading', 'transaksi', v_trx::text, jsonb_build_object('kelas', v_kelas_awal),
                           jsonb_build_object('kelas_cek', v_kelas, 'cocok', v_kelas = v_kelas_awal), null);
  return jsonb_build_object('kelas_awal', v_kelas_awal, 'cocok', v_kelas = v_kelas_awal);
end
$$;

create function inti.data_mutu(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'cek_grading', (select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'kode_struk', t.kode_struk,
                        'pengumpul', (select nama from inti.pengguna where id = t.pengumpul_id),
                        'komoditas', t.komoditas, 'kelas_awal', c.kelas_awal, 'kelas_cek', c.kelas_cek, 'cocok', c.cocok,
                        'alasan', to_jsonb(c.alasan), 'waktu_perangkat', c.waktu_perangkat) order by c.waktu_server desc), '[]'::jsonb)
                      from inti.cek_grading c join inti.transaksi t on t.id = c.transaksi_id
                     where t.wilayah_id = u.wilayah_id and c.waktu_server > now() - interval '30 days'))
$$;

-- Kesesuaian grading per pengumpul (web dasbor).
create function api_v1.ringkasan_grading(p_hari int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_dari timestamptz := now() - make_interval(days => least(greatest(coalesce(p_hari, 30), 1), 366));
begin
  perform inti.wajib_izin('dasbor.baca');
  return jsonb_build_object(
    'dicek', (select count(*) from inti.cek_grading where waktu_server > v_dari),
    'cocok', (select count(*) from inti.cek_grading where waktu_server > v_dari and cocok),
    'persen', (select case when count(*) = 0 then null else round(100.0 * count(*) filter (where cocok) / count(*), 1) end
                 from inti.cek_grading where waktu_server > v_dari),
    'per_pengumpul', (select coalesce(jsonb_agg(x order by x.persen, x.pengumpul), '[]'::jsonb) from (
        select g.nama pengumpul, count(*) dicek, count(*) filter (where c.cocok) cocok,
               round(100.0 * count(*) filter (where c.cocok) / count(*), 1) persen,
               round(100.0 * count(*) filter (where c.cocok) / count(*), 1) < 90 perlu_pelatihan
          from inti.cek_grading c join inti.transaksi t on t.id = c.transaksi_id join inti.pengguna g on g.id = t.pengumpul_id
         where c.waktu_server > v_dari
         group by g.nama) x));
end
$$;

-- ---------------------------------------------------------------------------
-- Antrean & tarik data
-- ---------------------------------------------------------------------------
create or replace function inti.izin_jenis_antrean(p_jenis text) returns text
language sql immutable set search_path = '' as $$
  select case p_jenis
    when 'petani_daftar' then 'petani.daftar'
    when 'petani_ubah_kontak' then 'petani.ubah_kontak'
    when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
    when 'transaksi' then 'transaksi.catat'
    when 'cetak_struk' then 'transaksi.catat'
    when 'slip' then 'transaksi.catat'
    when 'koreksi_ajukan' then 'koreksi.ajukan'
    when 'koreksi_tarik' then 'koreksi.ajukan'
    when 'penerimaan' then 'stok.kelola'
    when 'mutasi_keluar' then 'stok.kelola'
    when 'opname' then 'opname.kelola'
    when 'serah_tunai' then 'bayar.serah_tunai'
    when 'nota_kertas' then 'nota_kertas.input'
    when 'cocok_nota' then 'nota_kertas.input'
    when 'cek_grading' then 'grading.cek'
  end
$$;

create or replace function inti.proses_item_antrean(u inti.pengguna, p_jenis text, p_isi jsonb, p_id uuid, p_waktu timestamptz,
                                                    p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
begin
  return case p_jenis
    when 'petani_daftar' then inti.proses_petani_daftar(u, p_isi, p_waktu)
    when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, p_isi)
    when 'petani_ajukan' then inti.proses_petani_ajukan(u, p_isi)
    when 'transaksi' then inti.proses_transaksi(u, p_isi, p_waktu, p_perangkat)
    when 'cetak_struk' then inti.proses_cetak_struk(u, p_isi, p_waktu)
    when 'slip' then inti.proses_slip(u, p_isi, p_id, p_waktu)
    when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, p_isi, p_waktu)
    when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, p_isi)
    when 'penerimaan' then inti.proses_penerimaan(u, p_isi, p_waktu)
    when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, p_isi, p_waktu)
    when 'opname' then inti.proses_opname(u, p_isi, p_waktu)
    when 'serah_tunai' then inti.proses_serah_tunai(u, p_isi, p_waktu)
    when 'nota_kertas' then inti.proses_nota_kertas(u, p_isi, p_waktu, p_perangkat)
    when 'cocok_nota' then inti.proses_cocok_nota(u, p_isi, p_waktu)
    when 'cek_grading' then inti.proses_cek_grading(u, p_isi, p_waktu, p_perangkat)
  end;
end
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'transaksi.catat') then inti.data_slip_pengumpul(u)
                 else jsonb_build_object('slip', '[]'::jsonb, 'ringkasan_bulanan', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'nota_kertas.input') then inti.data_nota_gudang(u)
                 else jsonb_build_object('akhir_nota_kertas', inti.akhir_nota_kertas(), 'pengumpul_wilayah', '[]'::jsonb,
                                         'nota_kertas', '[]'::jsonb, 'nota_dipakai', '[]'::jsonb, 'perlu_cocok', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'grading.cek') then inti.data_mutu(u)
                 else jsonb_build_object('cek_grading', '[]'::jsonb) end;
end
$$;

-- Ekspor CSV untuk daftar baru.
create or replace function inti.izin_ekspor(p_daftar text) returns table (izin text[], objek text)
language sql immutable set search_path = '' as $$
  select x.izin, x.objek from (values
    ('petani',             array['petani.baca_semua'],                  'petani'),
    ('transaksi',          array['transaksi.baca_semua'],               'transaksi'),
    ('stok',               array['stok.baca'],                          'mutasi_stok'),
    ('mutasi_stok',        array['stok.baca'],                          'mutasi_stok'),
    ('opname',             array['stok.baca'],                          'opname'),
    ('tagihan',            array['bayar.kelola'],                       'pembayaran'),
    ('pembayaran',         array['bayar.kelola'],                       'pembayaran'),
    ('hasil_impor_mutasi', array['bayar.kelola'],                       'pembayaran'),
    ('fee',                array['fee.kelola'],                         'fee'),
    ('rinci_fee',          array['fee.kelola'],                         'fee'),
    ('harga',              array['harga.baca'],                         'harga_acuan'),
    ('aduan',              array['aduan.kelola', 'aduan.baca_bayar'],   'aduan'),
    ('audit',              array['audit.baca'],                         'audit'),
    ('pengguna',           array['pengguna.kelola'],                    'pengguna'),
    ('monitor_sinkron',    array['perangkat.kelola'],                   'perangkat'),
    ('kiriman_ditolak',    array['perangkat.kelola'],                   'perangkat'),
    ('perangkat_cadangan', array['perangkat.kelola'],                   'perangkat'),
    ('grading',            array['dasbor.baca'],                        'transaksi')
  ) as x (daftar, izin, objek)
  where x.daftar = p_daftar
$$;

revoke execute on function inti.samarkan_hp(text), inti.wilayah_boleh(inti.pengguna, smallint), inti.petani_lewat_retensi(),
  inti.proses_cek_grading(inti.pengguna, jsonb, timestamptz, uuid), inti.data_mutu(inti.pengguna)
  from public;
revoke execute on function api_v1.status_petani(uuid), api_v1.cari_petani_persetujuan(text), api_v1.tarik_persetujuan_petani(uuid, text),
  api_v1.arsipkan_petani(uuid, text), api_v1.buka_arsip_petani(uuid, text), api_v1.pulihkan_gabung_petani(uuid, text),
  api_v1.pratinjau_retensi(), api_v1.jalankan_retensi(text), api_v1.daftar_perangkat_cadangan(),
  api_v1.simpan_perangkat_cadangan(uuid, text, text, smallint, text, text, text), api_v1.ringkasan_grading(int)
  from public, anon, authenticated, service_role;
grant execute on function api_v1.status_petani(uuid), api_v1.cari_petani_persetujuan(text), api_v1.tarik_persetujuan_petani(uuid, text),
  api_v1.arsipkan_petani(uuid, text), api_v1.buka_arsip_petani(uuid, text), api_v1.pulihkan_gabung_petani(uuid, text),
  api_v1.pratinjau_retensi(), api_v1.jalankan_retensi(text), api_v1.daftar_perangkat_cadangan(),
  api_v1.simpan_perangkat_cadangan(uuid, text, text, smallint, text, text, text), api_v1.ringkasan_grading(int)
  to authenticated;

-- ===== migrations\20261218001900_r3_batch.sql =====
-- Rilis 3, langkah 2: batch + label QR + pengiriman (F11, F12; dokumen v3.3 Bagian 7 model data "Batch").
--  * Gudang menyusun batch di HP (bisa tanpa sinyal): satu komoditas & satu kelas per batch, isinya transaksi yang
--    SUDAH diterima di gudang dan belum masuk batch lain yang aktif. Kode batch dibuat HP supaya label QR bisa
--    ditampilkan/ditempel sebelum ada sinyal. QR berisi "NRB1:KODE" saja (tanpa nama atau harga).
--  * Draf boleh diubah atau dibatalkan (beralasan). Setelah dikirim: terkunci; stok keluar dibuat otomatis dari
--    berat timbang saat kirim (stok harus cukup). Selisih berat kirim vs berat tercatat dicatat.
--  * Web (batch.baca: mutu, keuangan, admin) melihat daftar & rincian batch; nama petani tersamar.

create table inti.batch (
  id uuid primary key,
  kode text not null unique check (kode ~ '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{10}$'),
  wilayah_id smallint not null references inti.wilayah (id),
  komoditas text not null references inti.komoditas (kode),
  kelas text not null check (inti.cek_kelas(kelas)),
  status text not null default 'draf' check (status in ('draf', 'dikirim', 'batal')),
  catatan text check (catatan is null or length(catatan) <= 200),
  tujuan text check (tujuan is null or length(tujuan) between 3 and 120),
  angkutan text check (angkutan is null or length(angkutan) between 2 and 80),
  tanggal_kirim date,
  berat_kirim_gram bigint check (berat_kirim_gram is null or berat_kirim_gram > 0),
  berat_tercatat_gram bigint,
  selisih_persen numeric(6, 2),
  alasan_batal text,
  dibuat_oleh uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  dibuat_pada timestamptz not null default now(),
  diubah_pada timestamptz not null default now(),
  dikirim_oleh uuid references inti.pengguna (id),
  dikirim_pada timestamptz,
  check ((status = 'dikirim') = (berat_kirim_gram is not null and tujuan is not null and tanggal_kirim is not null
                                 and angkutan is not null and dikirim_pada is not null)),
  check ((status = 'batal') = (alasan_batal is not null))
);
create index on inti.batch (wilayah_id, status);
alter table inti.batch enable row level security;

create table inti.batch_transaksi (
  batch_id uuid not null references inti.batch (id),
  transaksi_id uuid not null references inti.transaksi (id),
  primary key (batch_id, transaksi_id)
);
create index on inti.batch_transaksi (transaksi_id);
alter table inti.batch_transaksi enable row level security;

-- Batch dikirim tidak boleh diubah lagi; isi batch terkunci bersamanya.
create function inti.kunci_batch() returns trigger
language plpgsql set search_path = '' as $$
begin
  if tg_table_name = 'batch' then
    if old.status <> 'draf' then
      raise exception 'batch_terkunci' using errcode = '22023';
    end if;
    if tg_op = 'DELETE' then
      raise exception 'batch_terkunci' using errcode = '22023';
    end if;
    return new;
  end if;
  if (select status from inti.batch where id = coalesce(old.batch_id, new.batch_id)) <> 'draf' then
    raise exception 'batch_terkunci' using errcode = '22023';
  end if;
  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end
$$;
create trigger batch_kunci before update or delete on inti.batch for each row execute function inti.kunci_batch();
create trigger batch_transaksi_kunci before insert or update or delete on inti.batch_transaksi
  for each row execute function inti.kunci_batch();

-- ---------------------------------------------------------------------------
-- Antrean HP: batch_simpan, batch_kirim, batch_batal (izin batch.kelola)
-- ---------------------------------------------------------------------------
create function inti.proses_batch_simpan(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid := (j ->> 'id')::uuid;
  v_kode text := upper(btrim(coalesce(j ->> 'kode', '')));
  v_komoditas text := j ->> 'komoditas';
  v_kelas text := j ->> 'kelas';
  v_ids uuid[] := (select array_agg(distinct x::uuid) from jsonb_array_elements_text(coalesce(j -> 'transaksi_ids', '[]')) x);
  v_lama inti.batch;
  v_n int;
  v_berat bigint;
begin
  if not exists (select 1 from inti.komoditas where kode = v_komoditas) then
    perform inti.galat('input_tidak_valid:komoditas');
  end if;
  if not inti.cek_kelas(v_kelas) then
    perform inti.galat('input_tidak_valid:kelas');
  end if;
  if coalesce(cardinality(v_ids), 0) = 0 or cardinality(v_ids) > 500 then
    perform inti.galat('input_tidak_valid:transaksi');
  end if;
  select * into v_lama from inti.batch where id = v_id for update;
  if v_lama.id is not null and (v_lama.wilayah_id <> u.wilayah_id or v_lama.kode <> v_kode) then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  if v_lama.id is not null and v_lama.status <> 'draf' then
    perform inti.galat('batch_terkunci');
  end if;
  if v_lama.id is null and v_kode !~ '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{10}$' then
    perform inti.galat('input_tidak_valid:kode');
  end if;
  -- Semua transaksi: wilayah sendiri, komoditas & kelas berlaku sama, sudah diterima gudang.
  select count(*), sum(tb.berat_gram) into v_n, v_berat
    from inti.transaksi_berlaku tb
   where tb.id = any (v_ids) and tb.wilayah_id = u.wilayah_id and tb.komoditas = v_komoditas and tb.kelas = v_kelas
     and exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id);
  if v_n <> cardinality(v_ids) then
    perform inti.galat('input_tidak_valid:transaksi');
  end if;
  if exists (select 1 from inti.batch_transaksi bt join inti.batch b on b.id = bt.batch_id
              where bt.transaksi_id = any (v_ids) and b.status <> 'batal' and b.id <> v_id) then
    perform inti.galat('transaksi_sudah_di_batch');
  end if;
  if v_lama.id is null then
    insert into inti.batch (id, kode, wilayah_id, komoditas, kelas, catatan, berat_tercatat_gram, dibuat_oleh, waktu_perangkat)
    values (v_id, v_kode, u.wilayah_id, v_komoditas, v_kelas, left(nullif(btrim(j ->> 'catatan'), ''), 200), v_berat, u.id, p_waktu);
  else
    delete from inti.batch_transaksi where batch_id = v_id;
    update inti.batch set komoditas = v_komoditas, kelas = v_kelas, catatan = left(nullif(btrim(j ->> 'catatan'), ''), 200),
                          berat_tercatat_gram = v_berat, diubah_pada = now()
     where id = v_id;
  end if;
  insert into inti.batch_transaksi (batch_id, transaksi_id) select v_id, x from unnest(v_ids) x;
  perform inti.catat_audit(u.id, case when v_lama.id is null then 'buat_batch' else 'ubah_batch' end, 'batch', v_id::text,
                           case when v_lama.id is null then null
                                else jsonb_build_object('komoditas', v_lama.komoditas, 'kelas', v_lama.kelas,
                                                        'berat_tercatat_gram', v_lama.berat_tercatat_gram) end,
                           jsonb_build_object('kode', v_kode, 'komoditas', v_komoditas, 'kelas', v_kelas,
                                              'transaksi', cardinality(v_ids), 'berat_tercatat_gram', v_berat), null);
  return jsonb_build_object('berat_tercatat_gram', v_berat);
end
$$;

create function inti.proses_batch_kirim(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  b inti.batch;
  v_berat bigint := (j ->> 'berat_kirim_gram')::bigint;
  v_tgl date;
  v_hari_ini date := inti.tanggal_lokal(now(), u.wilayah_id);
  v_tujuan text := inti.teks(j, 'tujuan', 3, 120);
  v_angkutan text := inti.teks(j, 'angkutan', 2, 80);
  v_selisih numeric;
begin
  select * into b from inti.batch where id = (j ->> 'batch_id')::uuid for update;
  if b.id is null or b.wilayah_id <> u.wilayah_id then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  if b.status <> 'draf' then
    perform inti.galat('batch_terkunci');
  end if;
  begin
    v_tgl := (j ->> 'tanggal_kirim')::date;
  exception when others then
    v_tgl := null;
  end;
  if v_tgl is null or v_tgl > v_hari_ini + 1 or v_tgl < v_hari_ini - 14 then
    perform inti.galat('input_tidak_valid:tanggal_kirim');
  end if;
  if v_berat is null or v_berat <= 0 then
    perform inti.galat('input_tidak_valid:berat');
  end if;
  if inti.stok_gram(u.wilayah_id, b.komoditas, b.kelas) < v_berat then
    perform inti.galat('stok_tidak_cukup');
  end if;
  v_selisih := round(abs(b.berat_tercatat_gram - v_berat) * 100.0 / b.berat_tercatat_gram, 2);
  update inti.batch
     set status = 'dikirim', tujuan = v_tujuan, angkutan = v_angkutan, tanggal_kirim = v_tgl, berat_kirim_gram = v_berat,
         selisih_persen = v_selisih, dikirim_oleh = u.id, dikirim_pada = now(), diubah_pada = now()
   where id = b.id;
  -- Stok keluar otomatis (satu mutasi per batch; id mutasi = id batch).
  insert into inti.mutasi_stok (id, wilayah_id, jenis, komoditas, kelas, berat_gram, rujukan, alasan, dicatat_oleh, waktu_perangkat)
  values (b.id, u.wilayah_id, 'keluar', b.komoditas, b.kelas, -v_berat, 'batch:' || b.kode, 'kirim ke ' || v_tujuan, u.id, p_waktu);
  perform inti.catat_audit(u.id, 'kirim_batch', 'batch', b.id::text, jsonb_build_object('status', 'draf'),
                           jsonb_build_object('status', 'dikirim', 'tujuan', v_tujuan, 'berat_kirim_gram', v_berat,
                                              'selisih_persen', v_selisih), null);
  return jsonb_build_object('selisih_persen', v_selisih,
                            'perlu_periksa', v_selisih > (select nilai::int from inti.parameter where kunci = 'ambang_selisih_timbang_persen'));
end
$$;

create function inti.proses_batch_batal(u inti.pengguna, j jsonb) returns jsonb
language plpgsql set search_path = '' as $$
declare
  b inti.batch;
  v_alasan text := inti.wajib_alasan(j ->> 'alasan');
begin
  select * into b from inti.batch where id = (j ->> 'batch_id')::uuid for update;
  if b.id is null or b.wilayah_id <> u.wilayah_id then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  if b.status <> 'draf' then
    perform inti.galat('batch_terkunci');
  end if;
  update inti.batch set status = 'batal', alasan_batal = v_alasan, diubah_pada = now() where id = b.id;
  perform inti.catat_audit(u.id, 'batal_batch', 'batch', b.id::text, jsonb_build_object('status', 'draf'),
                           jsonb_build_object('status', 'batal'), v_alasan);
  return '{}'::jsonb;
end
$$;

-- Data batch untuk HP gudang (batch.kelola) & mutu (batch.baca): draf + 90 hari terakhir, dan transaksi siap dibatch.
create function inti.data_batch(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'batch', (select coalesce(jsonb_agg(jsonb_build_object(
                  'id', b.id, 'kode', b.kode, 'komoditas', b.komoditas, 'kelas', b.kelas, 'status', b.status,
                  'catatan', b.catatan, 'tujuan', b.tujuan, 'angkutan', b.angkutan, 'tanggal_kirim', b.tanggal_kirim,
                  'berat_kirim_gram', b.berat_kirim_gram, 'berat_tercatat_gram', b.berat_tercatat_gram,
                  'selisih_persen', b.selisih_persen, 'waktu_perangkat', b.waktu_perangkat,
                  'transaksi', (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk,
                                    'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                                    'berat_gram', tb.berat_gram) order by tb.kode_struk), '[]'::jsonb)
                                  from inti.batch_transaksi bt join inti.transaksi_berlaku tb on tb.id = bt.transaksi_id
                                 where bt.batch_id = b.id)) order by b.waktu_perangkat desc), '[]'::jsonb)
                from inti.batch b
               where b.wilayah_id = u.wilayah_id and b.status <> 'batal'
                 and (b.status = 'draf' or b.dikirim_pada > now() - interval '90 days')),
    'siap_batch', case when inti.punya_izin(u.id, 'batch.kelola') then
                (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk,
                        'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                        'komoditas', tb.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                        'diterima_pada', p.waktu_perangkat) order by p.waktu_perangkat, tb.kode_struk), '[]'::jsonb)
                   from inti.transaksi_berlaku tb
                   join inti.penerimaan_transaksi pt on pt.transaksi_id = tb.id
                   join inti.penerimaan p on p.id = pt.penerimaan_id
                  where tb.wilayah_id = u.wilayah_id
                    and not exists (select 1 from inti.batch_transaksi bt join inti.batch b on b.id = bt.batch_id
                                     where bt.transaksi_id = tb.id and b.status <> 'batal'))
              else '[]'::jsonb end)
$$;

-- ---------------------------------------------------------------------------
-- Web: daftar & rincian batch (batch.baca)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_batch(p_status text default null)
returns table (id uuid, kode text, wilayah_id smallint, gudang text, komoditas text, kelas text, status text,
               jumlah_transaksi bigint, berat_tercatat_gram bigint, berat_kirim_gram bigint, selisih_persen numeric,
               tujuan text, angkutan text, tanggal_kirim date, dibuat_oleh text, dibuat_pada timestamptz, alasan_batal text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('batch.baca');
  if p_status is not null and p_status not in ('draf', 'dikirim', 'batal') then
    perform inti.galat('input_tidak_valid:status');
  end if;
  return query
    select b.id, b.kode, b.wilayah_id, w.gudang, b.komoditas, b.kelas, b.status,
           (select count(*) from inti.batch_transaksi bt where bt.batch_id = b.id),
           b.berat_tercatat_gram, b.berat_kirim_gram, b.selisih_persen, b.tujuan, b.angkutan, b.tanggal_kirim,
           g.nama, b.dibuat_pada, b.alasan_batal
      from inti.batch b join inti.wilayah w on w.id = b.wilayah_id join inti.pengguna g on g.id = b.dibuat_oleh
     where p_status is null or b.status = p_status
     order by b.dibuat_pada desc
     limit 1000;
end
$$;

create function api_v1.rinci_batch(p_batch uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('batch.baca');
  if not exists (select 1 from inti.batch where id = p_batch) then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('kode_struk', tb.kode_struk,
                   'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                   'petani', (select inti.samarkan_nama(nama) from inti.petani where id = tb.petani_id),
                   'desa', (select desa from inti.petani where id = tb.petani_id),
                   'berat_gram', tb.berat_gram, 'waktu_transaksi', tb.waktu_perangkat,
                   'diterima_pada', (select p.waktu_perangkat from inti.penerimaan_transaksi pt
                                       join inti.penerimaan p on p.id = pt.penerimaan_id where pt.transaksi_id = tb.id))
                 order by tb.waktu_perangkat), '[]'::jsonb)
            from inti.batch_transaksi bt join inti.transaksi_berlaku tb on tb.id = bt.transaksi_id
           where bt.batch_id = p_batch);
end
$$;

-- ---------------------------------------------------------------------------
-- Antrean, tarik data, ekspor
-- ---------------------------------------------------------------------------
create or replace function inti.izin_jenis_antrean(p_jenis text) returns text
language sql immutable set search_path = '' as $$
  select case p_jenis
    when 'petani_daftar' then 'petani.daftar'
    when 'petani_ubah_kontak' then 'petani.ubah_kontak'
    when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
    when 'transaksi' then 'transaksi.catat'
    when 'cetak_struk' then 'transaksi.catat'
    when 'slip' then 'transaksi.catat'
    when 'koreksi_ajukan' then 'koreksi.ajukan'
    when 'koreksi_tarik' then 'koreksi.ajukan'
    when 'penerimaan' then 'stok.kelola'
    when 'mutasi_keluar' then 'stok.kelola'
    when 'opname' then 'opname.kelola'
    when 'serah_tunai' then 'bayar.serah_tunai'
    when 'nota_kertas' then 'nota_kertas.input'
    when 'cocok_nota' then 'nota_kertas.input'
    when 'cek_grading' then 'grading.cek'
    when 'batch_simpan' then 'batch.kelola'
    when 'batch_kirim' then 'batch.kelola'
    when 'batch_batal' then 'batch.kelola'
  end
$$;

create or replace function inti.proses_item_antrean(u inti.pengguna, p_jenis text, p_isi jsonb, p_id uuid, p_waktu timestamptz,
                                                    p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
begin
  return case p_jenis
    when 'petani_daftar' then inti.proses_petani_daftar(u, p_isi, p_waktu)
    when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, p_isi)
    when 'petani_ajukan' then inti.proses_petani_ajukan(u, p_isi)
    when 'transaksi' then inti.proses_transaksi(u, p_isi, p_waktu, p_perangkat)
    when 'cetak_struk' then inti.proses_cetak_struk(u, p_isi, p_waktu)
    when 'slip' then inti.proses_slip(u, p_isi, p_id, p_waktu)
    when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, p_isi, p_waktu)
    when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, p_isi)
    when 'penerimaan' then inti.proses_penerimaan(u, p_isi, p_waktu)
    when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, p_isi, p_waktu)
    when 'opname' then inti.proses_opname(u, p_isi, p_waktu)
    when 'serah_tunai' then inti.proses_serah_tunai(u, p_isi, p_waktu)
    when 'nota_kertas' then inti.proses_nota_kertas(u, p_isi, p_waktu, p_perangkat)
    when 'cocok_nota' then inti.proses_cocok_nota(u, p_isi, p_waktu)
    when 'cek_grading' then inti.proses_cek_grading(u, p_isi, p_waktu, p_perangkat)
    when 'batch_simpan' then inti.proses_batch_simpan(u, p_isi, p_waktu)
    when 'batch_kirim' then inti.proses_batch_kirim(u, p_isi, p_waktu)
    when 'batch_batal' then inti.proses_batch_batal(u, p_isi)
  end;
end
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'transaksi.catat') then inti.data_slip_pengumpul(u)
                 else jsonb_build_object('slip', '[]'::jsonb, 'ringkasan_bulanan', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'nota_kertas.input') then inti.data_nota_gudang(u)
                 else jsonb_build_object('akhir_nota_kertas', inti.akhir_nota_kertas(), 'pengumpul_wilayah', '[]'::jsonb,
                                         'nota_kertas', '[]'::jsonb, 'nota_dipakai', '[]'::jsonb, 'perlu_cocok', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'grading.cek') then inti.data_mutu(u)
                 else jsonb_build_object('cek_grading', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'batch.kelola') or inti.punya_izin(u.id, 'batch.baca') then inti.data_batch(u)
                 else jsonb_build_object('batch', '[]'::jsonb, 'siap_batch', '[]'::jsonb) end;
end
$$;

create or replace function inti.izin_ekspor(p_daftar text) returns table (izin text[], objek text)
language sql immutable set search_path = '' as $$
  select x.izin, x.objek from (values
    ('petani',             array['petani.baca_semua'],                  'petani'),
    ('transaksi',          array['transaksi.baca_semua'],               'transaksi'),
    ('stok',               array['stok.baca'],                          'mutasi_stok'),
    ('mutasi_stok',        array['stok.baca'],                          'mutasi_stok'),
    ('opname',             array['stok.baca'],                          'opname'),
    ('tagihan',            array['bayar.kelola'],                       'pembayaran'),
    ('pembayaran',         array['bayar.kelola'],                       'pembayaran'),
    ('hasil_impor_mutasi', array['bayar.kelola'],                       'pembayaran'),
    ('fee',                array['fee.kelola'],                         'fee'),
    ('rinci_fee',          array['fee.kelola'],                         'fee'),
    ('harga',              array['harga.baca'],                         'harga_acuan'),
    ('aduan',              array['aduan.kelola', 'aduan.baca_bayar'],   'aduan'),
    ('audit',              array['audit.baca'],                         'audit'),
    ('pengguna',           array['pengguna.kelola'],                    'pengguna'),
    ('monitor_sinkron',    array['perangkat.kelola'],                   'perangkat'),
    ('kiriman_ditolak',    array['perangkat.kelola'],                   'perangkat'),
    ('perangkat_cadangan', array['perangkat.kelola'],                   'perangkat'),
    ('grading',            array['dasbor.baca'],                        'transaksi'),
    ('batch',              array['batch.baca'],                         'batch'),
    ('rinci_batch',        array['batch.baca'],                         'batch')
  ) as x (daftar, izin, objek)
  where x.daftar = p_daftar
$$;

-- Audit per bidang: keuangan juga melihat batch (stok keluar).
create or replace function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan',
                                               'pembayaran', 'fee', 'batch')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname')
             when 'pendamping' then (p_objek = 'petani' and p_aksi <> 'baca_rekening') or p_objek = 'aduan'
             else false
           end)
$$;

revoke execute on function inti.kunci_batch(), inti.proses_batch_simpan(inti.pengguna, jsonb, timestamptz),
  inti.proses_batch_kirim(inti.pengguna, jsonb, timestamptz), inti.proses_batch_batal(inti.pengguna, jsonb),
  inti.data_batch(inti.pengguna)
  from public;
revoke execute on function api_v1.daftar_batch(text), api_v1.rinci_batch(uuid) from public, anon, authenticated, service_role;
grant execute on function api_v1.daftar_batch(text), api_v1.rinci_batch(uuid) to authenticated;

-- ===== migrations\20261218002000_r3_penerimaan_pembeli.sql =====
-- Rilis 3, langkah 3: hasil penerimaan pembeli & penolakan mutu (F8; dokumen v3.3 model data "PenerimaanPembeli").
--  * Petugas mutu mencatat dari HP (bisa tanpa sinyal) per batch yang sudah dikirim: kg diterima, kg turun kelas,
--    kg ditolak, dan rincian alasan {kategori: kg} (kategori baku sama dengan alasan mutu transaksi).
--  * Tidak bisa diubah: koreksi = entri baru yang menggantikan entri lama (wajib alasan koreksi). Riwayat tetap.
--  * Indikator MOV "penolakan mutu" = (turun kelas + ditolak) / berat kirim; Pareto alasan untuk perbaikan.

create table inti.penerimaan_pembeli (
  id uuid primary key,
  batch_id uuid not null references inti.batch (id),
  diterima_gram bigint not null check (diterima_gram >= 0),
  turun_kelas_gram bigint not null check (turun_kelas_gram >= 0),
  ditolak_gram bigint not null check (ditolak_gram >= 0),
  alasan jsonb not null default '{}'::jsonb,
  catatan text check (catatan is null or length(catatan) <= 200),
  menggantikan uuid unique references inti.penerimaan_pembeli (id),
  alasan_koreksi text,
  dicatat_oleh uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now(),
  check (diterima_gram + turun_kelas_gram + ditolak_gram > 0),
  check ((menggantikan is null) = (alasan_koreksi is null))
);
create index on inti.penerimaan_pembeli (batch_id);
alter table inti.penerimaan_pembeli enable row level security;
create trigger penerimaan_pembeli_append_only before update or delete on inti.penerimaan_pembeli
  for each row execute function inti.tolak_ubah();

-- Entri yang berlaku per batch: yang tidak digantikan entri lain.
create view inti.penerimaan_pembeli_berlaku as
select pp.* from inti.penerimaan_pembeli pp
 where not exists (select 1 from inti.penerimaan_pembeli x where x.menggantikan = pp.id);

create function inti.proses_penerimaan_pembeli(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  b inti.batch;
  v_terima bigint := (j ->> 'diterima_gram')::bigint;
  v_turun bigint := coalesce((j ->> 'turun_kelas_gram')::bigint, 0);
  v_tolak bigint := coalesce((j ->> 'ditolak_gram')::bigint, 0);
  v_alasan jsonb := coalesce(j -> 'alasan', '{}'::jsonb);
  v_lama uuid;
  v_ganti uuid := (j ->> 'menggantikan')::uuid;
  v_koreksi text;
  v_jumlah bigint;
begin
  select * into b from inti.batch where id = (j ->> 'batch_id')::uuid;
  if b.id is null or b.wilayah_id <> u.wilayah_id or b.status <> 'dikirim' then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  if v_terima is null or v_terima < 0 or v_turun < 0 or v_tolak < 0 or v_terima + v_turun + v_tolak = 0 then
    perform inti.galat('input_tidak_valid:berat');
  end if;
  -- Jumlah timbangan pembeli tidak jauh dari berat kirim (±10%) supaya salah ketik (gram vs kg) tertangkap.
  if abs(v_terima + v_turun + v_tolak - b.berat_kirim_gram) > b.berat_kirim_gram * 0.10 then
    perform inti.galat('input_tidak_valid:jumlah_berat');
  end if;
  if jsonb_typeof(v_alasan) <> 'object'
     or exists (select 1 from jsonb_each(v_alasan) e
                 where e.key not in ('kadar_air', 'benda_asing', 'ukuran', 'lainnya')
                    or jsonb_typeof(e.value) <> 'number' or (e.value)::text::numeric <= 0) then
    perform inti.galat('input_tidak_valid:alasan_mutu');
  end if;
  v_jumlah := coalesce((select sum((e.value)::text::numeric)::bigint from jsonb_each(v_alasan) e), 0);
  if v_jumlah <> v_turun + v_tolak then
    perform inti.galat('input_tidak_valid:alasan_mutu');   -- rincian alasan harus menjumlah ke turun + tolak
  end if;
  select id into v_lama from inti.penerimaan_pembeli_berlaku where batch_id = b.id;
  if v_lama is not null and v_ganti is distinct from v_lama then
    perform inti.galat('penerimaan_sudah_ada');            -- koreksi harus menyebut entri yang digantikan
  end if;
  if v_lama is null and v_ganti is not null then
    perform inti.galat('input_tidak_valid:menggantikan');
  end if;
  if v_ganti is not null then
    v_koreksi := inti.wajib_alasan(j ->> 'alasan_koreksi');
  end if;
  insert into inti.penerimaan_pembeli (id, batch_id, diterima_gram, turun_kelas_gram, ditolak_gram, alasan, catatan,
                                       menggantikan, alasan_koreksi, dicatat_oleh, waktu_perangkat)
  values ((j ->> 'id')::uuid, b.id, v_terima, v_turun, v_tolak, v_alasan, left(nullif(btrim(j ->> 'catatan'), ''), 200),
          v_ganti, v_koreksi, u.id, p_waktu);
  perform inti.catat_audit(u.id, case when v_ganti is null then 'penerimaan_pembeli' else 'koreksi_penerimaan_pembeli' end,
                           'batch', b.id::text,
                           case when v_ganti is null then null
                                else (select jsonb_build_object('diterima_gram', x.diterima_gram, 'turun_kelas_gram', x.turun_kelas_gram,
                                                                'ditolak_gram', x.ditolak_gram)
                                        from inti.penerimaan_pembeli x where x.id = v_ganti) end,
                           jsonb_build_object('diterima_gram', v_terima, 'turun_kelas_gram', v_turun, 'ditolak_gram', v_tolak,
                                              'alasan', v_alasan), v_koreksi);
  return jsonb_build_object('penolakan_persen', round((v_turun + v_tolak) * 100.0 / b.berat_kirim_gram, 2));
end
$$;

-- Ringkasan penolakan mutu (web): total & Pareto alasan dalam rentang hari (berdasarkan tanggal kirim).
create function inti.ringkasan_penolakan(p_hari int) returns jsonb
language sql stable set search_path = '' as $$
  with b as (
    select b.id, b.berat_kirim_gram, pp.turun_kelas_gram, pp.ditolak_gram, pp.diterima_gram, pp.alasan
      from inti.batch b left join inti.penerimaan_pembeli_berlaku pp on pp.batch_id = b.id
     where b.status = 'dikirim' and b.tanggal_kirim > current_date - least(greatest(coalesce(p_hari, 90), 1), 730)
  ), d as (select * from b where alasan is not null or diterima_gram is not null)
  select jsonb_build_object(
    'batch_dikirim', (select count(*) from b),
    'batch_dinilai', (select count(*) from d),
    'kirim_gram', (select coalesce(sum(berat_kirim_gram), 0) from d),
    'turun_kelas_gram', (select coalesce(sum(turun_kelas_gram), 0) from d),
    'ditolak_gram', (select coalesce(sum(ditolak_gram), 0) from d),
    'persen', (select case when coalesce(sum(berat_kirim_gram), 0) = 0 then null
                           else round(sum(turun_kelas_gram + ditolak_gram) * 100.0 / sum(berat_kirim_gram), 1) end from d),
    'pareto', (select coalesce(jsonb_agg(jsonb_build_object('kategori', k, 'gram', g) order by g desc), '[]'::jsonb)
                 from (select e.key k, sum((e.value)::text::numeric)::bigint g from d, jsonb_each(d.alasan) e group by e.key) x))
$$;

create function api_v1.ringkasan_penolakan(p_hari int default 90) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('batch.baca');
  return inti.ringkasan_penolakan(p_hari);
end
$$;

-- daftar_batch + hasil penerimaan pembeli.
drop function api_v1.daftar_batch(text);
create function api_v1.daftar_batch(p_status text default null)
returns table (id uuid, kode text, wilayah_id smallint, gudang text, komoditas text, kelas text, status text,
               jumlah_transaksi bigint, berat_tercatat_gram bigint, berat_kirim_gram bigint, selisih_persen numeric,
               tujuan text, angkutan text, tanggal_kirim date, dibuat_oleh text, dibuat_pada timestamptz, alasan_batal text,
               diterima_gram bigint, turun_kelas_gram bigint, ditolak_gram bigint, alasan_mutu jsonb, penolakan_persen numeric,
               dikoreksi boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('batch.baca');
  if p_status is not null and p_status not in ('draf', 'dikirim', 'batal') then
    perform inti.galat('input_tidak_valid:status');
  end if;
  return query
    select b.id, b.kode, b.wilayah_id, w.gudang, b.komoditas, b.kelas, b.status,
           (select count(*) from inti.batch_transaksi bt where bt.batch_id = b.id),
           b.berat_tercatat_gram, b.berat_kirim_gram, b.selisih_persen, b.tujuan, b.angkutan, b.tanggal_kirim,
           g.nama, b.dibuat_pada, b.alasan_batal,
           pp.diterima_gram, pp.turun_kelas_gram, pp.ditolak_gram, pp.alasan,
           case when pp.id is null then null else round((pp.turun_kelas_gram + pp.ditolak_gram) * 100.0 / b.berat_kirim_gram, 1) end,
           pp.menggantikan is not null
      from inti.batch b join inti.wilayah w on w.id = b.wilayah_id join inti.pengguna g on g.id = b.dibuat_oleh
      left join inti.penerimaan_pembeli_berlaku pp on pp.batch_id = b.id
     where p_status is null or b.status = p_status
     order by b.dibuat_pada desc
     limit 1000;
end
$$;

-- Data HP mutu: hasil penerimaan pembeli yang berlaku untuk batch wilayahnya (90 hari).
create function inti.data_penerimaan_pembeli(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('penerimaan_pembeli', (select coalesce(jsonb_agg(jsonb_build_object(
             'id', pp.id, 'batch_id', pp.batch_id, 'diterima_gram', pp.diterima_gram, 'turun_kelas_gram', pp.turun_kelas_gram,
             'ditolak_gram', pp.ditolak_gram, 'alasan', pp.alasan, 'catatan', pp.catatan, 'dikoreksi', pp.menggantikan is not null,
             'waktu_perangkat', pp.waktu_perangkat) order by pp.waktu_server desc), '[]'::jsonb)
           from inti.penerimaan_pembeli_berlaku pp join inti.batch b on b.id = pp.batch_id
          where b.wilayah_id = u.wilayah_id and b.dikirim_pada > now() - interval '90 days'))
$$;

create or replace function inti.izin_jenis_antrean(p_jenis text) returns text
language sql immutable set search_path = '' as $$
  select case p_jenis
    when 'petani_daftar' then 'petani.daftar'
    when 'petani_ubah_kontak' then 'petani.ubah_kontak'
    when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
    when 'transaksi' then 'transaksi.catat'
    when 'cetak_struk' then 'transaksi.catat'
    when 'slip' then 'transaksi.catat'
    when 'koreksi_ajukan' then 'koreksi.ajukan'
    when 'koreksi_tarik' then 'koreksi.ajukan'
    when 'penerimaan' then 'stok.kelola'
    when 'mutasi_keluar' then 'stok.kelola'
    when 'opname' then 'opname.kelola'
    when 'serah_tunai' then 'bayar.serah_tunai'
    when 'nota_kertas' then 'nota_kertas.input'
    when 'cocok_nota' then 'nota_kertas.input'
    when 'cek_grading' then 'grading.cek'
    when 'batch_simpan' then 'batch.kelola'
    when 'batch_kirim' then 'batch.kelola'
    when 'batch_batal' then 'batch.kelola'
    when 'penerimaan_pembeli' then 'penerimaan.catat'
  end
$$;

create or replace function inti.proses_item_antrean(u inti.pengguna, p_jenis text, p_isi jsonb, p_id uuid, p_waktu timestamptz,
                                                    p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
begin
  return case p_jenis
    when 'petani_daftar' then inti.proses_petani_daftar(u, p_isi, p_waktu)
    when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, p_isi)
    when 'petani_ajukan' then inti.proses_petani_ajukan(u, p_isi)
    when 'transaksi' then inti.proses_transaksi(u, p_isi, p_waktu, p_perangkat)
    when 'cetak_struk' then inti.proses_cetak_struk(u, p_isi, p_waktu)
    when 'slip' then inti.proses_slip(u, p_isi, p_id, p_waktu)
    when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, p_isi, p_waktu)
    when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, p_isi)
    when 'penerimaan' then inti.proses_penerimaan(u, p_isi, p_waktu)
    when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, p_isi, p_waktu)
    when 'opname' then inti.proses_opname(u, p_isi, p_waktu)
    when 'serah_tunai' then inti.proses_serah_tunai(u, p_isi, p_waktu)
    when 'nota_kertas' then inti.proses_nota_kertas(u, p_isi, p_waktu, p_perangkat)
    when 'cocok_nota' then inti.proses_cocok_nota(u, p_isi, p_waktu)
    when 'cek_grading' then inti.proses_cek_grading(u, p_isi, p_waktu, p_perangkat)
    when 'batch_simpan' then inti.proses_batch_simpan(u, p_isi, p_waktu)
    when 'batch_kirim' then inti.proses_batch_kirim(u, p_isi, p_waktu)
    when 'batch_batal' then inti.proses_batch_batal(u, p_isi)
    when 'penerimaan_pembeli' then inti.proses_penerimaan_pembeli(u, p_isi, p_waktu)
  end;
end
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'transaksi.catat') then inti.data_slip_pengumpul(u)
                 else jsonb_build_object('slip', '[]'::jsonb, 'ringkasan_bulanan', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'nota_kertas.input') then inti.data_nota_gudang(u)
                 else jsonb_build_object('akhir_nota_kertas', inti.akhir_nota_kertas(), 'pengumpul_wilayah', '[]'::jsonb,
                                         'nota_kertas', '[]'::jsonb, 'nota_dipakai', '[]'::jsonb, 'perlu_cocok', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'grading.cek') then inti.data_mutu(u)
                 else jsonb_build_object('cek_grading', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'batch.kelola') or inti.punya_izin(u.id, 'batch.baca') then inti.data_batch(u)
                 else jsonb_build_object('batch', '[]'::jsonb, 'siap_batch', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'penerimaan.catat') then inti.data_penerimaan_pembeli(u)
                 else jsonb_build_object('penerimaan_pembeli', '[]'::jsonb) end;
end
$$;

revoke execute on function inti.proses_penerimaan_pembeli(inti.pengguna, jsonb, timestamptz), inti.ringkasan_penolakan(int),
  inti.data_penerimaan_pembeli(inti.pengguna)
  from public;
revoke execute on function api_v1.ringkasan_penolakan(int), api_v1.daftar_batch(text) from public, anon, authenticated, service_role;
grant execute on function api_v1.ringkasan_penolakan(int), api_v1.daftar_batch(text) to authenticated;

-- ===== migrations\20261218002100_data_acuan_r3b.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('petani.tarik_persetujuan'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('grading.cek'),
  ('telusur.uji'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('bayar.serah_tunai'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca'),
  ('survei.isi')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false),
  ('akhir_nota_kertas', '2027-11-17', 'tanggal', null, null, 'Tanggal terakhir nota kertas diterima tanpa pengecualian tertulis manajer', false),
  ('retensi_kontak_bulan', '24', 'bulat', 12, 120, 'Bulan tanpa transaksi sebelum kontak & rekening petani disamarkan', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261218002200_r3_data_bulanan.sql =====
-- Rilis 3, langkah 4: Data bulanan MOV dari luar aplikasi + uji telusur (P15; laporan Soal 1c, dokumen v3.3 "DataBulanan & UjiTelusur").
--  * Biaya bulanan per jenis (keuangan/admin) dan jumlah transaksi pembelian di luar sistem (untuk cakupan).
--  * Survei transparansi harga per kecamatan (pendamping/admin; pelaksana independen dicatat).
--  * Uji telusur: sistem memilih acak 30 batch terkirim per bulan; petugas mutu memeriksa dari HP lewat QR.
--  * Angka awal (baseline) indikator MOV; dipakai dasbor (F14).
--  * Dikunci per bulan oleh admin (alasan wajib). Setelah terkunci hanya koreksi beralasan oleh admin, tercatat sebelum/sesudah.

create table inti.data_bulanan (
  periode date primary key check (extract(day from periode) = 1),
  biaya jsonb not null default '{}'::jsonb,
  transaksi_luar_sistem int check (transaksi_luar_sistem is null or transaksi_luar_sistem between 0 and 1000000),
  catatan text check (catatan is null or length(catatan) <= 300),
  terkunci boolean not null default false,
  dikunci_oleh uuid references inti.pengguna (id),
  dikunci_pada timestamptz,
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz not null default now(),
  check (terkunci = (dikunci_pada is not null))
);
alter table inti.data_bulanan enable row level security;

create table inti.survei_transparansi (
  periode date not null check (extract(day from periode) = 1),
  wilayah_id smallint not null references inti.wilayah (id),
  sampel int not null check (sampel between 1 and 10000),
  paham int not null check (paham >= 0),
  pelaksana text not null check (length(btrim(pelaksana)) between 3 and 120),
  dicatat_oleh uuid not null references inti.pengguna (id),
  dicatat_pada timestamptz not null default now(),
  primary key (periode, wilayah_id),
  check (paham <= sampel)
);
alter table inti.survei_transparansi enable row level security;

create table inti.uji_telusur (
  periode date not null check (extract(day from periode) = 1),
  batch_id uuid not null references inti.batch (id),
  urutan smallint not null,
  tertelusur boolean,
  catatan text check (catatan is null or length(catatan) <= 300),
  dicek_oleh uuid references inti.pengguna (id),
  dicek_pada timestamptz,
  primary key (periode, batch_id),
  check ((tertelusur is null) = (dicek_pada is null)),
  check (tertelusur is not false or length(btrim(coalesce(catatan, ''))) >= 3)
);
alter table inti.uji_telusur enable row level security;

-- Angka awal indikator MOV (laporan Soal 1c). Data kasus sebagai baseline sementara; diperbarui setelah pengukuran bulan pertama.
create table inti.mov_dasar (
  kunci text primary key check (kunci in ('selisih_stok_persen', 'hari_bayar', 'penolakan_persen', 'cakupan_persen',
                                          'telusur_persen', 'paham_harga_persen', 'biaya_per_transaksi_rp')),
  nilai numeric,
  sumber text not null,
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz not null default now()
);
alter table inti.mov_dasar enable row level security;
insert into inti.mov_dasar (kunci, nilai, sumber) values
  ('selisih_stok_persen', 12, 'Data kasus (sementara, dipastikan opname bulan pertama)'),
  ('hari_bayar', 14, 'Data kasus (sementara)'),
  ('penolakan_persen', 15, 'Data kasus (sementara)'),
  ('cakupan_persen', 0, 'Masih manual'),
  ('telusur_persen', null, 'Diukur bulan pertama'),
  ('paham_harga_persen', null, 'Survei bulan pertama'),
  ('biaya_per_transaksi_rp', null, 'Dihitung dari laporan keuangan (indeks 100)');

-- Periode terkunci tidak bisa diubah kecuali lewat fungsi koreksi admin (penanda lokal transaksi).
create function inti.kunci_periode() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_periode date := case when tg_op = 'DELETE' then old.periode else new.periode end;
begin
  if tg_table_name = 'data_bulanan' then
    if tg_op = 'DELETE' or (old.terkunci and current_setting('inti.koreksi_bulanan', true) is distinct from 'ya') then
      raise exception 'periode_terkunci' using errcode = '22023';
    end if;
    return new;
  end if;
  if exists (select 1 from inti.data_bulanan d where d.periode = v_periode and d.terkunci)
     and current_setting('inti.koreksi_bulanan', true) is distinct from 'ya' then
    raise exception 'periode_terkunci' using errcode = '22023';
  end if;
  if tg_op = 'DELETE' then
    if tg_table_name = 'uji_telusur' then
      raise exception 'periode_terkunci' using errcode = '22023';   -- sampel tidak pernah dihapus
    end if;
    return old;
  end if;
  return new;
end
$$;
create trigger data_bulanan_kunci before update or delete on inti.data_bulanan for each row execute function inti.kunci_periode();
create trigger survei_kunci before insert or update or delete on inti.survei_transparansi for each row execute function inti.kunci_periode();
create trigger uji_telusur_kunci before insert or update or delete on inti.uji_telusur for each row execute function inti.kunci_periode();

create function inti.bulan_ini() returns date
language sql stable set search_path = '' as $$
  select date_trunc('month', inti.tanggal_lokal(now(), null))::date
$$;

create function inti.periode_sah(p date) returns date
language plpgsql stable set search_path = '' as $$
begin
  if p is null or extract(day from p) <> 1 or p > inti.bulan_ini() or p < inti.bulan_ini() - interval '24 months' then
    perform inti.galat('input_tidak_valid:periode');
  end if;
  return p;
end
$$;

create function inti.wajib_salah_satu(p_izin text[]) returns inti.pengguna
language plpgsql stable set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
begin
  if not exists (select 1 from unnest(p_izin) i where inti.punya_izin(u.id, i, current_setting('nr.kanal', true))) then
    raise exception 'izin_ditolak:%', p_izin[1] using errcode = '42501';
  end if;
  return u;
end
$$;

-- Batch yang terlacak sistem: setiap transaksinya punya petani aktif/terarsip dengan desa dan lahan komoditas itu.
create function inti.batch_terlacak(p_batch uuid) returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from inti.batch_transaksi where batch_id = p_batch)
     and not exists (
       select 1 from inti.batch_transaksi bt join inti.transaksi_berlaku tb on tb.id = bt.transaksi_id
        where bt.batch_id = p_batch
          and not exists (select 1 from inti.lahan l where l.petani_id = tb.petani_id and l.komoditas = tb.komoditas))
$$;

-- Ringkasan satu periode (dipakai web Data bulanan dan dasbor MOV).
create function inti.ringkasan_bulanan(p date) returns jsonb
language sql stable set search_path = '' as $$
  with d as (select * from inti.data_bulanan where periode = p),
  t as (
    select count(*) filter (where sumber = 'aplikasi') aplikasi, count(*) filter (where sumber = 'kertas') kertas
      from inti.transaksi_berlaku
     where date_trunc('month', inti.tanggal_lokal(waktu_perangkat, wilayah_id))::date = p
  ),
  b as (select coalesce(sum((e.value)::text::numeric), 0)::bigint total from d, jsonb_each(d.biaya) e),
  s as (select coalesce(sum(sampel), 0) sampel, coalesce(sum(paham), 0) paham from inti.survei_transparansi where periode = p),
  u as (select count(*) sampel, count(*) filter (where tertelusur is not null) dicek, count(*) filter (where tertelusur) tertelusur
          from inti.uji_telusur where periode = p),
  dasar as (select nilai from inti.mov_dasar where kunci = 'biaya_per_transaksi_rp')
  select jsonb_build_object(
    'periode', p,
    'biaya', coalesce((select biaya from d), '{}'::jsonb),
    'biaya_total', (select total from b),
    'transaksi_luar_sistem', (select transaksi_luar_sistem from d),
    'catatan', (select catatan from d),
    'terkunci', coalesce((select terkunci from d), false),
    'dikunci_pada', (select dikunci_pada from d),
    'transaksi_aplikasi', t.aplikasi,
    'transaksi_kertas', t.kertas,
    'cakupan_persen', case when (select transaksi_luar_sistem from d) is null or t.aplikasi + t.kertas + (select transaksi_luar_sistem from d) = 0 then null
                           else round(t.aplikasi * 100.0 / (t.aplikasi + t.kertas + (select transaksi_luar_sistem from d)), 1) end,
    'biaya_per_transaksi', case when t.aplikasi + t.kertas = 0 or (select total from b) = 0 then null
                                else round((select total from b)::numeric / (t.aplikasi + t.kertas)) end,
    'indeks_biaya', case when t.aplikasi + t.kertas = 0 or (select total from b) = 0 or coalesce((select nilai from dasar), 0) = 0 then null
                         else round((select total from b)::numeric / (t.aplikasi + t.kertas) * 100 / (select nilai from dasar), 1) end,
    'survei_sampel', s.sampel,
    'survei_paham', s.paham,
    'paham_persen', case when s.sampel = 0 then null else round(s.paham * 100.0 / s.sampel, 1) end,
    'telusur_sampel', u.sampel,
    'telusur_dicek', u.dicek,
    'telusur_ya', u.tertelusur,
    'telusur_persen', case when u.dicek = 0 then null else round(u.tertelusur * 100.0 / u.dicek, 1) end)
  from t, s, u
$$;

create function api_v1.data_bulanan(p_periode date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_salah_satu(array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi']);
  p date := inti.periode_sah(p_periode);
begin
  return inti.ringkasan_bulanan(p) || jsonb_build_object(
    'survei', (select coalesce(jsonb_agg(jsonb_build_object(
                 'wilayah_id', w.id, 'kecamatan', w.kecamatan, 'gudang', w.gudang,
                 'sampel', s.sampel, 'paham', s.paham, 'pelaksana', s.pelaksana,
                 'boleh_isi', inti.punya_izin(u.id, 'survei.isi', 'web') and inti.wilayah_boleh(u, w.id)) order by w.id), '[]'::jsonb)
                 from inti.wilayah w left join inti.survei_transparansi s on s.wilayah_id = w.id and s.periode = p),
    'telusur', (select coalesce(jsonb_agg(jsonb_build_object(
                  'batch_id', b.id, 'kode', b.kode, 'gudang', w.gudang, 'komoditas', b.komoditas, 'kelas', b.kelas,
                  'tanggal_kirim', b.tanggal_kirim, 'jumlah_transaksi', (select count(*) from inti.batch_transaksi x where x.batch_id = b.id),
                  'terlacak_sistem', inti.batch_terlacak(b.id), 'tertelusur', ut.tertelusur, 'catatan', ut.catatan,
                  'dicek_oleh', (select nama from inti.pengguna where id = ut.dicek_oleh), 'dicek_pada', ut.dicek_pada) order by ut.urutan), '[]'::jsonb)
                  from inti.uji_telusur ut join inti.batch b on b.id = ut.batch_id join inti.wilayah w on w.id = b.wilayah_id
                 where ut.periode = p),
    'batch_dikirim', (select count(*) from inti.batch where status = 'dikirim' and date_trunc('month', tanggal_kirim)::date = p),
    'dasar', (select jsonb_object_agg(kunci, jsonb_build_object('nilai', nilai, 'sumber', sumber, 'diubah_pada', diubah_pada)) from inti.mov_dasar),
    'boleh', jsonb_build_object('isi', inti.punya_izin(u.id, 'data_bulanan.isi', 'web'),
                                'kunci', inti.punya_izin(u.id, 'data_bulanan.kunci', 'web'),
                                'survei', inti.punya_izin(u.id, 'survei.isi', 'web')));
end
$$;

create function api_v1.daftar_data_bulanan() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_salah_satu(array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi']);
  return (select jsonb_agg(inti.ringkasan_bulanan(g::date) order by g desc)
            from generate_series(inti.bulan_ini() - interval '11 months', inti.bulan_ini(), interval '1 month') g);
end
$$;

create function inti.biaya_sah(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
begin
  if p is null or jsonb_typeof(p) <> 'object'
     or exists (select 1 from jsonb_each(p) e
                 where e.key not in ('cloud', 'kuota', 'sms', 'administrasi', 'perangkat', 'lainnya')
                    or jsonb_typeof(e.value) <> 'number' or (e.value)::text::numeric < 0 or (e.value)::text::numeric > 10000000000
                    or (e.value)::text::numeric <> round((e.value)::text::numeric)) then
    perform inti.galat('input_tidak_valid:biaya');
  end if;
  return (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(p) e where (e.value)::text::numeric > 0);
end
$$;

create function api_v1.simpan_data_bulanan(p_periode date, p_biaya jsonb, p_transaksi_luar_sistem int, p_catatan text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.isi');
  p date := inti.periode_sah(p_periode);
  v_biaya jsonb := inti.biaya_sah(p_biaya);
  v_lama inti.data_bulanan;
begin
  if p_transaksi_luar_sistem is not null and (p_transaksi_luar_sistem < 0 or p_transaksi_luar_sistem > 1000000) then
    perform inti.galat('input_tidak_valid:transaksi_luar_sistem');
  end if;
  select * into v_lama from inti.data_bulanan where periode = p for update;
  if v_lama.terkunci then
    perform inti.galat('periode_terkunci');
  end if;
  insert into inti.data_bulanan (periode, biaya, transaksi_luar_sistem, catatan, diubah_oleh)
  values (p, v_biaya, p_transaksi_luar_sistem, left(nullif(btrim(p_catatan), ''), 300), u.id)
  on conflict (periode) do update set biaya = excluded.biaya, transaksi_luar_sistem = excluded.transaksi_luar_sistem,
                                      catatan = excluded.catatan, diubah_oleh = u.id, diubah_pada = now();
  perform inti.catat_audit(u.id, 'simpan_data_bulanan', 'data_bulanan', p::text,
                           case when v_lama.periode is null then null
                                else jsonb_build_object('biaya', v_lama.biaya, 'transaksi_luar_sistem', v_lama.transaksi_luar_sistem) end,
                           jsonb_build_object('biaya', v_biaya, 'transaksi_luar_sistem', p_transaksi_luar_sistem), null);
end
$$;

create function api_v1.simpan_survei(p_periode date, p_wilayah smallint, p_sampel int, p_paham int, p_pelaksana text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('survei.isi');
  p date := inti.periode_sah(p_periode);
  v_lama inti.survei_transparansi;
begin
  if not exists (select 1 from inti.wilayah where id = p_wilayah) or not inti.wilayah_boleh(u, p_wilayah) then
    perform inti.galat('input_tidak_valid:wilayah');
  end if;
  if p_sampel is null or p_sampel < 1 or p_sampel > 10000 or p_paham is null or p_paham < 0 or p_paham > p_sampel then
    perform inti.galat('input_tidak_valid:sampel');
  end if;
  if length(btrim(coalesce(p_pelaksana, ''))) not between 3 and 120 then
    perform inti.galat('input_tidak_valid:pelaksana');
  end if;
  if exists (select 1 from inti.data_bulanan where periode = p and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  select * into v_lama from inti.survei_transparansi where periode = p and wilayah_id = p_wilayah;
  insert into inti.survei_transparansi (periode, wilayah_id, sampel, paham, pelaksana, dicatat_oleh)
  values (p, p_wilayah, p_sampel, p_paham, btrim(p_pelaksana), u.id)
  on conflict (periode, wilayah_id) do update set sampel = excluded.sampel, paham = excluded.paham, pelaksana = excluded.pelaksana,
                                                 dicatat_oleh = u.id, dicatat_pada = now();
  perform inti.catat_audit(u.id, 'simpan_survei', 'data_bulanan', p::text || ':' || p_wilayah,
                           case when v_lama.periode is null then null
                                else jsonb_build_object('sampel', v_lama.sampel, 'paham', v_lama.paham) end,
                           jsonb_build_object('wilayah_id', p_wilayah, 'sampel', p_sampel, 'paham', p_paham, 'pelaksana', btrim(p_pelaksana)), null);
end
$$;

-- Sistem memilih acak (pengguna hanya memicu, tidak memilih). Sekali per periode; batch terkirim di periode itu.
create function api_v1.ambil_sampel_telusur(p_periode date) returns int
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.isi');
  p date := inti.periode_sah(p_periode);
  v_n int;
begin
  if exists (select 1 from inti.data_bulanan where periode = p and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  if exists (select 1 from inti.uji_telusur where periode = p) then
    perform inti.galat('sampel_sudah_ada');
  end if;
  insert into inti.uji_telusur (periode, batch_id, urutan)
  select p, x.id, row_number() over ()
    from (select id from inti.batch where status = 'dikirim' and date_trunc('month', tanggal_kirim)::date = p
           order by random() limit 30) x;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    perform inti.galat('tidak_ada_batch');
  end if;
  perform inti.catat_audit(u.id, 'ambil_sampel_telusur', 'data_bulanan', p::text, null, jsonb_build_object('jumlah', v_n), null);
  return v_n;
end
$$;

-- Petugas mutu mencatat hasil uji telusur dari HP (antrean, bisa tanpa sinyal). Boleh diulang sampai periode dikunci.
create function inti.proses_uji_telusur(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_periode date := (j ->> 'periode')::date;
  v_batch uuid := (j ->> 'batch_id')::uuid;
  v_ya boolean := (j ->> 'tertelusur')::boolean;
  v_catatan text := left(nullif(btrim(j ->> 'catatan'), ''), 300);
  v_lama inti.uji_telusur;
begin
  select ut.* into v_lama from inti.uji_telusur ut join inti.batch b on b.id = ut.batch_id
   where ut.periode = v_periode and ut.batch_id = v_batch and b.wilayah_id = u.wilayah_id for update of ut;
  if v_lama.batch_id is null then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  if v_ya is null then
    perform inti.galat('input_tidak_valid:tertelusur');
  end if;
  if not v_ya and length(coalesce(v_catatan, '')) < 3 then
    perform inti.galat('input_tidak_valid:catatan');
  end if;
  if exists (select 1 from inti.data_bulanan where periode = v_periode and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  update inti.uji_telusur set tertelusur = v_ya, catatan = v_catatan, dicek_oleh = u.id, dicek_pada = p_waktu
   where periode = v_periode and batch_id = v_batch;
  perform inti.catat_audit(u.id, 'uji_telusur', 'data_bulanan', v_periode::text || ':' || v_batch,
                           case when v_lama.tertelusur is null then null else jsonb_build_object('tertelusur', v_lama.tertelusur) end,
                           jsonb_build_object('tertelusur', v_ya, 'catatan', v_catatan), null);
  return '{}'::jsonb;
end
$$;

-- Data HP mutu: sampel uji telusur 2 periode terakhir di wilayahnya, dengan rantai transaksi → petani (tersamar) → desa & lahan.
create function inti.data_telusur(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('uji_telusur', (select coalesce(jsonb_agg(jsonb_build_object(
      'periode', ut.periode, 'batch_id', b.id, 'kode', b.kode, 'komoditas', b.komoditas, 'kelas', b.kelas,
      'tanggal_kirim', b.tanggal_kirim, 'tujuan', b.tujuan, 'tertelusur', ut.tertelusur, 'catatan', ut.catatan,
      'terkunci', coalesce((select terkunci from inti.data_bulanan d where d.periode = ut.periode), false),
      'transaksi', (select coalesce(jsonb_agg(jsonb_build_object(
                       'kode_struk', tb.kode_struk, 'berat_gram', tb.berat_gram,
                       'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                       'petani', inti.samarkan_nama(pt.nama), 'petani_kode', pt.kode, 'desa', pt.desa,
                       'lahan_ha', (select sum(l.luas_ha) from inti.lahan l where l.petani_id = pt.id and l.komoditas = tb.komoditas))
                       order by tb.kode_struk), '[]'::jsonb)
                      from inti.batch_transaksi bt join inti.transaksi_berlaku tb on tb.id = bt.transaksi_id
                      join inti.petani pt on pt.id = tb.petani_id
                     where bt.batch_id = b.id)) order by ut.periode desc, ut.urutan), '[]'::jsonb)
    from inti.uji_telusur ut join inti.batch b on b.id = ut.batch_id
   where b.wilayah_id = u.wilayah_id and ut.periode >= inti.bulan_ini() - interval '1 month'))
$$;

create function api_v1.kunci_data_bulanan(p_periode date, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.kunci');
  p date := inti.periode_sah(p_periode);
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if p >= inti.bulan_ini() then
    perform inti.galat('periode_belum_selesai');
  end if;
  if exists (select 1 from inti.data_bulanan where periode = p and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  insert into inti.data_bulanan (periode, diubah_oleh) values (p, u.id) on conflict (periode) do nothing;
  update inti.data_bulanan set terkunci = true, dikunci_oleh = u.id, dikunci_pada = now() where periode = p;
  perform inti.catat_audit(u.id, 'kunci_data_bulanan', 'data_bulanan', p::text, null, inti.ringkasan_bulanan(p), v_alasan);
end
$$;

-- Koreksi setelah terkunci: hanya biaya, transaksi luar sistem, dan survei; alasan wajib; sebelum/sesudah tercatat.
create function api_v1.koreksi_data_bulanan(p_periode date, p_biaya jsonb, p_transaksi_luar_sistem int, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.kunci');
  p date := inti.periode_sah(p_periode);
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_biaya jsonb := inti.biaya_sah(p_biaya);
  v_lama inti.data_bulanan;
begin
  select * into v_lama from inti.data_bulanan where periode = p for update;
  if not coalesce(v_lama.terkunci, false) then
    perform inti.galat('periode_belum_terkunci');
  end if;
  if p_transaksi_luar_sistem is not null and (p_transaksi_luar_sistem < 0 or p_transaksi_luar_sistem > 1000000) then
    perform inti.galat('input_tidak_valid:transaksi_luar_sistem');
  end if;
  perform set_config('inti.koreksi_bulanan', 'ya', true);
  update inti.data_bulanan set biaya = v_biaya, transaksi_luar_sistem = p_transaksi_luar_sistem, diubah_oleh = u.id, diubah_pada = now()
   where periode = p;
  perform set_config('inti.koreksi_bulanan', '', true);
  perform inti.catat_audit(u.id, 'koreksi_data_bulanan', 'data_bulanan', p::text,
                           jsonb_build_object('biaya', v_lama.biaya, 'transaksi_luar_sistem', v_lama.transaksi_luar_sistem),
                           jsonb_build_object('biaya', v_biaya, 'transaksi_luar_sistem', p_transaksi_luar_sistem), v_alasan);
end
$$;

create function api_v1.simpan_mov_dasar(p_kunci text, p_nilai numeric, p_sumber text, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.kunci');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_lama inti.mov_dasar;
begin
  select * into v_lama from inti.mov_dasar where kunci = p_kunci for update;
  if v_lama.kunci is null then
    perform inti.galat('input_tidak_valid:kunci');
  end if;
  if p_nilai is null or p_nilai < 0 or (p_kunci <> 'biaya_per_transaksi_rp' and p_kunci <> 'hari_bayar' and p_nilai > 100)
     or p_nilai > 100000000 then
    perform inti.galat('input_tidak_valid:nilai');
  end if;
  if length(btrim(coalesce(p_sumber, ''))) not between 3 and 200 then
    perform inti.galat('input_tidak_valid:sumber');
  end if;
  update inti.mov_dasar set nilai = p_nilai, sumber = btrim(p_sumber), diubah_oleh = u.id, diubah_pada = now() where kunci = p_kunci;
  perform inti.catat_audit(u.id, 'simpan_mov_dasar', 'data_bulanan', p_kunci,
                           jsonb_build_object('nilai', v_lama.nilai, 'sumber', v_lama.sumber),
                           jsonb_build_object('nilai', p_nilai, 'sumber', btrim(p_sumber)), v_alasan);
end
$$;

create or replace function inti.izin_jenis_antrean(p_jenis text) returns text
language sql immutable set search_path = '' as $$
  select case p_jenis
    when 'petani_daftar' then 'petani.daftar'
    when 'petani_ubah_kontak' then 'petani.ubah_kontak'
    when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
    when 'transaksi' then 'transaksi.catat'
    when 'cetak_struk' then 'transaksi.catat'
    when 'slip' then 'transaksi.catat'
    when 'koreksi_ajukan' then 'koreksi.ajukan'
    when 'koreksi_tarik' then 'koreksi.ajukan'
    when 'penerimaan' then 'stok.kelola'
    when 'mutasi_keluar' then 'stok.kelola'
    when 'opname' then 'opname.kelola'
    when 'serah_tunai' then 'bayar.serah_tunai'
    when 'nota_kertas' then 'nota_kertas.input'
    when 'cocok_nota' then 'nota_kertas.input'
    when 'cek_grading' then 'grading.cek'
    when 'batch_simpan' then 'batch.kelola'
    when 'batch_kirim' then 'batch.kelola'
    when 'batch_batal' then 'batch.kelola'
    when 'penerimaan_pembeli' then 'penerimaan.catat'
    when 'uji_telusur' then 'telusur.uji'
  end
$$;

create or replace function inti.proses_item_antrean(u inti.pengguna, p_jenis text, p_isi jsonb, p_id uuid, p_waktu timestamptz,
                                                    p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
begin
  return case p_jenis
    when 'petani_daftar' then inti.proses_petani_daftar(u, p_isi, p_waktu)
    when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, p_isi)
    when 'petani_ajukan' then inti.proses_petani_ajukan(u, p_isi)
    when 'transaksi' then inti.proses_transaksi(u, p_isi, p_waktu, p_perangkat)
    when 'cetak_struk' then inti.proses_cetak_struk(u, p_isi, p_waktu)
    when 'slip' then inti.proses_slip(u, p_isi, p_id, p_waktu)
    when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, p_isi, p_waktu)
    when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, p_isi)
    when 'penerimaan' then inti.proses_penerimaan(u, p_isi, p_waktu)
    when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, p_isi, p_waktu)
    when 'opname' then inti.proses_opname(u, p_isi, p_waktu)
    when 'serah_tunai' then inti.proses_serah_tunai(u, p_isi, p_waktu)
    when 'nota_kertas' then inti.proses_nota_kertas(u, p_isi, p_waktu, p_perangkat)
    when 'cocok_nota' then inti.proses_cocok_nota(u, p_isi, p_waktu)
    when 'cek_grading' then inti.proses_cek_grading(u, p_isi, p_waktu, p_perangkat)
    when 'batch_simpan' then inti.proses_batch_simpan(u, p_isi, p_waktu)
    when 'batch_kirim' then inti.proses_batch_kirim(u, p_isi, p_waktu)
    when 'batch_batal' then inti.proses_batch_batal(u, p_isi)
    when 'penerimaan_pembeli' then inti.proses_penerimaan_pembeli(u, p_isi, p_waktu)
    when 'uji_telusur' then inti.proses_uji_telusur(u, p_isi, p_waktu)
  end;
end
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'transaksi.catat') then inti.data_slip_pengumpul(u)
                 else jsonb_build_object('slip', '[]'::jsonb, 'ringkasan_bulanan', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'nota_kertas.input') then inti.data_nota_gudang(u)
                 else jsonb_build_object('akhir_nota_kertas', inti.akhir_nota_kertas(), 'pengumpul_wilayah', '[]'::jsonb,
                                         'nota_kertas', '[]'::jsonb, 'nota_dipakai', '[]'::jsonb, 'perlu_cocok', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'grading.cek') then inti.data_mutu(u)
                 else jsonb_build_object('cek_grading', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'batch.kelola') or inti.punya_izin(u.id, 'batch.baca') then inti.data_batch(u)
                 else jsonb_build_object('batch', '[]'::jsonb, 'siap_batch', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'penerimaan.catat') then inti.data_penerimaan_pembeli(u)
                 else jsonb_build_object('penerimaan_pembeli', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'telusur.uji') then inti.data_telusur(u)
                 else jsonb_build_object('uji_telusur', '[]'::jsonb) end;
end
$$;

create or replace function inti.izin_ekspor(p_daftar text) returns table (izin text[], objek text)
language sql immutable set search_path = '' as $$
  select x.izin, x.objek from (values
    ('petani',             array['petani.baca_semua'],                  'petani'),
    ('transaksi',          array['transaksi.baca_semua'],               'transaksi'),
    ('stok',               array['stok.baca'],                          'mutasi_stok'),
    ('mutasi_stok',        array['stok.baca'],                          'mutasi_stok'),
    ('opname',             array['stok.baca'],                          'opname'),
    ('tagihan',            array['bayar.kelola'],                       'pembayaran'),
    ('pembayaran',         array['bayar.kelola'],                       'pembayaran'),
    ('hasil_impor_mutasi', array['bayar.kelola'],                       'pembayaran'),
    ('fee',                array['fee.kelola'],                         'fee'),
    ('rinci_fee',          array['fee.kelola'],                         'fee'),
    ('harga',              array['harga.baca'],                         'harga_acuan'),
    ('aduan',              array['aduan.kelola', 'aduan.baca_bayar'],   'aduan'),
    ('audit',              array['audit.baca'],                         'audit'),
    ('pengguna',           array['pengguna.kelola'],                    'pengguna'),
    ('monitor_sinkron',    array['perangkat.kelola'],                   'perangkat'),
    ('kiriman_ditolak',    array['perangkat.kelola'],                   'perangkat'),
    ('perangkat_cadangan', array['perangkat.kelola'],                   'perangkat'),
    ('grading',            array['dasbor.baca'],                        'transaksi'),
    ('batch',              array['batch.baca'],                         'batch'),
    ('rinci_batch',        array['batch.baca'],                         'batch'),
    ('data_bulanan',       array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan'),
    ('uji_telusur',        array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan')
  ) as x (daftar, izin, objek)
  where x.daftar = p_daftar
$$;

create or replace function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan',
                                               'pembayaran', 'fee', 'batch', 'data_bulanan')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname', 'data_bulanan')
             when 'pendamping' then (p_objek = 'petani' and p_aksi <> 'baca_rekening') or p_objek = 'aduan'
                                    or (p_objek = 'data_bulanan' and p_aksi = 'simpan_survei')
             else false
           end)
$$;

revoke execute on function inti.kunci_periode(), inti.bulan_ini(), inti.periode_sah(date), inti.wajib_salah_satu(text[]),
  inti.batch_terlacak(uuid), inti.ringkasan_bulanan(date), inti.biaya_sah(jsonb),
  inti.proses_uji_telusur(inti.pengguna, jsonb, timestamptz), inti.data_telusur(inti.pengguna)
  from public;
revoke execute on function api_v1.data_bulanan(date), api_v1.daftar_data_bulanan(), api_v1.simpan_data_bulanan(date, jsonb, int, text),
  api_v1.simpan_survei(date, smallint, int, int, text), api_v1.ambil_sampel_telusur(date), api_v1.kunci_data_bulanan(date, text),
  api_v1.koreksi_data_bulanan(date, jsonb, int, text), api_v1.simpan_mov_dasar(text, numeric, text, text)
  from public, anon, authenticated, service_role;
grant execute on function api_v1.data_bulanan(date), api_v1.daftar_data_bulanan(), api_v1.simpan_data_bulanan(date, jsonb, int, text),
  api_v1.simpan_survei(date, smallint, int, int, text), api_v1.ambil_sampel_telusur(date), api_v1.kunci_data_bulanan(date, text),
  api_v1.koreksi_data_bulanan(date, jsonb, int, text), api_v1.simpan_mov_dasar(text, numeric, text, text)
  to authenticated;

-- ===== migrations\20261218002300_r3_dasbor_mov.sql =====
-- Rilis 3, langkah 5: Dasbor 7 indikator MOV (F14; laporan Soal 1c, Gate 4 "angka dasbor sama dengan rekonsiliasi").
--  * Tiap indikator dihitung per bulan dari sumber yang sama dengan halaman rekonsiliasinya:
--      selisih stok   = opname bulanan yang sudah ditandatangani keuangan (penyesuaian yang dibukukan ÷ stok sistem saat ttd)
--      waktu bayar    = rata-rata hari dari transaksi sampai lunas, untuk pembayaran yang lunas di bulan itu
--      penolakan mutu = (turun kelas + ditolak) ÷ berat kirim, batch terkirim bulan itu yang sudah dinilai pembeli
--      cakupan, ketertelusuran, transparansi harga, indeks biaya = data bulanan (P15)
--  * Target dari laporan (3 bulan & 6 bulan) tetap di kode; mengubahnya = migrasi baru (keputusan board).
--  * Saat admin mengunci bulan, angka indikator dibekukan (snapshot) supaya dasbor tidak berubah diam-diam.

alter table inti.data_bulanan add column indikator jsonb;

create function inti.indikator_mov(p date) returns jsonb
language sql stable set search_path = '' as $$
  with r as (select inti.ringkasan_bulanan(p) j),
  op as (
    select o.id, (select coalesce(sum((b ->> 'fisik_gram')::bigint), 0) from jsonb_array_elements(o.baris) b) fisik,
           (select coalesce(sum(m.berat_gram), 0) from inti.mutasi_stok m where m.rujukan = 'opname:' || o.id and m.jenis = 'penyesuaian') sel,
           (select coalesce(sum(abs(m.berat_gram)), 0) from inti.mutasi_stok m where m.rujukan = 'opname:' || o.id and m.jenis = 'penyesuaian') sel_abs
      from inti.opname o where o.mode = 'bulanan' and o.status = 'terkunci' and o.periode = p),
  bay as (
    select extract(epoch from (b.dibayar_pada - t.waktu_perangkat)) / 86400 hari
      from inti.bayar b join inti.bayar_transaksi bt on bt.bayar_id = b.id join inti.transaksi t on t.id = bt.transaksi_id
     where b.status = 'dibayar' and date_trunc('month', inti.tanggal_lokal(b.dibayar_pada, t.wilayah_id))::date = p),
  tol as (
    select b.berat_kirim_gram kirim, pp.turun_kelas_gram turun, pp.ditolak_gram tolak, pp.alasan
      from inti.batch b join inti.penerimaan_pembeli_berlaku pp on pp.batch_id = b.id
     where b.status = 'dikirim' and date_trunc('month', b.tanggal_kirim)::date = p),
  d as (select kunci, nilai from inti.mov_dasar),
  v as (
    select 'selisih_stok_persen' kunci, 'Selisih stok' nama, '%' satuan, 'turun' arah,
           (select case when sum(fisik - sel) > 0 then round(sum(sel_abs) * 100.0 / sum(fisik - sel), 1) end from op) nilai,
           8::numeric t3, 5::numeric t6,
           (select count(*) from op) n, 'opname ditandatangani keuangan' basis, 'Stok & opname' halaman
    union all
    select 'hari_bayar', 'Waktu bayar ke petani', 'hari', 'turun',
           (select round(avg(hari)::numeric, 1) from bay), 8, 5,
           (select count(*) from bay), 'transaksi lunas bulan ini', 'Pembayaran'
    union all
    select 'penolakan_persen', 'Penolakan mutu oleh pembeli', '%', 'turun',
           (select case when sum(kirim) > 0 then round(sum(turun + tolak) * 100.0 / sum(kirim), 1) end from tol), 12, 10,
           (select count(*) from tol), 'batch dinilai pembeli', 'Batch'
    union all
    select 'cakupan_persen', 'Transaksi lewat aplikasi', '%', 'naik',
           (select (j ->> 'cakupan_persen')::numeric from r), 60, 80,
           (select (j ->> 'transaksi_aplikasi')::bigint + (j ->> 'transaksi_kertas')::bigint
                   + coalesce((j ->> 'transaksi_luar_sistem')::bigint, 0) from r),
           'transaksi (aplikasi + kertas + luar sistem)', 'Data bulanan'
    union all
    select 'telusur_persen', 'Batch tertelusur ke petani & lahan', '%', 'naik',
           (select (j ->> 'telusur_persen')::numeric from r), 70, 90,
           (select (j ->> 'telusur_dicek')::bigint from r), 'batch sampel dicek mutu', 'Data bulanan'
    union all
    select 'paham_harga_persen', 'Petani paham harga (survei)', '%', 'naik',
           (select (j ->> 'paham_persen')::numeric from r),
           (select nilai + 20 from d where kunci = 'paham_harga_persen'), 75,
           (select (j ->> 'survei_sampel')::bigint from r), 'responden survei', 'Data bulanan'
    union all
    select 'biaya_per_transaksi_rp', 'Indeks biaya per transaksi', 'indeks', 'turun',
           (select (j ->> 'indeks_biaya')::numeric from r), 110, 100,
           (select (j ->> 'transaksi_aplikasi')::bigint + (j ->> 'transaksi_kertas')::bigint from r),
           'transaksi; awal = 100', 'Data bulanan')
  select jsonb_agg(jsonb_build_object(
           'kunci', v.kunci, 'nama', v.nama, 'satuan', v.satuan, 'arah', v.arah, 'nilai', v.nilai,
           'dasar', case when v.kunci = 'biaya_per_transaksi_rp' then case when d.nilai is null then null else 100 end else d.nilai end,
           'target_3', v.t3, 'target_6', v.t6, 'n', v.n, 'basis', v.basis, 'halaman', v.halaman,
           'status', case when v.nilai is null then 'tanpa_data'
                          when (v.arah = 'turun' and v.nilai <= v.t6) or (v.arah = 'naik' and v.nilai >= v.t6) then 'tercapai_6'
                          when v.t3 is not null and ((v.arah = 'turun' and v.nilai <= v.t3) or (v.arah = 'naik' and v.nilai >= v.t3)) then 'tercapai_3'
                          else 'belum' end,
           'pareto', case when v.kunci = 'penolakan_persen' then
                       (select coalesce(jsonb_agg(jsonb_build_object('kategori', k, 'gram', g) order by g desc), '[]'::jsonb)
                          from (select e.key k, sum((e.value)::text::numeric)::bigint g from tol, jsonb_each(tol.alasan) e group by e.key) x) end)
         order by array_position(array['selisih_stok_persen', 'hari_bayar', 'penolakan_persen', 'cakupan_persen', 'telusur_persen',
                                       'paham_harga_persen', 'biaya_per_transaksi_rp'], v.kunci))
    from v left join d on d.kunci = v.kunci
$$;

-- Bulan terkunci memakai snapshot; bulan terbuka dihitung saat ini.
create function inti.indikator_mov_tetap(p date) returns jsonb
language sql stable set search_path = '' as $$
  select coalesce((select indikator from inti.data_bulanan where periode = p and terkunci and indikator is not null), inti.indikator_mov(p))
$$;

create function api_v1.dasbor_mov(p_periode date default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  p date;
begin
  perform inti.wajib_izin('dasbor.baca');
  p := inti.periode_sah(coalesce(p_periode, (inti.bulan_ini() - interval '1 month')::date));
  return jsonb_build_object(
    'periode', p,
    'berjalan', p = inti.bulan_ini(),
    'terkunci', coalesce((select terkunci from inti.data_bulanan where periode = p), false),
    'dikunci_pada', (select dikunci_pada from inti.data_bulanan where periode = p),
    'indikator', inti.indikator_mov_tetap(p),
    'tren', (select jsonb_agg(jsonb_build_object(
                      'periode', g::date,
                      'terkunci', coalesce((select terkunci from inti.data_bulanan where periode = g::date), false),
                      'nilai', (select jsonb_object_agg(x ->> 'kunci', x -> 'nilai') from jsonb_array_elements(inti.indikator_mov_tetap(g::date)) x))
                    order by g)
               from generate_series(greatest(p - interval '5 months', inti.bulan_ini() - interval '24 months'), p, interval '1 month') g));
end
$$;

-- Data bulanan ikut menampilkan indikator (dialog kunci menyebut yang belum ada datanya).
create or replace function api_v1.data_bulanan(p_periode date) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_salah_satu(array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi']);
  p date := inti.periode_sah(p_periode);
begin
  return inti.ringkasan_bulanan(p) || jsonb_build_object(
    'survei', (select coalesce(jsonb_agg(jsonb_build_object(
                 'wilayah_id', w.id, 'kecamatan', w.kecamatan, 'gudang', w.gudang,
                 'sampel', s.sampel, 'paham', s.paham, 'pelaksana', s.pelaksana,
                 'boleh_isi', inti.punya_izin(u.id, 'survei.isi', 'web') and inti.wilayah_boleh(u, w.id)) order by w.id), '[]'::jsonb)
                 from inti.wilayah w left join inti.survei_transparansi s on s.wilayah_id = w.id and s.periode = p),
    'telusur', (select coalesce(jsonb_agg(jsonb_build_object(
                  'batch_id', b.id, 'kode', b.kode, 'gudang', w.gudang, 'komoditas', b.komoditas, 'kelas', b.kelas,
                  'tanggal_kirim', b.tanggal_kirim, 'jumlah_transaksi', (select count(*) from inti.batch_transaksi x where x.batch_id = b.id),
                  'terlacak_sistem', inti.batch_terlacak(b.id), 'tertelusur', ut.tertelusur, 'catatan', ut.catatan,
                  'dicek_oleh', (select nama from inti.pengguna where id = ut.dicek_oleh), 'dicek_pada', ut.dicek_pada) order by ut.urutan), '[]'::jsonb)
                  from inti.uji_telusur ut join inti.batch b on b.id = ut.batch_id join inti.wilayah w on w.id = b.wilayah_id
                 where ut.periode = p),
    'batch_dikirim', (select count(*) from inti.batch where status = 'dikirim' and date_trunc('month', tanggal_kirim)::date = p),
    'dasar', (select jsonb_object_agg(kunci, jsonb_build_object('nilai', nilai, 'sumber', sumber, 'diubah_pada', diubah_pada)) from inti.mov_dasar),
    'indikator_tanpa_data', (select coalesce(jsonb_agg(x ->> 'nama'), '[]'::jsonb)
                               from jsonb_array_elements(inti.indikator_mov_tetap(p)) x where x ->> 'status' = 'tanpa_data'),
    'boleh', jsonb_build_object('isi', inti.punya_izin(u.id, 'data_bulanan.isi', 'web'),
                                'kunci', inti.punya_izin(u.id, 'data_bulanan.kunci', 'web'),
                                'survei', inti.punya_izin(u.id, 'survei.isi', 'web')));
end
$$;

-- Kunci & koreksi membekukan angka indikator bulan itu.
create or replace function api_v1.kunci_data_bulanan(p_periode date, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.kunci');
  p date := inti.periode_sah(p_periode);
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_ind jsonb;
begin
  if p >= inti.bulan_ini() then
    perform inti.galat('periode_belum_selesai');
  end if;
  if exists (select 1 from inti.data_bulanan where periode = p and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  insert into inti.data_bulanan (periode, diubah_oleh) values (p, u.id) on conflict (periode) do nothing;
  v_ind := inti.indikator_mov(p);
  update inti.data_bulanan set terkunci = true, dikunci_oleh = u.id, dikunci_pada = now(), indikator = v_ind where periode = p;
  perform inti.catat_audit(u.id, 'kunci_data_bulanan', 'data_bulanan', p::text, null,
                           inti.ringkasan_bulanan(p) || jsonb_build_object('indikator', v_ind), v_alasan);
end
$$;

create or replace function api_v1.koreksi_data_bulanan(p_periode date, p_biaya jsonb, p_transaksi_luar_sistem int, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.kunci');
  p date := inti.periode_sah(p_periode);
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_biaya jsonb := inti.biaya_sah(p_biaya);
  v_lama inti.data_bulanan;
begin
  select * into v_lama from inti.data_bulanan where periode = p for update;
  if not coalesce(v_lama.terkunci, false) then
    perform inti.galat('periode_belum_terkunci');
  end if;
  if p_transaksi_luar_sistem is not null and (p_transaksi_luar_sistem < 0 or p_transaksi_luar_sistem > 1000000) then
    perform inti.galat('input_tidak_valid:transaksi_luar_sistem');
  end if;
  perform set_config('inti.koreksi_bulanan', 'ya', true);
  update inti.data_bulanan set biaya = v_biaya, transaksi_luar_sistem = p_transaksi_luar_sistem, diubah_oleh = u.id, diubah_pada = now()
   where periode = p;
  update inti.data_bulanan set indikator = inti.indikator_mov(p) where periode = p;
  perform set_config('inti.koreksi_bulanan', '', true);
  perform inti.catat_audit(u.id, 'koreksi_data_bulanan', 'data_bulanan', p::text,
                           jsonb_build_object('biaya', v_lama.biaya, 'transaksi_luar_sistem', v_lama.transaksi_luar_sistem,
                                              'indikator', v_lama.indikator),
                           jsonb_build_object('biaya', v_biaya, 'transaksi_luar_sistem', p_transaksi_luar_sistem,
                                              'indikator', (select indikator from inti.data_bulanan where periode = p)), v_alasan);
end
$$;

create or replace function inti.izin_ekspor(p_daftar text) returns table (izin text[], objek text)
language sql immutable set search_path = '' as $$
  select x.izin, x.objek from (values
    ('petani',             array['petani.baca_semua'],                  'petani'),
    ('transaksi',          array['transaksi.baca_semua'],               'transaksi'),
    ('stok',               array['stok.baca'],                          'mutasi_stok'),
    ('mutasi_stok',        array['stok.baca'],                          'mutasi_stok'),
    ('opname',             array['stok.baca'],                          'opname'),
    ('tagihan',            array['bayar.kelola'],                       'pembayaran'),
    ('pembayaran',         array['bayar.kelola'],                       'pembayaran'),
    ('hasil_impor_mutasi', array['bayar.kelola'],                       'pembayaran'),
    ('fee',                array['fee.kelola'],                         'fee'),
    ('rinci_fee',          array['fee.kelola'],                         'fee'),
    ('harga',              array['harga.baca'],                         'harga_acuan'),
    ('aduan',              array['aduan.kelola', 'aduan.baca_bayar'],   'aduan'),
    ('audit',              array['audit.baca'],                         'audit'),
    ('pengguna',           array['pengguna.kelola'],                    'pengguna'),
    ('monitor_sinkron',    array['perangkat.kelola'],                   'perangkat'),
    ('kiriman_ditolak',    array['perangkat.kelola'],                   'perangkat'),
    ('perangkat_cadangan', array['perangkat.kelola'],                   'perangkat'),
    ('grading',            array['dasbor.baca'],                        'transaksi'),
    ('batch',              array['batch.baca'],                         'batch'),
    ('rinci_batch',        array['batch.baca'],                         'batch'),
    ('data_bulanan',       array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan'),
    ('uji_telusur',        array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan'),
    ('dasbor_mov',         array['dasbor.baca'],                        'data_bulanan')
  ) as x (daftar, izin, objek)
  where x.daftar = p_daftar
$$;

revoke execute on function inti.indikator_mov(date), inti.indikator_mov_tetap(date) from public;
revoke execute on function api_v1.dasbor_mov(date) from public, anon, authenticated, service_role;
grant execute on function api_v1.dasbor_mov(date) to authenticated;

-- ===== migrations\20261218002400_r3_portal_eksportir.sql =====
-- Rilis 3, langkah 6: Portal baca-saja untuk pembeli & eksportir (P6; dokumen v3.3 "Portal verifikasi", Could).
--  * Publik (tanpa akun): ketik/pindai kode batch dari label QR (NRB1:KODE) → asal batch sampai desa & luas lahan.
--  * Tanpa nama lengkap & kontak petani (nama disamarkan, tanpa HP/rekening/kode anggota); tidak ada daftar semua batch.
--  * Hanya batch yang sudah dikirim; dibatasi 30 percobaan per IP per 10 menit (sama dengan cek struk).

create function inti.kode_batch_bersih(p text) returns text
language sql immutable set search_path = '' as $$
  select upper(regexp_replace(regexp_replace(coalesce(p, ''), '^\s*NRB1:', '', 'i'), '[^A-Za-z0-9]', '', 'g'))
$$;

create function api_v1.telusur_batch(p_kode text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_kode text := inti.kode_batch_bersih(p_kode);
  b record;
  v_ada boolean;
begin
  if inti.lewat_batas('telusur_batch', 30, 10) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select x.id, x.kode, x.komoditas, x.kelas, x.tanggal_kirim, x.berat_kirim_gram, x.tujuan, w.kecamatan, w.gudang
    into b
    from inti.batch x join inti.wilayah w on w.id = x.wilayah_id
   where x.kode = v_kode and x.status = 'dikirim';
  v_ada := found;
  perform inti.catat_percobaan('telusur_batch', v_ada);
  if not v_ada then
    return jsonb_build_object('sah', false);
  end if;
  return jsonb_build_object(
    'sah', true, 'kode', b.kode, 'komoditas', b.komoditas, 'kelas', b.kelas, 'tanggal_kirim', b.tanggal_kirim,
    'berat_kirim_gram', b.berat_kirim_gram, 'tujuan', b.tujuan, 'wilayah', b.kecamatan || ' (' || b.gudang || ')',
    'terlacak_sistem', inti.batch_terlacak(b.id),
    'uji_telusur', (select jsonb_build_object('periode', ut.periode, 'tertelusur', ut.tertelusur)
                      from inti.uji_telusur ut where ut.batch_id = b.id and ut.tertelusur is not null
                     order by ut.periode desc limit 1),
    'asal', (select coalesce(jsonb_agg(jsonb_build_object('petani', x.petani, 'desa', x.desa, 'berat_gram', x.berat,
                                                          'transaksi', x.n, 'lahan_ha', x.lahan) order by x.berat desc, x.petani), '[]'::jsonb)
               from (select inti.samarkan_nama(pt.nama) petani, pt.desa, sum(tb.berat_gram) berat, count(*) n,
                            (select sum(l.luas_ha) from inti.lahan l where l.petani_id = pt.id and l.komoditas = b.komoditas) lahan
                       from inti.batch_transaksi bt join inti.transaksi_berlaku tb on tb.id = bt.transaksi_id
                       join inti.petani pt on pt.id = tb.petani_id
                      where bt.batch_id = b.id
                      group by pt.id, pt.nama, pt.desa) x));
end
$$;

revoke execute on function inti.kode_batch_bersih(text) from public;
revoke execute on function api_v1.telusur_batch(text) from public, anon, authenticated, service_role;
grant execute on function api_v1.telusur_batch(text) to anon, authenticated;

-- ===== migrations\20261218002500_data_acuan_r3c.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('petani.tarik_persetujuan'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('grading.cek'),
  ('telusur.uji'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('bayar.serah_tunai'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca'),
  ('survei.isi'),
  ('cadangan.kelola'),
  ('cadangan.baca')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'cadangan.kelola'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'cadangan.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'cadangan.kelola'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'cadangan.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false),
  ('akhir_nota_kertas', '2027-11-17', 'tanggal', null, null, 'Tanggal terakhir nota kertas diterima tanpa pengecualian tertulis manajer', false),
  ('retensi_kontak_bulan', '24', 'bulat', 12, 120, 'Bulan tanpa transaksi sebelum kontak & rekening petani disamarkan', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261218002600_r3_uji_pulih.sql =====
-- Rilis 3, langkah 7: Cadangan & uji pemulihan (dokumen v3.3: cadangan harian, RPO 24 jam, RTO 8 jam, uji pemulihan tiap 3 bulan).
--  * Cadangan dibuat koordinator TI dengan tools/cadangan/cadangan.ps1 (pg_dump harian); uji pulih dengan uji_pulih.ps1.
--  * Hasil uji pemulihan dicatat di web oleh admin (append-only, audit) supaya pengurus bisa memeriksa bukti tanpa akses server.
--  * Status: kapan uji terakhir, apakah durasi pulih ≤ RTO, dan kapan uji berikutnya jatuh tempo.

create table inti.uji_pulih (
  id uuid primary key default gen_random_uuid(),
  waktu_cadangan timestamptz not null,
  tanggal_uji date not null,
  berkas text not null check (length(berkas) between 3 and 200),
  ukuran_mb numeric(10, 2) not null check (ukuran_mb > 0),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  durasi_menit int not null check (durasi_menit between 1 and 10000),
  jumlah_tabel int not null check (jumlah_tabel >= 0),
  jumlah_baris bigint not null check (jumlah_baris >= 0),
  baris_cocok boolean not null,
  berhasil boolean not null,
  catatan text check (catatan is null or length(catatan) <= 500),
  dicatat_oleh uuid not null references inti.pengguna (id),
  dicatat_pada timestamptz not null default now(),
  check ((berhasil and baris_cocok) or length(btrim(coalesce(catatan, ''))) >= 5)
);
alter table inti.uji_pulih enable row level security;
create trigger uji_pulih_append_only before update or delete on inti.uji_pulih for each row execute function inti.tolak_ubah();

-- Target dari dokumen (keputusan proyek; mengubahnya = migrasi baru).
create function inti.target_cadangan() returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('rpo_jam', 24, 'rto_menit', 480, 'interval_bulan', 3)
$$;

create function api_v1.catat_uji_pulih(p_waktu_cadangan timestamptz, p_tanggal_uji date, p_berkas text, p_ukuran_mb numeric,
                                       p_sha256 text, p_durasi_menit int, p_jumlah_tabel int, p_jumlah_baris bigint,
                                       p_baris_cocok boolean, p_berhasil boolean, p_catatan text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('cadangan.kelola');
  v_hari_ini date := inti.tanggal_lokal(now(), null);
  v_id uuid;
  v_catatan text := left(nullif(btrim(p_catatan), ''), 500);
begin
  if p_tanggal_uji is null or p_tanggal_uji > v_hari_ini or p_tanggal_uji < v_hari_ini - 365 then
    perform inti.galat('input_tidak_valid:tanggal_uji');
  end if;
  if p_waktu_cadangan is null or p_waktu_cadangan > now() or inti.tanggal_lokal(p_waktu_cadangan, null) > p_tanggal_uji then
    perform inti.galat('input_tidak_valid:waktu_cadangan');
  end if;
  if length(btrim(coalesce(p_berkas, ''))) not between 3 and 200 then
    perform inti.galat('input_tidak_valid:berkas');
  end if;
  if p_ukuran_mb is null or p_ukuran_mb <= 0 or p_ukuran_mb > 100000 then
    perform inti.galat('input_tidak_valid:ukuran');
  end if;
  if lower(btrim(coalesce(p_sha256, ''))) !~ '^[0-9a-f]{64}$' then
    perform inti.galat('input_tidak_valid:sha256');
  end if;
  if p_durasi_menit is null or p_durasi_menit not between 1 and 10000 then
    perform inti.galat('input_tidak_valid:durasi');
  end if;
  if p_jumlah_tabel is null or p_jumlah_tabel < 0 or p_jumlah_baris is null or p_jumlah_baris < 0 then
    perform inti.galat('input_tidak_valid:jumlah');
  end if;
  if p_berhasil is null or p_baris_cocok is null then
    perform inti.galat('input_tidak_valid:hasil');
  end if;
  if not (p_berhasil and p_baris_cocok) and length(coalesce(v_catatan, '')) < 5 then
    perform inti.galat('input_tidak_valid:catatan');
  end if;
  insert into inti.uji_pulih (waktu_cadangan, tanggal_uji, berkas, ukuran_mb, sha256, durasi_menit, jumlah_tabel, jumlah_baris,
                              baris_cocok, berhasil, catatan, dicatat_oleh)
  values (p_waktu_cadangan, p_tanggal_uji, btrim(p_berkas), round(p_ukuran_mb, 2), lower(btrim(p_sha256)), p_durasi_menit,
          p_jumlah_tabel, p_jumlah_baris, p_baris_cocok, p_berhasil, v_catatan, u.id)
  returning id into v_id;
  perform inti.catat_audit(u.id, 'catat_uji_pulih', 'cadangan', v_id::text, null,
                           jsonb_build_object('tanggal_uji', p_tanggal_uji, 'berkas', btrim(p_berkas), 'durasi_menit', p_durasi_menit,
                                              'berhasil', p_berhasil, 'baris_cocok', p_baris_cocok), null);
  return v_id;
end
$$;

create function api_v1.status_cadangan() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  t jsonb := inti.target_cadangan();
  v_hari_ini date := inti.tanggal_lokal(now(), null);
  v_lulus inti.uji_pulih;
begin
  perform inti.wajib_salah_satu(array['cadangan.baca', 'cadangan.kelola']);
  select * into v_lulus from inti.uji_pulih where berhasil and baris_cocok order by tanggal_uji desc, dicatat_pada desc limit 1;
  return jsonb_build_object(
    'target', t,
    'lulus_terakhir', case when v_lulus.id is null then null else to_jsonb(v_lulus) - 'dicatat_oleh' end,
    'jatuh_tempo', case when v_lulus.id is null then null
                        else (v_lulus.tanggal_uji + make_interval(months => (t ->> 'interval_bulan')::int))::date end,
    'terlambat', v_lulus.id is null or v_lulus.tanggal_uji + make_interval(months => (t ->> 'interval_bulan')::int) < v_hari_ini,
    'rto_terpenuhi', case when v_lulus.id is null then null else v_lulus.durasi_menit <= (t ->> 'rto_menit')::int end,
    'riwayat', (select coalesce(jsonb_agg((to_jsonb(x) - 'dicatat_oleh') || jsonb_build_object('pencatat', g.nama)
                                          order by x.tanggal_uji desc, x.dicatat_pada desc), '[]'::jsonb)
                  from inti.uji_pulih x join inti.pengguna g on g.id = x.dicatat_oleh));
end
$$;

create or replace function inti.izin_ekspor(p_daftar text) returns table (izin text[], objek text)
language sql immutable set search_path = '' as $$
  select x.izin, x.objek from (values
    ('petani',             array['petani.baca_semua'],                  'petani'),
    ('transaksi',          array['transaksi.baca_semua'],               'transaksi'),
    ('stok',               array['stok.baca'],                          'mutasi_stok'),
    ('mutasi_stok',        array['stok.baca'],                          'mutasi_stok'),
    ('opname',             array['stok.baca'],                          'opname'),
    ('tagihan',            array['bayar.kelola'],                       'pembayaran'),
    ('pembayaran',         array['bayar.kelola'],                       'pembayaran'),
    ('hasil_impor_mutasi', array['bayar.kelola'],                       'pembayaran'),
    ('fee',                array['fee.kelola'],                         'fee'),
    ('rinci_fee',          array['fee.kelola'],                         'fee'),
    ('harga',              array['harga.baca'],                         'harga_acuan'),
    ('aduan',              array['aduan.kelola', 'aduan.baca_bayar'],   'aduan'),
    ('audit',              array['audit.baca'],                         'audit'),
    ('pengguna',           array['pengguna.kelola'],                    'pengguna'),
    ('monitor_sinkron',    array['perangkat.kelola'],                   'perangkat'),
    ('kiriman_ditolak',    array['perangkat.kelola'],                   'perangkat'),
    ('perangkat_cadangan', array['perangkat.kelola'],                   'perangkat'),
    ('grading',            array['dasbor.baca'],                        'transaksi'),
    ('batch',              array['batch.baca'],                         'batch'),
    ('rinci_batch',        array['batch.baca'],                         'batch'),
    ('data_bulanan',       array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan'),
    ('uji_telusur',        array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan'),
    ('dasbor_mov',         array['dasbor.baca'],                        'data_bulanan'),
    ('uji_pulih',          array['cadangan.baca', 'cadangan.kelola'],   'cadangan')
  ) as x (daftar, izin, objek)
  where x.daftar = p_daftar
$$;

create or replace function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan',
                                               'pembayaran', 'fee', 'batch', 'data_bulanan')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname', 'data_bulanan', 'cadangan')
             when 'pendamping' then (p_objek = 'petani' and p_aksi <> 'baca_rekening') or p_objek = 'aduan'
                                    or (p_objek = 'data_bulanan' and p_aksi = 'simpan_survei')
             else false
           end)
$$;

revoke execute on function inti.target_cadangan() from public;
revoke execute on function api_v1.catat_uji_pulih(timestamptz, date, text, numeric, text, int, int, bigint, boolean, boolean, text),
  api_v1.status_cadangan() from public, anon, authenticated, service_role;
grant execute on function api_v1.catat_uji_pulih(timestamptz, date, text, numeric, text, int, int, bigint, boolean, boolean, text),
  api_v1.status_cadangan() to authenticated;

-- ===== migrations\20261218002700_r3_alamat_portal.sql =====
-- Rilis 3, tambahan: alamat portal eksportir di label QR batch (P6).
--  * QR label tetap "NRB1:KODE" (dibaca aplikasi). Pemindai kamera biasa hanya menampilkan teks itu, jadi label
--    juga menampilkan alamat portal "ALAMAT/?batch=KODE" untuk pembeli/eksportir.
--  * Alamat disimpan di parameter alamat_portal (tipe 'alamat'), diisi admin setelah web dipasang. Kosong = baris
--    alamat tidak tampil di label HP. Web koperasi memakai alamatnya sendiri.

alter table inti.parameter drop constraint parameter_tipe_check;
alter table inti.parameter add constraint parameter_tipe_check check (tipe in ('bulat', 'versi', 'tanggal', 'alamat'));

create or replace function api_v1.ubah_parameter(p_kunci text, p_nilai text, p_alasan text, p_no_keputusan text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('parameter.ubah');
  p inti.parameter;
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_nilai text := btrim(coalesce(p_nilai, ''));
begin
  select * into p from inti.parameter where kunci = p_kunci for update;
  if not found then
    raise exception 'input_tidak_valid:kunci' using errcode = '22023';
  end if;
  if p.tipe = 'bulat' then
    if v_nilai !~ '^[0-9]{1,9}$'
       or (p.min_nilai is not null and v_nilai::int < p.min_nilai)
       or (p.maks_nilai is not null and v_nilai::int > p.maks_nilai) then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
    v_nilai := (v_nilai::int)::text;
  elsif p.tipe = 'tanggal' then
    begin
      if v_nilai !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or v_nilai::date::text <> v_nilai then
        v_nilai := null;
      end if;
    exception when others then
      v_nilai := null;
    end;
    if v_nilai is null then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
  elsif p.tipe = 'alamat' then
    -- Kosong (belum ada) atau https://host[:port][/jalur]; tanpa kueri/fragmen; garis miring akhir dibuang.
    v_nilai := rtrim(v_nilai, '/');
    if v_nilai <> '' and (length(v_nilai) > 100
       or v_nilai !~ '^https?://[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]{1,5})?(/[A-Za-z0-9._~-]+)*$') then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
  elsif v_nilai !~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' then
    raise exception 'input_tidak_valid:nilai' using errcode = '22023';
  end if;
  if p.butuh_keputusan_board and length(btrim(coalesce(p_no_keputusan, ''))) = 0 then
    raise exception 'no_keputusan_wajib' using errcode = '22023';
  end if;
  update inti.parameter
     set nilai = v_nilai, no_keputusan = nullif(btrim(coalesce(p_no_keputusan, '')), ''),
         diubah_oleh = u.id, diubah_pada = now()
   where kunci = p_kunci;
  perform inti.catat_audit(u.id, 'ubah_parameter', 'parameter', p_kunci,
                           jsonb_build_object('nilai', p.nilai, 'no_keputusan', p.no_keputusan),
                           jsonb_build_object('nilai', v_nilai, 'no_keputusan', nullif(btrim(coalesce(p_no_keputusan, '')), '')),
                           v_alasan);
end
$$;

-- ===== migrations\20261218002800_data_acuan_r3d.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('petani.tarik_persetujuan'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('grading.cek'),
  ('telusur.uji'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('bayar.serah_tunai'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca'),
  ('survei.isi'),
  ('cadangan.kelola'),
  ('cadangan.baca')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'cadangan.kelola'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'cadangan.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'cadangan.kelola'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'cadangan.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false),
  ('akhir_nota_kertas', '2027-11-17', 'tanggal', null, null, 'Tanggal terakhir nota kertas diterima tanpa pengecualian tertulis manajer', false),
  ('retensi_kontak_bulan', '24', 'bulat', 12, 120, 'Bulan tanpa transaksi sebelum kontak & rekening petani disamarkan', false),
  ('alamat_portal', '', 'alamat', null, null, 'Alamat web koperasi untuk telusur batch di label QR (kosong = tidak dicetak)', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261218002900_r3_permintaan_penawaran.sql =====
-- Nilai strategis S1–S3 (Perancangan Sistem v2, Bab 14): katalog publik, bukti mutu, permintaan & bukti penawaran.
--  * Publik (tanpa akun): calon pembeli mengirim permintaan penawaran dari katalog dan mendapat kode PPxxxxxxxx sebagai bukti.
--    Dengan kode itu pembeli mengecek status dan, bila koperasi sudah menawarkan, melihat bukti penawaran (harga/kg & masa berlaku).
--  * Kontak pembeli tidak pernah dikembalikan ke publik. Dibatasi laju per IP seperti pengaduan dan cek struk.
--  * Admin (pembeli.kelola) menindaklanjuti: baru -> dihubungi -> penawaran -> sepakat / batal. Setiap langkah diaudit.
--  * Bukti mutu publik hanya dari bulan yang sudah dikunci admin (snapshot dasbor MOV), tanpa harga & stok.

create table inti.permintaan_penawaran (
  id uuid primary key default gen_random_uuid(),
  kode text not null unique check (kode ~ '^PP[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$'),
  perusahaan text not null check (length(perusahaan) between 2 and 120),
  negara text not null check (length(negara) between 2 and 60),
  kontak text not null check (length(kontak) between 5 and 120),
  komoditas text not null references inti.komoditas (kode),
  kelas text not null check (inti.cek_kelas(kelas)),
  jumlah_kg int not null check (jumlah_kg between 50 and 1000000),
  bulan_kirim date not null check (extract(day from bulan_kirim) = 1),
  catatan text check (catatan is null or length(catatan) <= 300),
  status text not null default 'baru' check (status in ('baru', 'dihubungi', 'penawaran', 'sepakat', 'batal')),
  harga_per_kg bigint check (harga_per_kg is null or harga_per_kg > 0),
  berlaku_sampai date,
  catatan_koperasi text check (catatan_koperasi is null or length(catatan_koperasi) <= 300),
  ditawarkan_pada timestamptz,
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz,
  dibuat_pada timestamptz not null default now(),
  check (status not in ('penawaran', 'sepakat') or (harga_per_kg is not null and berlaku_sampai is not null and ditawarkan_pada is not null))
);
alter table inti.permintaan_penawaran enable row level security;

create function inti.kode_permintaan() returns text
language plpgsql volatile set search_path = '' as $$
declare
  v text;
begin
  loop
    select 'PP' || string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
      into v from generate_series(1, 8);
    exit when not exists (select 1 from inti.permintaan_penawaran where kode = v);
  end loop;
  return v;
end
$$;

create function inti.kode_permintaan_bersih(p text) returns text
language sql immutable set search_path = '' as $$
  select upper(regexp_replace(coalesce(p, ''), '[^A-Za-z0-9]', '', 'g'))
$$;

-- Bentuk publik: tanpa kontak & id.
create function inti.permintaan_publik(r inti.permintaan_penawaran) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'kode', r.kode, 'perusahaan', r.perusahaan, 'negara', r.negara, 'komoditas', r.komoditas, 'kelas', r.kelas,
    'jumlah_kg', r.jumlah_kg, 'bulan_kirim', r.bulan_kirim, 'catatan', r.catatan, 'status', r.status, 'dibuat_pada', r.dibuat_pada,
    'penawaran', case when r.status in ('penawaran', 'sepakat') then jsonb_build_object(
        'harga_per_kg', r.harga_per_kg, 'nilai', r.harga_per_kg * r.jumlah_kg, 'berlaku_sampai', r.berlaku_sampai,
        'ditawarkan_pada', r.ditawarkan_pada, 'catatan', r.catatan_koperasi,
        'kedaluwarsa', r.status = 'penawaran' and r.berlaku_sampai < inti.tanggal_lokal(now(), null)) end)
$$;

create function api_v1.kirim_permintaan(p_perusahaan text, p_negara text, p_kontak text, p_komoditas text, p_kelas text,
                                        p_jumlah_kg int, p_bulan_kirim date, p_catatan text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_bulan date := date_trunc('month', p_bulan_kirim)::date;
  r inti.permintaan_penawaran;
begin
  if inti.lewat_batas('permintaan', 5, 60) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  if length(btrim(coalesce(p_perusahaan, ''))) not between 2 and 120 then perform inti.galat('input_tidak_valid:perusahaan'); end if;
  if length(btrim(coalesce(p_negara, ''))) not between 2 and 60 then perform inti.galat('input_tidak_valid:negara'); end if;
  if length(btrim(coalesce(p_kontak, ''))) not between 5 and 120 then perform inti.galat('input_tidak_valid:kontak'); end if;
  if not exists (select 1 from inti.komoditas where kode = p_komoditas) then perform inti.galat('input_tidak_valid:komoditas'); end if;
  if not inti.cek_kelas(p_kelas) then perform inti.galat('input_tidak_valid:kelas'); end if;
  if p_jumlah_kg is null or p_jumlah_kg not between 50 and 1000000 then perform inti.galat('input_tidak_valid:jumlah_kg'); end if;
  if v_bulan is null or v_bulan < inti.bulan_ini() or v_bulan > inti.bulan_ini() + interval '18 months' then
    perform inti.galat('input_tidak_valid:bulan_kirim');
  end if;
  insert into inti.permintaan_penawaran (kode, perusahaan, negara, kontak, komoditas, kelas, jumlah_kg, bulan_kirim, catatan)
  values (inti.kode_permintaan(), btrim(p_perusahaan), btrim(p_negara), btrim(p_kontak), p_komoditas, p_kelas, p_jumlah_kg, v_bulan,
          left(nullif(btrim(p_catatan), ''), 300))
  returning * into r;
  perform inti.catat_percobaan('permintaan', true);
  return inti.permintaan_publik(r);
end
$$;

create function api_v1.cek_permintaan(p_kode text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  r inti.permintaan_penawaran;
begin
  if inti.lewat_batas('cek_permintaan', 30, 10) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select * into r from inti.permintaan_penawaran where kode = inti.kode_permintaan_bersih(p_kode);
  perform inti.catat_percobaan('cek_permintaan', r.id is not null);
  if r.id is null then
    return jsonb_build_object('ada', false);
  end if;
  return jsonb_build_object('ada', true) || inti.permintaan_publik(r);
end
$$;

create function api_v1.daftar_permintaan(p_status text default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('pembeli.kelola');
  return (select coalesce(jsonb_agg(inti.permintaan_publik(x) || jsonb_build_object('id', x.id, 'kontak', x.kontak,
                                                                                    'diubah_pada', x.diubah_pada, 'pengubah', g.nama)
                                    order by (x.status in ('sepakat', 'batal')), x.dibuat_pada desc), '[]'::jsonb)
            from inti.permintaan_penawaran x left join inti.pengguna g on g.id = x.diubah_oleh
           where p_status is null or x.status = p_status);
end
$$;

create function api_v1.tindak_permintaan(p_id uuid, p_status text, p_harga_per_kg bigint default null, p_berlaku_sampai date default null,
                                         p_catatan text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pembeli.kelola');
  r inti.permintaan_penawaran;
  v_hari date := inti.tanggal_lokal(now(), null);
  v_catatan text := left(nullif(btrim(p_catatan), ''), 300);
begin
  select * into r from inti.permintaan_penawaran where id = p_id for update;
  if r.id is null then perform inti.galat('input_tidak_valid:permintaan'); end if;
  if not (r.status, p_status) in (('baru', 'dihubungi'), ('baru', 'penawaran'), ('baru', 'batal'), ('dihubungi', 'penawaran'),
                                  ('dihubungi', 'batal'), ('penawaran', 'penawaran'), ('penawaran', 'sepakat'), ('penawaran', 'batal')) then
    perform inti.galat('status_tidak_valid');
  end if;
  if p_status = 'penawaran' then
    if p_harga_per_kg is null or p_harga_per_kg <= 0 or p_harga_per_kg > 100000000 then perform inti.galat('input_tidak_valid:harga'); end if;
    if p_berlaku_sampai is null or p_berlaku_sampai < v_hari or p_berlaku_sampai > v_hari + 90 then
      perform inti.galat('input_tidak_valid:berlaku_sampai');
    end if;
  end if;
  if p_status = 'sepakat' and r.berlaku_sampai < v_hari then perform inti.galat('penawaran_kedaluwarsa'); end if;
  if p_status = 'batal' and length(coalesce(v_catatan, '')) < 5 then perform inti.galat('alasan_wajib'); end if;
  update inti.permintaan_penawaran
     set status = p_status,
         harga_per_kg = case when p_status = 'penawaran' then p_harga_per_kg else harga_per_kg end,
         berlaku_sampai = case when p_status = 'penawaran' then p_berlaku_sampai else berlaku_sampai end,
         ditawarkan_pada = case when p_status = 'penawaran' then now() else ditawarkan_pada end,
         catatan_koperasi = coalesce(v_catatan, catatan_koperasi),
         diubah_oleh = u.id, diubah_pada = now()
   where id = p_id;
  perform inti.catat_audit(u.id, 'tindak_permintaan', 'permintaan', r.kode,
                           jsonb_build_object('status', r.status, 'harga_per_kg', r.harga_per_kg, 'berlaku_sampai', r.berlaku_sampai),
                           jsonb_build_object('status', p_status, 'harga_per_kg', coalesce(p_harga_per_kg, r.harga_per_kg),
                                              'berlaku_sampai', coalesce(p_berlaku_sampai, r.berlaku_sampai)),
                           v_catatan);
end
$$;

-- Bukti mutu publik: enam bulan terkunci terakhir dari snapshot indikator MOV.
create function api_v1.bukti_mutu() returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if inti.lewat_batas('bukti_mutu', 60, 10) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  perform inti.catat_percobaan('bukti_mutu', true);
  return jsonb_build_object('bulan', (
    select coalesce(jsonb_agg(x.j order by x.periode desc), '[]'::jsonb)
      from (select d.periode, jsonb_build_object(
                     'periode', d.periode,
                     'telusur_persen', (select (e ->> 'nilai')::numeric from jsonb_array_elements(d.indikator) e where e ->> 'kunci' = 'telusur_persen'),
                     'penolakan_persen', (select (e ->> 'nilai')::numeric from jsonb_array_elements(d.indikator) e where e ->> 'kunci' = 'penolakan_persen'),
                     'batch_dikirim', (select count(*) from inti.batch b where b.status = 'dikirim' and date_trunc('month', b.tanggal_kirim)::date = d.periode)) j
              from inti.data_bulanan d
             where d.terkunci and d.indikator is not null
             order by d.periode desc limit 6) x));
end
$$;

revoke execute on function inti.kode_permintaan(), inti.kode_permintaan_bersih(text), inti.permintaan_publik(inti.permintaan_penawaran) from public;
revoke execute on function api_v1.kirim_permintaan(text, text, text, text, text, int, date, text), api_v1.cek_permintaan(text),
  api_v1.bukti_mutu(), api_v1.daftar_permintaan(text), api_v1.tindak_permintaan(uuid, text, bigint, date, text)
  from public, anon, authenticated, service_role;
grant execute on function api_v1.kirim_permintaan(text, text, text, text, text, int, date, text), api_v1.cek_permintaan(text),
  api_v1.bukti_mutu() to anon, authenticated;
grant execute on function api_v1.daftar_permintaan(text), api_v1.tindak_permintaan(uuid, text, bigint, date, text) to authenticated;

-- ===== migrations\20261218003000_data_acuan_r3e.sql =====
-- DIBUAT OTOMATIS oleh packages/nr_core/tool/gen_sql.dart. Jangan diubah manual.
-- Sumber: packages/nr_core/lib/src/izin.dart, multi_peran.dart, parameter.dart.
-- Idempoten: aman dijalankan ulang; menyamakan isi basis data dengan kode Dart.

insert into inti.izin (kode) values
  ('petani.daftar'),
  ('petani.baca_binaan'),
  ('petani.ubah_kontak'),
  ('petani.ajukan_ubah_sensitif'),
  ('petani.baca_nama'),
  ('petani.baca_rekening'),
  ('petani.baca_semua'),
  ('petani.kelola'),
  ('petani.setujui_ubah_sensitif'),
  ('petani.tarik_persetujuan'),
  ('pengguna.kelola'),
  ('perangkat.kelola'),
  ('perangkat.aktivasi_sendiri'),
  ('parameter.baca'),
  ('parameter.ubah'),
  ('audit.baca'),
  ('harga.baca'),
  ('harga.kelola'),
  ('transaksi.catat'),
  ('transaksi.baca_sendiri'),
  ('transaksi.baca_semua'),
  ('nota_kertas.input'),
  ('koreksi.ajukan'),
  ('koreksi.setujui'),
  ('koreksi.setujui_dibayar'),
  ('stok.kelola'),
  ('stok.baca'),
  ('opname.kelola'),
  ('opname.ttd_keuangan'),
  ('batch.kelola'),
  ('batch.baca'),
  ('penerimaan.catat'),
  ('grading.cek'),
  ('telusur.uji'),
  ('bayar.kelola'),
  ('bayar.baca_binaan'),
  ('bayar.serah_tunai'),
  ('fee.baca_sendiri'),
  ('fee.kelola'),
  ('aduan.catat'),
  ('aduan.kelola'),
  ('aduan.baca_bayar'),
  ('dasbor.baca'),
  ('data_bulanan.isi'),
  ('data_bulanan.kunci'),
  ('data_bulanan.baca'),
  ('survei.isi'),
  ('cadangan.kelola'),
  ('cadangan.baca'),
  ('pembeli.kelola')
on conflict (kode) do nothing;

delete from inti.izin_peran where (peran, izin) not in (values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'cadangan.kelola'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pembeli.kelola'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'cadangan.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
);

insert into inti.izin_peran (peran, izin) values
  ('pengumpul'::inti.peran, 'bayar.baca_binaan'),
  ('pengumpul'::inti.peran, 'bayar.serah_tunai'),
  ('pengumpul'::inti.peran, 'fee.baca_sendiri'),
  ('pengumpul'::inti.peran, 'harga.baca'),
  ('pengumpul'::inti.peran, 'koreksi.ajukan'),
  ('pengumpul'::inti.peran, 'parameter.baca'),
  ('pengumpul'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('pengumpul'::inti.peran, 'petani.ajukan_ubah_sensitif'),
  ('pengumpul'::inti.peran, 'petani.baca_binaan'),
  ('pengumpul'::inti.peran, 'petani.daftar'),
  ('pengumpul'::inti.peran, 'petani.ubah_kontak'),
  ('pengumpul'::inti.peran, 'transaksi.baca_sendiri'),
  ('pengumpul'::inti.peran, 'transaksi.catat'),
  ('gudang'::inti.peran, 'batch.kelola'),
  ('gudang'::inti.peran, 'harga.baca'),
  ('gudang'::inti.peran, 'nota_kertas.input'),
  ('gudang'::inti.peran, 'opname.kelola'),
  ('gudang'::inti.peran, 'parameter.baca'),
  ('gudang'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('gudang'::inti.peran, 'petani.baca_nama'),
  ('gudang'::inti.peran, 'stok.kelola'),
  ('gudang'::inti.peran, 'transaksi.baca_semua'),
  ('mutu'::inti.peran, 'batch.baca'),
  ('mutu'::inti.peran, 'grading.cek'),
  ('mutu'::inti.peran, 'harga.baca'),
  ('mutu'::inti.peran, 'parameter.baca'),
  ('mutu'::inti.peran, 'penerimaan.catat'),
  ('mutu'::inti.peran, 'perangkat.aktivasi_sendiri'),
  ('mutu'::inti.peran, 'telusur.uji'),
  ('keuangan'::inti.peran, 'aduan.baca_bayar'),
  ('keuangan'::inti.peran, 'audit.baca'),
  ('keuangan'::inti.peran, 'batch.baca'),
  ('keuangan'::inti.peran, 'bayar.kelola'),
  ('keuangan'::inti.peran, 'dasbor.baca'),
  ('keuangan'::inti.peran, 'data_bulanan.isi'),
  ('keuangan'::inti.peran, 'fee.kelola'),
  ('keuangan'::inti.peran, 'harga.baca'),
  ('keuangan'::inti.peran, 'koreksi.setujui_dibayar'),
  ('keuangan'::inti.peran, 'opname.ttd_keuangan'),
  ('keuangan'::inti.peran, 'parameter.baca'),
  ('keuangan'::inti.peran, 'petani.baca_rekening'),
  ('keuangan'::inti.peran, 'stok.baca'),
  ('keuangan'::inti.peran, 'transaksi.baca_semua'),
  ('admin'::inti.peran, 'aduan.catat'),
  ('admin'::inti.peran, 'aduan.kelola'),
  ('admin'::inti.peran, 'audit.baca'),
  ('admin'::inti.peran, 'batch.baca'),
  ('admin'::inti.peran, 'cadangan.kelola'),
  ('admin'::inti.peran, 'dasbor.baca'),
  ('admin'::inti.peran, 'data_bulanan.isi'),
  ('admin'::inti.peran, 'data_bulanan.kunci'),
  ('admin'::inti.peran, 'harga.baca'),
  ('admin'::inti.peran, 'harga.kelola'),
  ('admin'::inti.peran, 'koreksi.setujui'),
  ('admin'::inti.peran, 'parameter.baca'),
  ('admin'::inti.peran, 'parameter.ubah'),
  ('admin'::inti.peran, 'pembeli.kelola'),
  ('admin'::inti.peran, 'pengguna.kelola'),
  ('admin'::inti.peran, 'perangkat.kelola'),
  ('admin'::inti.peran, 'petani.baca_semua'),
  ('admin'::inti.peran, 'petani.kelola'),
  ('admin'::inti.peran, 'petani.setujui_ubah_sensitif'),
  ('admin'::inti.peran, 'petani.tarik_persetujuan'),
  ('admin'::inti.peran, 'stok.baca'),
  ('admin'::inti.peran, 'survei.isi'),
  ('admin'::inti.peran, 'transaksi.baca_semua'),
  ('pendamping'::inti.peran, 'aduan.catat'),
  ('pendamping'::inti.peran, 'aduan.kelola'),
  ('pendamping'::inti.peran, 'audit.baca'),
  ('pendamping'::inti.peran, 'parameter.baca'),
  ('pendamping'::inti.peran, 'petani.tarik_persetujuan'),
  ('pendamping'::inti.peran, 'survei.isi'),
  ('pengurus'::inti.peran, 'audit.baca'),
  ('pengurus'::inti.peran, 'cadangan.baca'),
  ('pengurus'::inti.peran, 'dasbor.baca'),
  ('pengurus'::inti.peran, 'data_bulanan.baca'),
  ('pengurus'::inti.peran, 'parameter.baca')
on conflict do nothing;

delete from inti.izin where kode not in (select izin from inti.izin_peran);

delete from inti.kombinasi_peran_terlarang;
insert into inti.kombinasi_peran_terlarang (peran_a, peran_b, alasan) values
  ('pengumpul', 'gudang', 'Agen tidak boleh menimbang ulang barang yang ia beli sendiri'),
  ('pengumpul', 'mutu', 'Agen tidak boleh menilai grade barangnya sendiri'),
  ('keuangan', 'admin', 'Pembuat akun dan pengubah data tidak boleh juga membayar')
;

insert into inti.parameter (kunci, nilai, tipe, min_nilai, maks_nilai, keterangan, butuh_keputusan_board) values
  ('fee_basis_poin', '50', 'bulat', 1, 200, 'Fee pengumpul dalam basis poin (50 = 0,5%)', true),
  ('ambang_selisih_timbang_persen', '3', 'bulat', 1, 10, 'Selisih timbang ulang yang ditandai dan menahan fee', false),
  ('batas_berat_kg', '500', 'bulat', 50, 2000, 'Berat per transaksi yang meminta konfirmasi ulang', false),
  ('ambang_selisih_jam_menit', '10', 'bulat', 1, 60, 'Selisih jam perangkat vs server yang ditandai', false),
  ('hari_harga_kedaluwarsa', '3', 'bulat', 1, 14, 'Hari setelah masa berlaku harga habis sebelum transaksi ditandai', false),
  ('pin_maks_gagal', '5', 'bulat', 3, 10, 'Salah PIN berturut-turut sebelum aplikasi terkunci', false),
  ('hari_peringatan_sinkron', '5', 'bulat', 1, 14, 'Hari tanpa sinkron sebelum peringatan muncul', false),
  ('versi_app_minimum', '0.1.0', 'versi', null, null, 'Versi aplikasi terendah yang boleh sinkron', false),
  ('akhir_nota_kertas', '2027-11-17', 'tanggal', null, null, 'Tanggal terakhir nota kertas diterima tanpa pengecualian tertulis manajer', false),
  ('retensi_kontak_bulan', '24', 'bulat', 12, 120, 'Bulan tanpa transaksi sebelum kontak & rekening petani disamarkan', false),
  ('alamat_portal', '', 'alamat', null, null, 'Alamat web koperasi untuk telusur batch di label QR (kosong = tidak dicetak)', false)
on conflict (kunci) do update set tipe = excluded.tipe, min_nilai = excluded.min_nilai,
  maks_nilai = excluded.maks_nilai, keterangan = excluded.keterangan,
  butuh_keputusan_board = excluded.butuh_keputusan_board;

-- ===== migrations\20261218003100_r3_balas_penawaran.sql =====
-- Balasan pembeli atas penawaran koperasi (lanjutan S2–S3).
--  * Pembeli membalas dari halaman bukti penawaran: terima / minta nego / tolak.
--  * Wajib kode PP + kontak yang dulu diisi (email/WA), supaya pemegang kode saja tidak bisa menerima atas nama pembeli.
--    Kontak salah 5x per kode dalam 60 menit -> dikunci sementara; 20 percobaan per IP per 60 menit.
--  * Hanya penawaran yang masih berlaku. Terima -> status 'diterima' (admin mengonfirmasi jadi sepakat);
--    nego -> status 'nego' (admin mengirim revisi penawaran atau membatalkan); tolak -> 'batal'.
--  * Waktu & isi balasan tersimpan sebagai bukti persetujuan pembeli.

alter table inti.permintaan_penawaran
  add column balasan text check (balasan is null or balasan in ('terima', 'nego', 'tolak')),
  add column balasan_catatan text check (balasan_catatan is null or length(balasan_catatan) <= 300),
  add column harga_diminta_per_kg bigint check (harga_diminta_per_kg is null or harga_diminta_per_kg > 0),
  add column dibalas_pada timestamptz;

alter table inti.permintaan_penawaran drop constraint permintaan_penawaran_status_check;
alter table inti.permintaan_penawaran add constraint permintaan_penawaran_status_check
  check (status in ('baru', 'dihubungi', 'penawaran', 'diterima', 'nego', 'sepakat', 'batal'));
alter table inti.permintaan_penawaran drop constraint permintaan_penawaran_check;
alter table inti.permintaan_penawaran add constraint permintaan_penawaran_check
  check (status not in ('penawaran', 'diterima', 'nego', 'sepakat')
         or (harga_per_kg is not null and berlaku_sampai is not null and ditawarkan_pada is not null));

create or replace function inti.permintaan_publik(r inti.permintaan_penawaran) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'kode', r.kode, 'perusahaan', r.perusahaan, 'negara', r.negara, 'komoditas', r.komoditas, 'kelas', r.kelas,
    'jumlah_kg', r.jumlah_kg, 'bulan_kirim', r.bulan_kirim, 'catatan', r.catatan, 'status', r.status, 'dibuat_pada', r.dibuat_pada,
    'penawaran', case when r.harga_per_kg is not null and r.ditawarkan_pada is not null then jsonb_build_object(
        'harga_per_kg', r.harga_per_kg, 'nilai', r.harga_per_kg * r.jumlah_kg, 'berlaku_sampai', r.berlaku_sampai,
        'ditawarkan_pada', r.ditawarkan_pada, 'catatan', r.catatan_koperasi,
        'kedaluwarsa', r.status = 'penawaran' and r.berlaku_sampai < inti.tanggal_lokal(now(), null)) end,
    'balasan', case when r.balasan is not null then jsonb_build_object(
        'jenis', r.balasan, 'catatan', r.balasan_catatan, 'harga_diminta_per_kg', r.harga_diminta_per_kg, 'dibalas_pada', r.dibalas_pada) end)
$$;

create function inti.kontak_bersih(p text) returns text
language sql immutable set search_path = '' as $$
  select lower(regexp_replace(coalesce(p, ''), '[\s\-\.\(\)\+]', '', 'g'))
$$;

create function api_v1.balas_penawaran(p_kode text, p_kontak text, p_balasan text, p_catatan text default null,
                                       p_harga_diminta_per_kg bigint default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_kode text := inti.kode_permintaan_bersih(p_kode);
  v_catatan text := left(nullif(btrim(p_catatan), ''), 300);
  r inti.permintaan_penawaran;
begin
  if inti.lewat_batas('balas_penawaran', 20, 60, v_kode, 5, true) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select * into r from inti.permintaan_penawaran where kode = v_kode for update;
  if r.id is null or inti.kontak_bersih(r.kontak) <> inti.kontak_bersih(p_kontak) then
    perform inti.catat_percobaan('balas_penawaran', false, v_kode);
    return jsonb_build_object('galat', 'kontak_tidak_cocok');
  end if;
  if r.status <> 'penawaran' or r.berlaku_sampai < inti.tanggal_lokal(now(), null) then
    perform inti.galat('penawaran_tidak_bisa_dibalas');
  end if;
  if p_balasan not in ('terima', 'nego', 'tolak') then perform inti.galat('input_tidak_valid:balasan'); end if;
  if p_balasan in ('nego', 'tolak') and length(coalesce(v_catatan, '')) < 5 then perform inti.galat('alasan_wajib'); end if;
  if p_harga_diminta_per_kg is not null and (p_balasan <> 'nego' or p_harga_diminta_per_kg <= 0 or p_harga_diminta_per_kg > 100000000) then
    perform inti.galat('input_tidak_valid:harga');
  end if;
  update inti.permintaan_penawaran
     set status = case p_balasan when 'terima' then 'diterima' when 'nego' then 'nego' else 'batal' end,
         balasan = p_balasan, balasan_catatan = v_catatan,
         harga_diminta_per_kg = case when p_balasan = 'nego' then p_harga_diminta_per_kg end,
         dibalas_pada = now()
   where id = r.id
  returning * into r;
  perform inti.catat_percobaan('balas_penawaran', true, v_kode);
  perform inti.catat_audit(null, 'balas_penawaran', 'permintaan', r.kode, null,
                           jsonb_build_object('balasan', p_balasan, 'harga_per_kg', r.harga_per_kg,
                                              'harga_diminta_per_kg', r.harga_diminta_per_kg), v_catatan);
  return jsonb_build_object('ada', true) || inti.permintaan_publik(r);
end
$$;

-- Admin: diterima -> sepakat/batal; nego -> revisi penawaran/batal. Revisi menghapus balasan lama dari tampilan aktif
-- (riwayatnya tetap di audit).
create or replace function api_v1.tindak_permintaan(p_id uuid, p_status text, p_harga_per_kg bigint default null, p_berlaku_sampai date default null,
                                                    p_catatan text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pembeli.kelola');
  r inti.permintaan_penawaran;
  v_hari date := inti.tanggal_lokal(now(), null);
  v_catatan text := left(nullif(btrim(p_catatan), ''), 300);
begin
  select * into r from inti.permintaan_penawaran where id = p_id for update;
  if r.id is null then perform inti.galat('input_tidak_valid:permintaan'); end if;
  if not (r.status, p_status) in (('baru', 'dihubungi'), ('baru', 'penawaran'), ('baru', 'batal'), ('dihubungi', 'penawaran'),
                                  ('dihubungi', 'batal'), ('penawaran', 'penawaran'), ('penawaran', 'sepakat'), ('penawaran', 'batal'),
                                  ('diterima', 'sepakat'), ('diterima', 'batal'), ('nego', 'penawaran'), ('nego', 'batal')) then
    perform inti.galat('status_tidak_valid');
  end if;
  if p_status = 'penawaran' then
    if p_harga_per_kg is null or p_harga_per_kg <= 0 or p_harga_per_kg > 100000000 then perform inti.galat('input_tidak_valid:harga'); end if;
    if p_berlaku_sampai is null or p_berlaku_sampai < v_hari or p_berlaku_sampai > v_hari + 90 then
      perform inti.galat('input_tidak_valid:berlaku_sampai');
    end if;
  end if;
  if p_status = 'sepakat' and r.status = 'penawaran' and r.berlaku_sampai < v_hari then perform inti.galat('penawaran_kedaluwarsa'); end if;
  if p_status = 'batal' and length(coalesce(v_catatan, '')) < 5 then perform inti.galat('alasan_wajib'); end if;
  update inti.permintaan_penawaran
     set status = p_status,
         harga_per_kg = case when p_status = 'penawaran' then p_harga_per_kg else harga_per_kg end,
         berlaku_sampai = case when p_status = 'penawaran' then p_berlaku_sampai else berlaku_sampai end,
         ditawarkan_pada = case when p_status = 'penawaran' then now() else ditawarkan_pada end,
         balasan = case when p_status = 'penawaran' then null else balasan end,
         balasan_catatan = case when p_status = 'penawaran' then null else balasan_catatan end,
         harga_diminta_per_kg = case when p_status = 'penawaran' then null else harga_diminta_per_kg end,
         dibalas_pada = case when p_status = 'penawaran' then null else dibalas_pada end,
         catatan_koperasi = coalesce(v_catatan, catatan_koperasi),
         diubah_oleh = u.id, diubah_pada = now()
   where id = p_id;
  perform inti.catat_audit(u.id, 'tindak_permintaan', 'permintaan', r.kode,
                           jsonb_build_object('status', r.status, 'harga_per_kg', r.harga_per_kg, 'berlaku_sampai', r.berlaku_sampai),
                           jsonb_build_object('status', p_status, 'harga_per_kg', coalesce(p_harga_per_kg, r.harga_per_kg),
                                              'berlaku_sampai', coalesce(p_berlaku_sampai, r.berlaku_sampai)),
                           v_catatan);
end
$$;

revoke execute on function inti.kontak_bersih(text) from public;
revoke execute on function api_v1.balas_penawaran(text, text, text, text, bigint) from public, anon, authenticated, service_role;
grant execute on function api_v1.balas_penawaran(text, text, text, text, bigint) to anon, authenticated;

-- ===== migrations\20261218003200_r3_riwayat_nego.sql =====
-- Riwayat nego: saat admin mengirim revisi penawaran, permintaan nego terakhir pembeli (harga yang diminta,
-- alasan, waktu) tetap disimpan dan tampil sebagai 'nego_sebelumnya', bukan dihapus. Balasan aktif tetap dikosongkan
-- sehingga pembeli bisa membalas revisi.

create or replace function inti.permintaan_publik(r inti.permintaan_penawaran) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'kode', r.kode, 'perusahaan', r.perusahaan, 'negara', r.negara, 'komoditas', r.komoditas, 'kelas', r.kelas,
    'jumlah_kg', r.jumlah_kg, 'bulan_kirim', r.bulan_kirim, 'catatan', r.catatan, 'status', r.status, 'dibuat_pada', r.dibuat_pada,
    'penawaran', case when r.harga_per_kg is not null and r.ditawarkan_pada is not null then jsonb_build_object(
        'harga_per_kg', r.harga_per_kg, 'nilai', r.harga_per_kg * r.jumlah_kg, 'berlaku_sampai', r.berlaku_sampai,
        'ditawarkan_pada', r.ditawarkan_pada, 'catatan', r.catatan_koperasi,
        'kedaluwarsa', r.status = 'penawaran' and r.berlaku_sampai < inti.tanggal_lokal(now(), null)) end,
    'balasan', case when r.balasan is not null then jsonb_build_object(
        'jenis', r.balasan, 'catatan', r.balasan_catatan, 'harga_diminta_per_kg', r.harga_diminta_per_kg, 'dibalas_pada', r.dibalas_pada) end,
    'nego_sebelumnya', case when r.balasan is null and r.dibalas_pada is not null then jsonb_build_object(
        'catatan', r.balasan_catatan, 'harga_diminta_per_kg', r.harga_diminta_per_kg, 'dibalas_pada', r.dibalas_pada) end)
$$;

create or replace function api_v1.tindak_permintaan(p_id uuid, p_status text, p_harga_per_kg bigint default null, p_berlaku_sampai date default null,
                                                    p_catatan text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pembeli.kelola');
  r inti.permintaan_penawaran;
  v_hari date := inti.tanggal_lokal(now(), null);
  v_catatan text := left(nullif(btrim(p_catatan), ''), 300);
begin
  select * into r from inti.permintaan_penawaran where id = p_id for update;
  if r.id is null then perform inti.galat('input_tidak_valid:permintaan'); end if;
  if not (r.status, p_status) in (('baru', 'dihubungi'), ('baru', 'penawaran'), ('baru', 'batal'), ('dihubungi', 'penawaran'),
                                  ('dihubungi', 'batal'), ('penawaran', 'penawaran'), ('penawaran', 'sepakat'), ('penawaran', 'batal'),
                                  ('diterima', 'sepakat'), ('diterima', 'batal'), ('nego', 'penawaran'), ('nego', 'batal')) then
    perform inti.galat('status_tidak_valid');
  end if;
  if p_status = 'penawaran' then
    if p_harga_per_kg is null or p_harga_per_kg <= 0 or p_harga_per_kg > 100000000 then perform inti.galat('input_tidak_valid:harga'); end if;
    if p_berlaku_sampai is null or p_berlaku_sampai < v_hari or p_berlaku_sampai > v_hari + 90 then
      perform inti.galat('input_tidak_valid:berlaku_sampai');
    end if;
  end if;
  if p_status = 'sepakat' and r.status = 'penawaran' and r.berlaku_sampai < v_hari then perform inti.galat('penawaran_kedaluwarsa'); end if;
  if p_status = 'batal' and length(coalesce(v_catatan, '')) < 5 then perform inti.galat('alasan_wajib'); end if;
  update inti.permintaan_penawaran
     set status = p_status,
         harga_per_kg = case when p_status = 'penawaran' then p_harga_per_kg else harga_per_kg end,
         berlaku_sampai = case when p_status = 'penawaran' then p_berlaku_sampai else berlaku_sampai end,
         ditawarkan_pada = case when p_status = 'penawaran' then now() else ditawarkan_pada end,
         balasan = case when p_status = 'penawaran' then null else balasan end,
         catatan_koperasi = coalesce(v_catatan, catatan_koperasi),
         diubah_oleh = u.id, diubah_pada = now()
   where id = p_id;
  perform inti.catat_audit(u.id, 'tindak_permintaan', 'permintaan', r.kode,
                           jsonb_build_object('status', r.status, 'harga_per_kg', r.harga_per_kg, 'berlaku_sampai', r.berlaku_sampai),
                           jsonb_build_object('status', p_status, 'harga_per_kg', coalesce(p_harga_per_kg, r.harga_per_kg),
                                              'berlaku_sampai', coalesce(p_berlaku_sampai, r.berlaku_sampai)),
                           v_catatan);
end
$$;
