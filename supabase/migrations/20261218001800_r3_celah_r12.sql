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
