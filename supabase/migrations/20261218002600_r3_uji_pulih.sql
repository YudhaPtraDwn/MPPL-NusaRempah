-- Rilis 3, langkah 7: Cadangan & uji pemulihan (dokumen v3.3: cadangan harian, RPO 24 jam, RTO 8 jam, uji pemulihan tiap 3 bulan).
--  * Cadangan dibuat koordinator TI dengan tools/cadangan/cadangan.ps1 (pg_dump harian); uji pulih dengan uji_pulih.ps1.
--  * Hasil uji pemulihan dicatat di web oleh admin (append-only, audit) supaya pengurus bisa memeriksa bukti tanpa akses server.
--  * Status: kapan uji terakhir, apakah durasi pulih ≤ RTO, dan kapan uji berikutnya jatuh tempo.

create table inti.uji_pulih (
  id uuid primary key default gen_random_uuid(),
  waktu_cadangan timestamptz not null,
  tanggal_uji date not null,
  berkas text not null check (length(berkas) between 3 and 200),
  ukuran_mb numeric(10, 2) not null check (ukuran_mb > 0),
  sha256 text not null check (sha256 ~ '^[0-9a-f]{64}$'),
  durasi_menit int not null check (durasi_menit between 1 and 10000),
  jumlah_tabel int not null check (jumlah_tabel >= 0),
  jumlah_baris bigint not null check (jumlah_baris >= 0),
  baris_cocok boolean not null,
  berhasil boolean not null,
  catatan text check (catatan is null or length(catatan) <= 500),
  dicatat_oleh uuid not null references inti.pengguna (id),
  dicatat_pada timestamptz not null default now(),
  check ((berhasil and baris_cocok) or length(btrim(coalesce(catatan, ''))) >= 5)
);
alter table inti.uji_pulih enable row level security;
create trigger uji_pulih_append_only before update or delete on inti.uji_pulih for each row execute function inti.tolak_ubah();

-- Target dari dokumen (keputusan proyek; mengubahnya = migrasi baru).
create function inti.target_cadangan() returns jsonb
language sql immutable set search_path = '' as $$
  select jsonb_build_object('rpo_jam', 24, 'rto_menit', 480, 'interval_bulan', 3)
$$;

