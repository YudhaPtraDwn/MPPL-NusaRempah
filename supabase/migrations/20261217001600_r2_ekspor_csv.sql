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
