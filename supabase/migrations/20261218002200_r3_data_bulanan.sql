-- Rilis 3, langkah 4: Data bulanan MOV dari luar aplikasi + uji telusur (P15; laporan Soal 1c, dokumen v3.3 "DataBulanan & UjiTelusur").
--  * Biaya bulanan per jenis (keuangan/admin) dan jumlah transaksi pembelian di luar sistem (untuk cakupan).
--  * Survei transparansi harga per kecamatan (pendamping/admin; pelaksana independen dicatat).
--  * Uji telusur: sistem memilih acak 30 batch terkirim per bulan; petugas mutu memeriksa dari HP lewat QR.
--  * Angka awal (baseline) indikator MOV; dipakai dasbor (F14).
--  * Dikunci per bulan oleh admin (alasan wajib). Setelah terkunci hanya koreksi beralasan oleh admin, tercatat sebelum/sesudah.

create table inti.data_bulanan (
  periode date primary key check (extract(day from periode) = 1),
  biaya jsonb not null default '{}'::jsonb,
  transaksi_luar_sistem int check (transaksi_luar_sistem is null or transaksi_luar_sistem between 0 and 1000000),
  catatan text check (catatan is null or length(catatan) <= 300),
  terkunci boolean not null default false,
  dikunci_oleh uuid references inti.pengguna (id),
  dikunci_pada timestamptz,
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz not null default now(),
  check (terkunci = (dikunci_pada is not null))
);
alter table inti.data_bulanan enable row level security;

create table inti.survei_transparansi (
  periode date not null check (extract(day from periode) = 1),
  wilayah_id smallint not null references inti.wilayah (id),
  sampel int not null check (sampel between 1 and 10000),
  paham int not null check (paham >= 0),
  pelaksana text not null check (length(btrim(pelaksana)) between 3 and 120),
  dicatat_oleh uuid not null references inti.pengguna (id),
  dicatat_pada timestamptz not null default now(),
  primary key (periode, wilayah_id),
  check (paham <= sampel)
);
alter table inti.survei_transparansi enable row level security;

create table inti.uji_telusur (
  periode date not null check (extract(day from periode) = 1),
  batch_id uuid not null references inti.batch (id),
  urutan smallint not null,
  tertelusur boolean,
  catatan text check (catatan is null or length(catatan) <= 300),
  dicek_oleh uuid references inti.pengguna (id),
  dicek_pada timestamptz,
  primary key (periode, batch_id),
  check ((tertelusur is null) = (dicek_pada is null)),
  check (tertelusur is not false or length(btrim(coalesce(catatan, ''))) >= 3)
);
alter table inti.uji_telusur enable row level security;

-- Angka awal indikator MOV (laporan Soal 1c). Data kasus sebagai baseline sementara; diperbarui setelah pengukuran bulan pertama.
create table inti.mov_dasar (
  kunci text primary key check (kunci in ('selisih_stok_persen', 'hari_bayar', 'penolakan_persen', 'cakupan_persen',
                                          'telusur_persen', 'paham_harga_persen', 'biaya_per_transaksi_rp')),
  nilai numeric,
  sumber text not null,
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz not null default now()
);
alter table inti.mov_dasar enable row level security;
insert into inti.mov_dasar (kunci, nilai, sumber) values
  ('selisih_stok_persen', 12, 'Data kasus (sementara, dipastikan opname bulan pertama)'),
  ('hari_bayar', 14, 'Data kasus (sementara)'),
  ('penolakan_persen', 15, 'Data kasus (sementara)'),
  ('cakupan_persen', 0, 'Masih manual'),
  ('telusur_persen', null, 'Diukur bulan pertama'),
  ('paham_harga_persen', null, 'Survei bulan pertama'),
  ('biaya_per_transaksi_rp', null, 'Dihitung dari laporan keuangan (indeks 100)');

-- Periode terkunci tidak bisa diubah kecuali lewat fungsi koreksi admin (penanda lokal transaksi).
create function inti.kunci_periode() returns trigger
language plpgsql set search_path = '' as $$
declare
  v_periode date := case when tg_op = 'DELETE' then old.periode else new.periode end;
