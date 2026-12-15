-- Rilis 3, langkah 3: hasil penerimaan pembeli & penolakan mutu (F8; dokumen v3.3 model data "PenerimaanPembeli").
--  * Petugas mutu mencatat dari HP (bisa tanpa sinyal) per batch yang sudah dikirim: kg diterima, kg turun kelas,
--    kg ditolak, dan rincian alasan {kategori: kg} (kategori baku sama dengan alasan mutu transaksi).
--  * Tidak bisa diubah: koreksi = entri baru yang menggantikan entri lama (wajib alasan koreksi). Riwayat tetap.
--  * Indikator MOV "penolakan mutu" = (turun kelas + ditolak) / berat kirim; Pareto alasan untuk perbaikan.

create table inti.penerimaan_pembeli (
  id uuid primary key,
  batch_id uuid not null references inti.batch (id),
  diterima_gram bigint not null check (diterima_gram >= 0),
  turun_kelas_gram bigint not null check (turun_kelas_gram >= 0),
  ditolak_gram bigint not null check (ditolak_gram >= 0),
  alasan jsonb not null default '{}'::jsonb,
  catatan text check (catatan is null or length(catatan) <= 200),
  menggantikan uuid unique references inti.penerimaan_pembeli (id),
  alasan_koreksi text,
  dicatat_oleh uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now(),
  check (diterima_gram + turun_kelas_gram + ditolak_gram > 0),
  check ((menggantikan is null) = (alasan_koreksi is null))
);
create index on inti.penerimaan_pembeli (batch_id);
alter table inti.penerimaan_pembeli enable row level security;
create trigger penerimaan_pembeli_append_only before update or delete on inti.penerimaan_pembeli
  for each row execute function inti.tolak_ubah();

-- Entri yang berlaku per batch: yang tidak digantikan entri lain.
create view inti.penerimaan_pembeli_berlaku as
select pp.* from inti.penerimaan_pembeli pp
 where not exists (select 1 from inti.penerimaan_pembeli x where x.menggantikan = pp.id);