create function api_v1.catat_uji_pulih(p_waktu_cadangan timestamptz, p_tanggal_uji date, p_berkas text, p_ukuran_mb numeric,
                                       p_sha256 text, p_durasi_menit int, p_jumlah_tabel int, p_jumlah_baris bigint,
                                       p_baris_cocok boolean, p_berhasil boolean, p_catatan text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('cadangan.kelola');
  v_hari_ini date := inti.tanggal_lokal(now(), null);
  v_id uuid;
  v_catatan text := left(nullif(btrim(p_catatan), ''), 500);
begin
  if p_tanggal_uji is null or p_tanggal_uji > v_hari_ini or p_tanggal_uji < v_hari_ini - 365 then
    perform inti.galat('input_tidak_valid:tanggal_uji');
  end if;
  if p_waktu_cadangan is null or p_waktu_cadangan > now() or inti.tanggal_lokal(p_waktu_cadangan, null) > p_tanggal_uji then
    perform inti.galat('input_tidak_valid:waktu_cadangan');
  end if;
  if length(btrim(coalesce(p_berkas, ''))) not between 3 and 200 then
    perform inti.galat('input_tidak_valid:berkas');
  end if;
  if p_ukuran_mb is null or p_ukuran_mb <= 0 or p_ukuran_mb > 100000 then
    perform inti.galat('input_tidak_valid:ukuran');
  end if;
  if lower(btrim(coalesce(p_sha256, ''))) !~ '^[0-9a-f]{64}$' then
    perform inti.galat('input_tidak_valid:sha256');
  end if;
  if p_durasi_menit is null or p_durasi_menit not between 1 and 10000 then
    perform inti.galat('input_tidak_valid:durasi');
  end if;
  if p_jumlah_tabel is null or p_jumlah_tabel < 0 or p_jumlah_baris is null or p_jumlah_baris < 0 then
    perform inti.galat('input_tidak_valid:jumlah');
  end if;
  if p_berhasil is null or p_baris_cocok is null then
    perform inti.galat('input_tidak_valid:hasil');
  end if;
  if not (p_berhasil and p_baris_cocok) and length(coalesce(v_catatan, '')) < 5 then
    perform inti.galat('input_tidak_valid:catatan');
  end if;
  insert into inti.uji_pulih (waktu_cadangan, tanggal_uji, berkas, ukuran_mb, sha256, durasi_menit, jumlah_tabel, jumlah_baris,
                              baris_cocok, berhasil, catatan, dicatat_oleh)
  values (p_waktu_cadangan, p_tanggal_uji, btrim(p_berkas), round(p_ukuran_mb, 2), lower(btrim(p_sha256)), p_durasi_menit,
          p_jumlah_tabel, p_jumlah_baris, p_baris_cocok, p_berhasil, v_catatan, u.id)
  returning id into v_id;
  perform inti.catat_audit(u.id, 'catat_uji_pulih', 'cadangan', v_id::text, null,
                           jsonb_build_object('tanggal_uji', p_tanggal_uji, 'berkas', btrim(p_berkas), 'durasi_menit', p_durasi_menit,
                                              'berhasil', p_berhasil, 'baris_cocok', p_baris_cocok), null);
  return v_id;
end
$$;

create function api_v1.status_cadangan() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  t jsonb := inti.target_cadangan();
  v_hari_ini date := inti.tanggal_lokal(now(), null);
  v_lulus inti.uji_pulih;
begin
  perform inti.wajib_salah_satu(array['cadangan.baca', 'cadangan.kelola']);
  select * into v_lulus from inti.uji_pulih where berhasil and baris_cocok order by tanggal_uji desc, dicatat_pada desc limit 1;
  return jsonb_build_object(
    'target', t,
    'lulus_terakhir', case when v_lulus.id is null then null else to_jsonb(v_lulus) - 'dicatat_oleh' end,
    'jatuh_tempo', case when v_lulus.id is null then null
                        else (v_lulus.tanggal_uji + make_interval(months => (t ->> 'interval_bulan')::int))::date end,
    'terlambat', v_lulus.id is null or v_lulus.tanggal_uji + make_interval(months => (t ->> 'interval_bulan')::int) < v_hari_ini,
    'rto_terpenuhi', case when v_lulus.id is null then null else v_lulus.durasi_menit <= (t ->> 'rto_menit')::int end,
    'riwayat', (select coalesce(jsonb_agg((to_jsonb(x) - 'dicatat_oleh') || jsonb_build_object('pencatat', g.nama)
                                          order by x.tanggal_uji desc, x.dicatat_pada desc), '[]'::jsonb)
                  from inti.uji_pulih x join inti.pengguna g on g.id = x.dicatat_oleh));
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
    ('dasbor_mov',         array['dasbor.baca'],                        'data_bulanan'),
    ('uji_pulih',          array['cadangan.baca', 'cadangan.kelola'],   'cadangan')
  ) as x (daftar, izin, objek)
  where x.daftar = p_daftar
$$;

create or replace function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan',
                                               'pembayaran', 'fee', 'batch', 'data_bulanan')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname', 'data_bulanan', 'cadangan')
             when 'pendamping' then (p_objek = 'petani' and p_aksi <> 'baca_rekening') or p_objek = 'aduan'
                                    or (p_objek = 'data_bulanan' and p_aksi = 'simpan_survei')
             else false
           end)
$$;

revoke execute on function inti.target_cadangan() from public;
revoke execute on function api_v1.catat_uji_pulih(timestamptz, date, text, numeric, text, int, int, bigint, boolean, boolean, text),
  api_v1.status_cadangan() from public, anon, authenticated, service_role;
grant execute on function api_v1.catat_uji_pulih(timestamptz, date, text, numeric, text, int, int, bigint, boolean, boolean, text),
  api_v1.status_cadangan() to authenticated;
