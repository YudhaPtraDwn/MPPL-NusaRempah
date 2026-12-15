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