begin
  if tg_table_name = 'data_bulanan' then
    if tg_op = 'DELETE' or (old.terkunci and current_setting('inti.koreksi_bulanan', true) is distinct from 'ya') then
      raise exception 'periode_terkunci' using errcode = '22023';
    end if;
    return new;
  end if;
  if exists (select 1 from inti.data_bulanan d where d.periode = v_periode and d.terkunci)
     and current_setting('inti.koreksi_bulanan', true) is distinct from 'ya' then
    raise exception 'periode_terkunci' using errcode = '22023';
  end if;
  if tg_op = 'DELETE' then
    if tg_table_name = 'uji_telusur' then
      raise exception 'periode_terkunci' using errcode = '22023';   -- sampel tidak pernah dihapus
    end if;
    return old;
  end if;
  return new;
end
$$;
create trigger data_bulanan_kunci before update or delete on inti.data_bulanan for each row execute function inti.kunci_periode();
create trigger survei_kunci before insert or update or delete on inti.survei_transparansi for each row execute function inti.kunci_periode();
create trigger uji_telusur_kunci before insert or update or delete on inti.uji_telusur for each row execute function inti.kunci_periode();

create function inti.bulan_ini() returns date
language sql stable set search_path = '' as $$
  select date_trunc('month', inti.tanggal_lokal(now(), null))::date
$$;

create function inti.periode_sah(p date) returns date
language plpgsql stable set search_path = '' as $$
begin
  if p is null or extract(day from p) <> 1 or p > inti.bulan_ini() or p < inti.bulan_ini() - interval '24 months' then
    perform inti.galat('input_tidak_valid:periode');
  end if;
  return p;
end
$$;

create function inti.wajib_salah_satu(p_izin text[]) returns inti.pengguna
language plpgsql stable set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
begin
  if not exists (select 1 from unnest(p_izin) i where inti.punya_izin(u.id, i, current_setting('nr.kanal', true))) then
    raise exception 'izin_ditolak:%', p_izin[1] using errcode = '42501';
  end if;
  return u;
end
$$;

-- Batch yang terlacak sistem: setiap transaksinya punya petani aktif/terarsip dengan desa dan lahan komoditas itu.
create function inti.batch_terlacak(p_batch uuid) returns boolean
language sql stable set search_path = '' as $$
  select exists (select 1 from inti.batch_transaksi where batch_id = p_batch)
     and not exists (
       select 1 from inti.batch_transaksi bt join inti.transaksi_berlaku tb on tb.id = bt.transaksi_id
        where bt.batch_id = p_batch
          and not exists (select 1 from inti.lahan l where l.petani_id = tb.petani_id and l.komoditas = tb.komoditas))
$$;

