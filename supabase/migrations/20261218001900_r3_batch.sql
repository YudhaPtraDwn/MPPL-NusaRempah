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
