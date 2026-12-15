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