-- Ringkasan satu periode (dipakai web Data bulanan dan dasbor MOV).
create function inti.ringkasan_bulanan(p date) returns jsonb
language sql stable set search_path = '' as $$
  with d as (select * from inti.data_bulanan where periode = p),
  t as (
    select count(*) filter (where sumber = 'aplikasi') aplikasi, count(*) filter (where sumber = 'kertas') kertas
      from inti.transaksi_berlaku
     where date_trunc('month', inti.tanggal_lokal(waktu_perangkat, wilayah_id))::date = p
  ),
  b as (select coalesce(sum((e.value)::text::numeric), 0)::bigint total from d, jsonb_each(d.biaya) e),
  s as (select coalesce(sum(sampel), 0) sampel, coalesce(sum(paham), 0) paham from inti.survei_transparansi where periode = p),
  u as (select count(*) sampel, count(*) filter (where tertelusur is not null) dicek, count(*) filter (where tertelusur) tertelusur
          from inti.uji_telusur where periode = p),
  dasar as (select nilai from inti.mov_dasar where kunci = 'biaya_per_transaksi_rp')
  select jsonb_build_object(
    'periode', p,
    'biaya', coalesce((select biaya from d), '{}'::jsonb),
    'biaya_total', (select total from b),
    'transaksi_luar_sistem', (select transaksi_luar_sistem from d),
    'catatan', (select catatan from d),
    'terkunci', coalesce((select terkunci from d), false),
    'dikunci_pada', (select dikunci_pada from d),
    'transaksi_aplikasi', t.aplikasi,
    'transaksi_kertas', t.kertas,
    'cakupan_persen', case when (select transaksi_luar_sistem from d) is null or t.aplikasi + t.kertas + (select transaksi_luar_sistem from d) = 0 then null
                           else round(t.aplikasi * 100.0 / (t.aplikasi + t.kertas + (select transaksi_luar_sistem from d)), 1) end,
    'biaya_per_transaksi', case when t.aplikasi + t.kertas = 0 or (select total from b) = 0 then null
                                else round((select total from b)::numeric / (t.aplikasi + t.kertas)) end,
    'indeks_biaya', case when t.aplikasi + t.kertas = 0 or (select total from b) = 0 or coalesce((select nilai from dasar), 0) = 0 then null
                         else round((select total from b)::numeric / (t.aplikasi + t.kertas) * 100 / (select nilai from dasar), 1) end,
    'survei_sampel', s.sampel,
    'survei_paham', s.paham,
    'paham_persen', case when s.sampel = 0 then null else round(s.paham * 100.0 / s.sampel, 1) end,
    'telusur_sampel', u.sampel,
    'telusur_dicek', u.dicek,
    'telusur_ya', u.tertelusur,
    'telusur_persen', case when u.dicek = 0 then null else round(u.tertelusur * 100.0 / u.dicek, 1) end)
  from t, s, u
$$;

create function api_v1.data_bulanan(p_periode date) returns jsonb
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
    'boleh', jsonb_build_object('isi', inti.punya_izin(u.id, 'data_bulanan.isi', 'web'),
                                'kunci', inti.punya_izin(u.id, 'data_bulanan.kunci', 'web'),
                                'survei', inti.punya_izin(u.id, 'survei.isi', 'web')));
end
$$;

