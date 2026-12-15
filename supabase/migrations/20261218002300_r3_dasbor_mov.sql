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
