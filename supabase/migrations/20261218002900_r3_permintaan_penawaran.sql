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