create function inti.proses_penerimaan_pembeli(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  b inti.batch;
  v_terima bigint := (j ->> 'diterima_gram')::bigint;
  v_turun bigint := coalesce((j ->> 'turun_kelas_gram')::bigint, 0);
  v_tolak bigint := coalesce((j ->> 'ditolak_gram')::bigint, 0);
  v_alasan jsonb := coalesce(j -> 'alasan', '{}'::jsonb);
  v_lama uuid;
  v_ganti uuid := (j ->> 'menggantikan')::uuid;
  v_koreksi text;
  v_jumlah bigint;
begin
  select * into b from inti.batch where id = (j ->> 'batch_id')::uuid;
  if b.id is null or b.wilayah_id <> u.wilayah_id or b.status <> 'dikirim' then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  if v_terima is null or v_terima < 0 or v_turun < 0 or v_tolak < 0 or v_terima + v_turun + v_tolak = 0 then
    perform inti.galat('input_tidak_valid:berat');
  end if;
  -- Jumlah timbangan pembeli tidak jauh dari berat kirim (±10%) supaya salah ketik (gram vs kg) tertangkap.
  if abs(v_terima + v_turun + v_tolak - b.berat_kirim_gram) > b.berat_kirim_gram * 0.10 then
    perform inti.galat('input_tidak_valid:jumlah_berat');
  end if;
  if jsonb_typeof(v_alasan) <> 'object'
     or exists (select 1 from jsonb_each(v_alasan) e
                 where e.key not in ('kadar_air', 'benda_asing', 'ukuran', 'lainnya')
                    or jsonb_typeof(e.value) <> 'number' or (e.value)::text::numeric <= 0) then
    perform inti.galat('input_tidak_valid:alasan_mutu');
  end if;
  v_jumlah := coalesce((select sum((e.value)::text::numeric)::bigint from jsonb_each(v_alasan) e), 0);
  if v_jumlah <> v_turun + v_tolak then
    perform inti.galat('input_tidak_valid:alasan_mutu');   -- rincian alasan harus menjumlah ke turun + tolak
  end if;
  select id into v_lama from inti.penerimaan_pembeli_berlaku where batch_id = b.id;
  if v_lama is not null and v_ganti is distinct from v_lama then
    perform inti.galat('penerimaan_sudah_ada');            -- koreksi harus menyebut entri yang digantikan
  end if;
  if v_lama is null and v_ganti is not null then
    perform inti.galat('input_tidak_valid:menggantikan');
  end if;
  if v_ganti is not null then
    v_koreksi := inti.wajib_alasan(j ->> 'alasan_koreksi');
  end if;
  insert into inti.penerimaan_pembeli (id, batch_id, diterima_gram, turun_kelas_gram, ditolak_gram, alasan, catatan,
                                       menggantikan, alasan_koreksi, dicatat_oleh, waktu_perangkat)
  values ((j ->> 'id')::uuid, b.id, v_terima, v_turun, v_tolak, v_alasan, left(nullif(btrim(j ->> 'catatan'), ''), 200),
          v_ganti, v_koreksi, u.id, p_waktu);
  perform inti.catat_audit(u.id, case when v_ganti is null then 'penerimaan_pembeli' else 'koreksi_penerimaan_pembeli' end,
                           'batch', b.id::text,
                           case when v_ganti is null then null
                                else (select jsonb_build_object('diterima_gram', x.diterima_gram, 'turun_kelas_gram', x.turun_kelas_gram,
                                                                'ditolak_gram', x.ditolak_gram)
                                        from inti.penerimaan_pembeli x where x.id = v_ganti) end,
                           jsonb_build_object('diterima_gram', v_terima, 'turun_kelas_gram', v_turun, 'ditolak_gram', v_tolak,
                                              'alasan', v_alasan), v_koreksi);
  return jsonb_build_object('penolakan_persen', round((v_turun + v_tolak) * 100.0 / b.berat_kirim_gram, 2));
end
$$;

-- Ringkasan penolakan mutu (web): total & Pareto alasan dalam rentang hari (berdasarkan tanggal kirim).
create function inti.ringkasan_penolakan(p_hari int) returns jsonb
language sql stable set search_path = '' as $$
  with b as (
    select b.id, b.berat_kirim_gram, pp.turun_kelas_gram, pp.ditolak_gram, pp.diterima_gram, pp.alasan
      from inti.batch b left join inti.penerimaan_pembeli_berlaku pp on pp.batch_id = b.id
     where b.status = 'dikirim' and b.tanggal_kirim > current_date - least(greatest(coalesce(p_hari, 90), 1), 730)
  ), d as (select * from b where alasan is not null or diterima_gram is not null)
  select jsonb_build_object(
    'batch_dikirim', (select count(*) from b),
    'batch_dinilai', (select count(*) from d),
    'kirim_gram', (select coalesce(sum(berat_kirim_gram), 0) from d),
    'turun_kelas_gram', (select coalesce(sum(turun_kelas_gram), 0) from d),
    'ditolak_gram', (select coalesce(sum(ditolak_gram), 0) from d),
    'persen', (select case when coalesce(sum(berat_kirim_gram), 0) = 0 then null
                           else round(sum(turun_kelas_gram + ditolak_gram) * 100.0 / sum(berat_kirim_gram), 1) end from d),
    'pareto', (select coalesce(jsonb_agg(jsonb_build_object('kategori', k, 'gram', g) order by g desc), '[]'::jsonb)
                 from (select e.key k, sum((e.value)::text::numeric)::bigint g from d, jsonb_each(d.alasan) e group by e.key) x))
$$;

create function api_v1.ringkasan_penolakan(p_hari int default 90) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('batch.baca');
  return inti.ringkasan_penolakan(p_hari);
end
$$;

-- daftar_batch + hasil penerimaan pembeli.
drop function api_v1.daftar_batch(text);
create function api_v1.daftar_batch(p_status text default null)
returns table (id uuid, kode text, wilayah_id smallint, gudang text, komoditas text, kelas text, status text,
               jumlah_transaksi bigint, berat_tercatat_gram bigint, berat_kirim_gram bigint, selisih_persen numeric,
               tujuan text, angkutan text, tanggal_kirim date, dibuat_oleh text, dibuat_pada timestamptz, alasan_batal text,
               diterima_gram bigint, turun_kelas_gram bigint, ditolak_gram bigint, alasan_mutu jsonb, penolakan_persen numeric,
               dikoreksi boolean)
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
           g.nama, b.dibuat_pada, b.alasan_batal,
           pp.diterima_gram, pp.turun_kelas_gram, pp.ditolak_gram, pp.alasan,
           case when pp.id is null then null else round((pp.turun_kelas_gram + pp.ditolak_gram) * 100.0 / b.berat_kirim_gram, 1) end,
           pp.menggantikan is not null
      from inti.batch b join inti.wilayah w on w.id = b.wilayah_id join inti.pengguna g on g.id = b.dibuat_oleh
      left join inti.penerimaan_pembeli_berlaku pp on pp.batch_id = b.id
     where p_status is null or b.status = p_status
     order by b.dibuat_pada desc
     limit 1000;
end
$$;

-- Data HP mutu: hasil penerimaan pembeli yang berlaku untuk batch wilayahnya (90 hari).
create function inti.data_penerimaan_pembeli(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('penerimaan_pembeli', (select coalesce(jsonb_agg(jsonb_build_object(
             'id', pp.id, 'batch_id', pp.batch_id, 'diterima_gram', pp.diterima_gram, 'turun_kelas_gram', pp.turun_kelas_gram,
             'ditolak_gram', pp.ditolak_gram, 'alasan', pp.alasan, 'catatan', pp.catatan, 'dikoreksi', pp.menggantikan is not null,
             'waktu_perangkat', pp.waktu_perangkat) order by pp.waktu_server desc), '[]'::jsonb)
           from inti.penerimaan_pembeli_berlaku pp join inti.batch b on b.id = pp.batch_id
          where b.wilayah_id = u.wilayah_id and b.dikirim_pada > now() - interval '90 days'))
$$;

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
    when 'penerimaan_pembeli' then 'penerimaan.catat'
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
    when 'penerimaan_pembeli' then inti.proses_penerimaan_pembeli(u, p_isi, p_waktu)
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
                 else jsonb_build_object('batch', '[]'::jsonb, 'siap_batch', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'penerimaan.catat') then inti.data_penerimaan_pembeli(u)
                 else jsonb_build_object('penerimaan_pembeli', '[]'::jsonb) end;
end
$$;

revoke execute on function inti.proses_penerimaan_pembeli(inti.pengguna, jsonb, timestamptz), inti.ringkasan_penolakan(int),
  inti.data_penerimaan_pembeli(inti.pengguna)
  from public;
revoke execute on function api_v1.ringkasan_penolakan(int), api_v1.daftar_batch(text) from public, anon, authenticated, service_role;
grant execute on function api_v1.ringkasan_penolakan(int), api_v1.daftar_batch(text) to authenticated;
