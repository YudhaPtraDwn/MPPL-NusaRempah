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
