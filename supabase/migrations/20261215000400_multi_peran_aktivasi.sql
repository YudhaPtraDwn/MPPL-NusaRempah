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