create function api_v1.daftar_data_bulanan() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_salah_satu(array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi']);
  return (select jsonb_agg(inti.ringkasan_bulanan(g::date) order by g desc)
            from generate_series(inti.bulan_ini() - interval '11 months', inti.bulan_ini(), interval '1 month') g);
end
$$;

create function inti.biaya_sah(p jsonb) returns jsonb
language plpgsql immutable set search_path = '' as $$
begin
  if p is null or jsonb_typeof(p) <> 'object'
     or exists (select 1 from jsonb_each(p) e
                 where e.key not in ('cloud', 'kuota', 'sms', 'administrasi', 'perangkat', 'lainnya')
                    or jsonb_typeof(e.value) <> 'number' or (e.value)::text::numeric < 0 or (e.value)::text::numeric > 10000000000
                    or (e.value)::text::numeric <> round((e.value)::text::numeric)) then
    perform inti.galat('input_tidak_valid:biaya');
  end if;
  return (select coalesce(jsonb_object_agg(e.key, e.value), '{}'::jsonb) from jsonb_each(p) e where (e.value)::text::numeric > 0);
end
$$;

create function api_v1.simpan_data_bulanan(p_periode date, p_biaya jsonb, p_transaksi_luar_sistem int, p_catatan text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.isi');
  p date := inti.periode_sah(p_periode);
  v_biaya jsonb := inti.biaya_sah(p_biaya);
  v_lama inti.data_bulanan;
begin
  if p_transaksi_luar_sistem is not null and (p_transaksi_luar_sistem < 0 or p_transaksi_luar_sistem > 1000000) then
    perform inti.galat('input_tidak_valid:transaksi_luar_sistem');
  end if;
  select * into v_lama from inti.data_bulanan where periode = p for update;
  if v_lama.terkunci then
    perform inti.galat('periode_terkunci');
  end if;
  insert into inti.data_bulanan (periode, biaya, transaksi_luar_sistem, catatan, diubah_oleh)
  values (p, v_biaya, p_transaksi_luar_sistem, left(nullif(btrim(p_catatan), ''), 300), u.id)
  on conflict (periode) do update set biaya = excluded.biaya, transaksi_luar_sistem = excluded.transaksi_luar_sistem,
                                      catatan = excluded.catatan, diubah_oleh = u.id, diubah_pada = now();
  perform inti.catat_audit(u.id, 'simpan_data_bulanan', 'data_bulanan', p::text,
                           case when v_lama.periode is null then null
                                else jsonb_build_object('biaya', v_lama.biaya, 'transaksi_luar_sistem', v_lama.transaksi_luar_sistem) end,
                           jsonb_build_object('biaya', v_biaya, 'transaksi_luar_sistem', p_transaksi_luar_sistem), null);
end
$$;

create function api_v1.simpan_survei(p_periode date, p_wilayah smallint, p_sampel int, p_paham int, p_pelaksana text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('survei.isi');
  p date := inti.periode_sah(p_periode);
  v_lama inti.survei_transparansi;
begin
  if not exists (select 1 from inti.wilayah where id = p_wilayah) or not inti.wilayah_boleh(u, p_wilayah) then
    perform inti.galat('input_tidak_valid:wilayah');
  end if;
  if p_sampel is null or p_sampel < 1 or p_sampel > 10000 or p_paham is null or p_paham < 0 or p_paham > p_sampel then
    perform inti.galat('input_tidak_valid:sampel');
  end if;
  if length(btrim(coalesce(p_pelaksana, ''))) not between 3 and 120 then
    perform inti.galat('input_tidak_valid:pelaksana');
  end if;
  if exists (select 1 from inti.data_bulanan where periode = p and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  select * into v_lama from inti.survei_transparansi where periode = p and wilayah_id = p_wilayah;
  insert into inti.survei_transparansi (periode, wilayah_id, sampel, paham, pelaksana, dicatat_oleh)
  values (p, p_wilayah, p_sampel, p_paham, btrim(p_pelaksana), u.id)
  on conflict (periode, wilayah_id) do update set sampel = excluded.sampel, paham = excluded.paham, pelaksana = excluded.pelaksana,
                                                 dicatat_oleh = u.id, dicatat_pada = now();
  perform inti.catat_audit(u.id, 'simpan_survei', 'data_bulanan', p::text || ':' || p_wilayah,
                           case when v_lama.periode is null then null
                                else jsonb_build_object('sampel', v_lama.sampel, 'paham', v_lama.paham) end,
                           jsonb_build_object('wilayah_id', p_wilayah, 'sampel', p_sampel, 'paham', p_paham, 'pelaksana', btrim(p_pelaksana)), null);
end
$$;

-- Sistem memilih acak (pengguna hanya memicu, tidak memilih). Sekali per periode; batch terkirim di periode itu.
create function api_v1.ambil_sampel_telusur(p_periode date) returns int
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.isi');
  p date := inti.periode_sah(p_periode);
  v_n int;
begin
  if exists (select 1 from inti.data_bulanan where periode = p and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  if exists (select 1 from inti.uji_telusur where periode = p) then
    perform inti.galat('sampel_sudah_ada');
  end if;
  insert into inti.uji_telusur (periode, batch_id, urutan)
  select p, x.id, row_number() over ()
    from (select id from inti.batch where status = 'dikirim' and date_trunc('month', tanggal_kirim)::date = p
           order by random() limit 30) x;
  get diagnostics v_n = row_count;
  if v_n = 0 then
    perform inti.galat('tidak_ada_batch');
  end if;
  perform inti.catat_audit(u.id, 'ambil_sampel_telusur', 'data_bulanan', p::text, null, jsonb_build_object('jumlah', v_n), null);
  return v_n;
end
$$;

-- Petugas mutu mencatat hasil uji telusur dari HP (antrean, bisa tanpa sinyal). Boleh diulang sampai periode dikunci.
create function inti.proses_uji_telusur(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_periode date := (j ->> 'periode')::date;
  v_batch uuid := (j ->> 'batch_id')::uuid;
  v_ya boolean := (j ->> 'tertelusur')::boolean;
  v_catatan text := left(nullif(btrim(j ->> 'catatan'), ''), 300);
  v_lama inti.uji_telusur;
begin
  select ut.* into v_lama from inti.uji_telusur ut join inti.batch b on b.id = ut.batch_id
   where ut.periode = v_periode and ut.batch_id = v_batch and b.wilayah_id = u.wilayah_id for update of ut;
  if v_lama.batch_id is null then
    perform inti.galat('input_tidak_valid:batch');
  end if;
  if v_ya is null then
    perform inti.galat('input_tidak_valid:tertelusur');
  end if;
  if not v_ya and length(coalesce(v_catatan, '')) < 3 then
    perform inti.galat('input_tidak_valid:catatan');
  end if;
  if exists (select 1 from inti.data_bulanan where periode = v_periode and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  update inti.uji_telusur set tertelusur = v_ya, catatan = v_catatan, dicek_oleh = u.id, dicek_pada = p_waktu
   where periode = v_periode and batch_id = v_batch;
  perform inti.catat_audit(u.id, 'uji_telusur', 'data_bulanan', v_periode::text || ':' || v_batch,
                           case when v_lama.tertelusur is null then null else jsonb_build_object('tertelusur', v_lama.tertelusur) end,
                           jsonb_build_object('tertelusur', v_ya, 'catatan', v_catatan), null);
  return '{}'::jsonb;
end
$$;

-- Data HP mutu: sampel uji telusur 2 periode terakhir di wilayahnya, dengan rantai transaksi → petani (tersamar) → desa & lahan.
create function inti.data_telusur(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('uji_telusur', (select coalesce(jsonb_agg(jsonb_build_object(
      'periode', ut.periode, 'batch_id', b.id, 'kode', b.kode, 'komoditas', b.komoditas, 'kelas', b.kelas,
      'tanggal_kirim', b.tanggal_kirim, 'tujuan', b.tujuan, 'tertelusur', ut.tertelusur, 'catatan', ut.catatan,
      'terkunci', coalesce((select terkunci from inti.data_bulanan d where d.periode = ut.periode), false),
      'transaksi', (select coalesce(jsonb_agg(jsonb_build_object(
                       'kode_struk', tb.kode_struk, 'berat_gram', tb.berat_gram,
                       'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                       'petani', inti.samarkan_nama(pt.nama), 'petani_kode', pt.kode, 'desa', pt.desa,
                       'lahan_ha', (select sum(l.luas_ha) from inti.lahan l where l.petani_id = pt.id and l.komoditas = tb.komoditas))
                       order by tb.kode_struk), '[]'::jsonb)
                      from inti.batch_transaksi bt join inti.transaksi_berlaku tb on tb.id = bt.transaksi_id
                      join inti.petani pt on pt.id = tb.petani_id
                     where bt.batch_id = b.id)) order by ut.periode desc, ut.urutan), '[]'::jsonb)
    from inti.uji_telusur ut join inti.batch b on b.id = ut.batch_id
   where b.wilayah_id = u.wilayah_id and ut.periode >= inti.bulan_ini() - interval '1 month'))
$$;

create function api_v1.kunci_data_bulanan(p_periode date, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.kunci');
  p date := inti.periode_sah(p_periode);
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if p >= inti.bulan_ini() then
    perform inti.galat('periode_belum_selesai');
  end if;
  if exists (select 1 from inti.data_bulanan where periode = p and terkunci) then
    perform inti.galat('periode_terkunci');
  end if;
  insert into inti.data_bulanan (periode, diubah_oleh) values (p, u.id) on conflict (periode) do nothing;
  update inti.data_bulanan set terkunci = true, dikunci_oleh = u.id, dikunci_pada = now() where periode = p;
  perform inti.catat_audit(u.id, 'kunci_data_bulanan', 'data_bulanan', p::text, null, inti.ringkasan_bulanan(p), v_alasan);
end
$$;

-- Koreksi setelah terkunci: hanya biaya, transaksi luar sistem, dan survei; alasan wajib; sebelum/sesudah tercatat.
create function api_v1.koreksi_data_bulanan(p_periode date, p_biaya jsonb, p_transaksi_luar_sistem int, p_alasan text)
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
  perform set_config('inti.koreksi_bulanan', '', true);
  perform inti.catat_audit(u.id, 'koreksi_data_bulanan', 'data_bulanan', p::text,
                           jsonb_build_object('biaya', v_lama.biaya, 'transaksi_luar_sistem', v_lama.transaksi_luar_sistem),
                           jsonb_build_object('biaya', v_biaya, 'transaksi_luar_sistem', p_transaksi_luar_sistem), v_alasan);
end
$$;

create function api_v1.simpan_mov_dasar(p_kunci text, p_nilai numeric, p_sumber text, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('data_bulanan.kunci');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_lama inti.mov_dasar;
begin
  select * into v_lama from inti.mov_dasar where kunci = p_kunci for update;
  if v_lama.kunci is null then
    perform inti.galat('input_tidak_valid:kunci');
  end if;
  if p_nilai is null or p_nilai < 0 or (p_kunci <> 'biaya_per_transaksi_rp' and p_kunci <> 'hari_bayar' and p_nilai > 100)
     or p_nilai > 100000000 then
    perform inti.galat('input_tidak_valid:nilai');
  end if;
  if length(btrim(coalesce(p_sumber, ''))) not between 3 and 200 then
    perform inti.galat('input_tidak_valid:sumber');
  end if;
  update inti.mov_dasar set nilai = p_nilai, sumber = btrim(p_sumber), diubah_oleh = u.id, diubah_pada = now() where kunci = p_kunci;
  perform inti.catat_audit(u.id, 'simpan_mov_dasar', 'data_bulanan', p_kunci,
                           jsonb_build_object('nilai', v_lama.nilai, 'sumber', v_lama.sumber),
                           jsonb_build_object('nilai', p_nilai, 'sumber', btrim(p_sumber)), v_alasan);
end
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
    when 'uji_telusur' then 'telusur.uji'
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
    when 'uji_telusur' then inti.proses_uji_telusur(u, p_isi, p_waktu)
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
                 else jsonb_build_object('penerimaan_pembeli', '[]'::jsonb) end
         || case when inti.punya_izin(u.id, 'telusur.uji') then inti.data_telusur(u)
                 else jsonb_build_object('uji_telusur', '[]'::jsonb) end;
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
    ('uji_telusur',        array['data_bulanan.baca', 'data_bulanan.isi', 'survei.isi'], 'data_bulanan')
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
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname', 'data_bulanan')
             when 'pendamping' then (p_objek = 'petani' and p_aksi <> 'baca_rekening') or p_objek = 'aduan'
                                    or (p_objek = 'data_bulanan' and p_aksi = 'simpan_survei')
             else false
           end)
$$;

revoke execute on function inti.kunci_periode(), inti.bulan_ini(), inti.periode_sah(date), inti.wajib_salah_satu(text[]),
  inti.batch_terlacak(uuid), inti.ringkasan_bulanan(date), inti.biaya_sah(jsonb),
  inti.proses_uji_telusur(inti.pengguna, jsonb, timestamptz), inti.data_telusur(inti.pengguna)
  from public;
revoke execute on function api_v1.data_bulanan(date), api_v1.daftar_data_bulanan(), api_v1.simpan_data_bulanan(date, jsonb, int, text),
  api_v1.simpan_survei(date, smallint, int, int, text), api_v1.ambil_sampel_telusur(date), api_v1.kunci_data_bulanan(date, text),
  api_v1.koreksi_data_bulanan(date, jsonb, int, text), api_v1.simpan_mov_dasar(text, numeric, text, text)
  from public, anon, authenticated, service_role;
grant execute on function api_v1.data_bulanan(date), api_v1.daftar_data_bulanan(), api_v1.simpan_data_bulanan(date, jsonb, int, text),
  api_v1.simpan_survei(date, smallint, int, int, text), api_v1.ambil_sampel_telusur(date), api_v1.kunci_data_bulanan(date, text),
  api_v1.koreksi_data_bulanan(date, jsonb, int, text), api_v1.simpan_mov_dasar(text, numeric, text, text)
  to authenticated;
