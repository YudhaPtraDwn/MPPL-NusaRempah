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

