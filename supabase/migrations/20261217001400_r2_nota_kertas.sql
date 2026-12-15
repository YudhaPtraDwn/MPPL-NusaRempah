-- Rilis 2, bagian 5 (dokumen v3.2: P11 nota kertas masa transisi; F3 "≥ 98% cocok dengan nota")
--  * Petugas gudang memasukkan nota kertas dari HP/tablet gudang (bisa tanpa sinyal, lewat antrean):
--    nomor nota, tanggal di nota, pengumpul, petani, komoditas, kelas, berat, foto nota (wajib).
--  * Harga mengikuti versi yang berlaku pada TANGGAL DI NOTA (dihitung server). Nomor nota yang sama per
--    pengumpul ditolak — juga bila nomor itu sudah tercatat di transaksi aplikasi (uji paralel), supaya
--    satu pembelian tidak terhitung dua kali.
--  * Disimpan sebagai transaksi sumber 'kertas' (dihitung terpisah); lewat tanggal akhir (parameter
--    akhir_nota_kertas, usulan 17 Nov 2027) input wajib menyertakan nomor pengecualian tertulis manajer.
--  * Uji paralel: pengumpul boleh mengisi nomor nota kertasnya di transaksi aplikasi; gudang mencocokkan
--    tiap hari (cocok / tidak cocok + catatan). Target ≥ 98% cocok.

-- ---------------------------------------------------------------------------
-- Parameter bertipe tanggal
-- ---------------------------------------------------------------------------
alter table inti.parameter drop constraint parameter_tipe_check;
alter table inti.parameter add constraint parameter_tipe_check check (tipe in ('bulat', 'versi', 'tanggal'));

create or replace function api_v1.ubah_parameter(p_kunci text, p_nilai text, p_alasan text, p_no_keputusan text default null)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('parameter.ubah');
  p inti.parameter;
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_nilai text := btrim(coalesce(p_nilai, ''));
begin
  select * into p from inti.parameter where kunci = p_kunci for update;
  if not found then
    raise exception 'input_tidak_valid:kunci' using errcode = '22023';
  end if;
  if p.tipe = 'bulat' then
    if v_nilai !~ '^[0-9]{1,9}$'
       or (p.min_nilai is not null and v_nilai::int < p.min_nilai)
       or (p.maks_nilai is not null and v_nilai::int > p.maks_nilai) then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
    v_nilai := (v_nilai::int)::text;
  elsif p.tipe = 'tanggal' then
    begin
      if v_nilai !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' or v_nilai::date::text <> v_nilai then
        v_nilai := null;
      end if;
    exception when others then
      v_nilai := null;
    end;
    if v_nilai is null then
      raise exception 'input_tidak_valid:nilai' using errcode = '22023';
    end if;
  elsif v_nilai !~ '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' then
    raise exception 'input_tidak_valid:nilai' using errcode = '22023';
  end if;
  if p.butuh_keputusan_board and length(btrim(coalesce(p_no_keputusan, ''))) = 0 then
    raise exception 'no_keputusan_wajib' using errcode = '22023';
  end if;
  update inti.parameter
     set nilai = v_nilai, no_keputusan = nullif(btrim(coalesce(p_no_keputusan, '')), ''),
         diubah_oleh = u.id, diubah_pada = now()
   where kunci = p_kunci;
  perform inti.catat_audit(u.id, 'ubah_parameter', 'parameter', p_kunci,
                           jsonb_build_object('nilai', p.nilai, 'no_keputusan', p.no_keputusan),
                           jsonb_build_object('nilai', v_nilai, 'no_keputusan', nullif(btrim(coalesce(p_no_keputusan, '')), '')),
                           v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- Nota kertas
-- ---------------------------------------------------------------------------
create table inti.nota_kertas (
  transaksi_id uuid primary key references inti.transaksi (id),
  tanggal_nota date not null,
  foto bytea not null check (octet_length(foto) <= 400000),
  pengecualian text check (pengecualian is null or length(pengecualian) between 3 and 60),
  dicatat_oleh uuid not null references inti.pengguna (id),
  perangkat_id uuid references inti.perangkat (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now()
);
alter table inti.nota_kertas enable row level security;
create trigger nota_kertas_append_only before update or delete on inti.nota_kertas
  for each row execute function inti.tolak_ubah();

-- Satu nomor nota per pengumpul untuk transaksi kertas (yang aplikasi dicek di proses_nota_kertas).
create unique index transaksi_nota_kertas_unik on inti.transaksi (pengumpul_id, upper(no_nota)) where sumber = 'kertas';
create index on inti.transaksi (pengumpul_id, upper(no_nota)) where no_nota is not null;

create function inti.akhir_nota_kertas() returns date
language sql stable set search_path = '' as $$
  select coalesce((select nilai::date from inti.parameter where kunci = 'akhir_nota_kertas'), date '2027-11-17')
$$;

create function inti.proses_nota_kertas(u inti.pengguna, j jsonb, p_waktu timestamptz, p_perangkat uuid) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid := (j ->> 'id')::uuid;
  v_pengumpul uuid := (j ->> 'pengumpul_id')::uuid;
  v_petani inti.petani;
  v_komoditas text := j ->> 'komoditas';
  v_kelas text := j ->> 'kelas';
  v_berat bigint := (j ->> 'berat_gram')::bigint;
  v_no text := upper(btrim(coalesce(j ->> 'no_nota', '')));
  v_tgl date;
  v_hari_ini date := inti.tanggal_lokal(now(), u.wilayah_id);
  v_harga inti.harga_acuan;
  v_per_kg bigint;
  v_foto bytea;
  v_kecuali text := nullif(btrim(coalesce(j ->> 'pengecualian', '')), '');
  v_tanda text[] := array['nota_kertas'];
  v_zona text := (select zona_waktu from inti.wilayah where id = u.wilayah_id);
begin
  if not exists (select 1 from inti.pengguna g join inti.peran_pengguna pp on pp.pengguna_id = g.id
                  where g.id = v_pengumpul and pp.peran = 'pengumpul' and g.wilayah_id = u.wilayah_id) then
    perform inti.galat('input_tidak_valid:pengumpul');
  end if;
  select * into v_petani from inti.petani where id = (j ->> 'petani_id')::uuid;
  if v_petani.id is null or v_petani.status <> 'aktif' or v_petani.wilayah_id is distinct from u.wilayah_id then
    perform inti.galat('input_tidak_valid:petani');
  end if;
  if v_no !~ '^[A-Z0-9/-]{1,20}$' then
    perform inti.galat('input_tidak_valid:no_nota');
  end if;
  begin
    v_tgl := (j ->> 'tanggal_nota')::date;
  exception when others then
    v_tgl := null;
  end;
  if v_tgl is null or v_tgl > v_hari_ini or v_tgl < v_hari_ini - 90 then
    perform inti.galat('input_tidak_valid:tanggal_nota');
  end if;
  if v_berat is null or v_berat <= 0 or v_berat > (select nilai::int from inti.parameter where kunci = 'batas_berat_kg') * 1000 * 4 then
    perform inti.galat('input_tidak_valid:berat');
  end if;
  if not inti.cek_kelas(v_kelas) then
    perform inti.galat('input_tidak_valid:kelas');
  end if;
  begin
    v_foto := decode(nullif(j ->> 'foto_base64', ''), 'base64');
  exception when others then
    v_foto := null;
  end;
  if v_foto is null or octet_length(v_foto) > 400000 then
    perform inti.galat('input_tidak_valid:foto');
  end if;
  if v_hari_ini > inti.akhir_nota_kertas() then
    if v_kecuali is null or length(v_kecuali) < 3 then
      perform inti.galat('nota_kertas_ditutup');
    end if;
    v_tanda := array_append(v_tanda, 'pengecualian');
  end if;
  if exists (select 1 from inti.transaksi where pengumpul_id = v_pengumpul and upper(no_nota) = v_no) then
    perform inti.galat('nota_ganda');
  end if;
  v_harga := inti.harga_pada(v_komoditas, u.wilayah_id, v_tgl);
  if v_harga.id is null then
    perform inti.galat('harga_tidak_ada_pada_tanggal');
  end if;
  v_per_kg := inti.harga_kelas(v_harga, v_kelas);
  -- Waktu transaksi = tanggal di nota pukul 12.00 waktu setempat (laporan per tanggal tetap benar).
  insert into inti.transaksi (id, kode_struk, pengumpul_id, perangkat_id, wilayah_id, petani_id, komoditas, kelas, alasan_mutu,
                              berat_gram, harga_id, harga_per_kg, total, sumber, no_nota, tanda, waktu_perangkat)
  values (v_id, j ->> 'kode_struk', v_pengumpul, p_perangkat, u.wilayah_id, v_petani.id, v_komoditas, v_kelas, '{}',
          v_berat, v_harga.id, v_per_kg, (v_berat * v_per_kg + 500) / 1000, 'kertas', v_no, v_tanda,
          (v_tgl + time '12:00') at time zone coalesce(v_zona, 'Asia/Jayapura'));
  insert into inti.nota_kertas (transaksi_id, tanggal_nota, foto, pengecualian, dicatat_oleh, perangkat_id, waktu_perangkat)
  values (v_id, v_tgl, v_foto, left(v_kecuali, 60), u.id, p_perangkat, p_waktu);
  perform inti.catat_audit(u.id, 'input_nota_kertas', 'transaksi', v_id::text, null,
                           jsonb_build_object('no_nota', v_no, 'tanggal_nota', v_tgl, 'pengumpul_id', v_pengumpul,
                                              'berat_gram', v_berat, 'kelas', v_kelas, 'pengecualian', v_kecuali), null);
  return jsonb_build_object('harga_per_kg', v_per_kg, 'total', (v_berat * v_per_kg + 500) / 1000, 'harga_versi', v_harga.versi);
end
$$;

-- ---------------------------------------------------------------------------
-- Pencocokan harian aplikasi vs nota (uji paralel)
-- ---------------------------------------------------------------------------
create table inti.cocok_nota (
  transaksi_id uuid primary key references inti.transaksi (id),
  cocok boolean not null,
  catatan text check (catatan is null or length(catatan) <= 200),
  oleh uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  waktu_server timestamptz not null default now(),
  check (cocok or length(btrim(coalesce(catatan, ''))) >= 3)
);
alter table inti.cocok_nota enable row level security;
create trigger cocok_nota_append_only before update or delete on inti.cocok_nota
  for each row execute function inti.tolak_ubah();

create function inti.proses_cocok_nota(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_trx uuid := (j ->> 'transaksi_id')::uuid;
begin
  if not exists (select 1 from inti.transaksi where id = v_trx and wilayah_id = u.wilayah_id and sumber = 'aplikasi'
                                               and no_nota is not null) then
    perform inti.galat('input_tidak_valid:transaksi');
  end if;
  if not (j ? 'cocok') or jsonb_typeof(j -> 'cocok') <> 'boolean' then
    perform inti.galat('input_tidak_valid:cocok');
  end if;
  if not (j ->> 'cocok')::boolean and length(btrim(coalesce(j ->> 'catatan', ''))) < 3 then
    perform inti.galat('input_tidak_valid:catatan');
  end if;
  -- Sudah dicocokkan (mis. dari HP gudang lain) = abaikan; hasil pertama yang berlaku.
  insert into inti.cocok_nota (transaksi_id, cocok, catatan, oleh, waktu_perangkat)
  values (v_trx, (j ->> 'cocok')::boolean, nullif(left(btrim(coalesce(j ->> 'catatan', '')), 200), ''), u.id, p_waktu)
  on conflict (transaksi_id) do nothing;
  return '{}'::jsonb;
end
$$;

-- ---------------------------------------------------------------------------
-- Antrean: jenis baru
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
  end;
end
$$;

-- ---------------------------------------------------------------------------
-- Data HP gudang: daftar pengumpul, nota kertas terakhir, transaksi aplikasi yang perlu dicocokkan
-- ---------------------------------------------------------------------------
create function inti.data_nota_gudang(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'akhir_nota_kertas', inti.akhir_nota_kertas(),
    'pengumpul_wilayah', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nama', g.nama) order by g.nama), '[]'::jsonb)
                            from inti.pengguna g
                           where g.aktif and g.wilayah_id = u.wilayah_id
                             and exists (select 1 from inti.peran_pengguna pp where pp.pengguna_id = g.id and pp.peran = 'pengumpul')),
    'nota_kertas', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kode_struk', t.kode_struk, 'no_nota', t.no_nota,
                        'tanggal_nota', n.tanggal_nota, 'pengumpul_id', t.pengumpul_id,
                        'pengumpul', (select nama from inti.pengguna where id = t.pengumpul_id),
                        'petani', (select nama from inti.petani where id = t.petani_id),
                        'komoditas', t.komoditas, 'kelas', t.kelas, 'berat_gram', t.berat_gram, 'harga_per_kg', t.harga_per_kg,
                        'total', t.total, 'pengecualian', n.pengecualian) order by n.waktu_server desc), '[]'::jsonb)
                      from inti.nota_kertas n join inti.transaksi t on t.id = n.transaksi_id
                     where t.wilayah_id = u.wilayah_id and n.waktu_server > now() - interval '60 days'),
    'nota_dipakai', (select coalesce(jsonb_agg(jsonb_build_array(t.pengumpul_id, upper(t.no_nota))), '[]'::jsonb)
                       from inti.transaksi t
                      where t.wilayah_id = u.wilayah_id and t.no_nota is not null and t.waktu_perangkat > now() - interval '180 days'),
    'perlu_cocok', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'kode_struk', t.kode_struk, 'no_nota', t.no_nota,
                        'pengumpul', (select nama from inti.pengguna where id = t.pengumpul_id),
                        'petani', (select nama from inti.petani where id = tb.petani_id),
                        'komoditas', t.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                        'waktu_perangkat', t.waktu_perangkat) order by t.waktu_perangkat), '[]'::jsonb)
                      from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
                     where t.wilayah_id = u.wilayah_id and t.sumber = 'aplikasi' and t.no_nota is not null
                       and t.waktu_perangkat > now() - interval '30 days'
                       and not exists (select 1 from inti.cocok_nota c where c.transaksi_id = t.id)))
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
                                         'nota_kertas', '[]'::jsonb, 'nota_dipakai', '[]'::jsonb, 'perlu_cocok', '[]'::jsonb) end;
end
$$;

-- ---------------------------------------------------------------------------
-- Web: dasbor memisahkan aplikasi vs kertas; foto nota
-- ---------------------------------------------------------------------------
create function api_v1.ringkasan_nota(p_hari int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_dari timestamptz := now() - make_interval(days => least(greatest(coalesce(p_hari, 30), 1), 366));
begin
  perform inti.wajib_izin('dasbor.baca');
  return jsonb_build_object(
    'akhir_nota_kertas', inti.akhir_nota_kertas(),
    'per_sumber', (select coalesce(jsonb_agg(jsonb_build_object('sumber', x.sumber, 'transaksi', x.n, 'berat_gram', x.g, 'nilai', x.v)
                                             order by x.sumber), '[]'::jsonb)
                     from (select tb.sumber, count(*) n, sum(tb.berat_gram) g,
                                  sum(inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas)) v
                             from inti.transaksi_berlaku tb where tb.waktu_perangkat > v_dari group by 1) x),
    'pengecualian', (select count(*) from inti.nota_kertas n where n.waktu_server > v_dari and n.pengecualian is not null),
    'dicocokkan', (select count(*) from inti.cocok_nota c where c.waktu_server > v_dari),
    'cocok', (select count(*) from inti.cocok_nota c where c.waktu_server > v_dari and c.cocok),
    'persen_cocok', (select case when count(*) = 0 then null else round(100.0 * count(*) filter (where c.cocok) / count(*), 1) end
                       from inti.cocok_nota c where c.waktu_server > v_dari),
    'belum_dicocokkan', (select count(*) from inti.transaksi t
                          where t.sumber = 'aplikasi' and t.no_nota is not null and t.waktu_perangkat > v_dari
                            and not exists (select 1 from inti.cocok_nota c where c.transaksi_id = t.id)),
    'tidak_cocok', (select coalesce(jsonb_agg(jsonb_build_object('kode_struk', t.kode_struk, 'no_nota', t.no_nota,
                        'pengumpul', g.nama, 'catatan', c.catatan, 'waktu', c.waktu_server) order by c.waktu_server desc), '[]'::jsonb)
                      from inti.cocok_nota c join inti.transaksi t on t.id = c.transaksi_id join inti.pengguna g on g.id = t.pengumpul_id
                     where not c.cocok and c.waktu_server > v_dari));
end
$$;

create function api_v1.foto_nota(p_transaksi uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('transaksi.baca_semua');
  return (select encode(foto, 'base64') from inti.nota_kertas where transaksi_id = p_transaksi);
end
$$;

-- Daftar transaksi web: tambah nomor nota (jenis kembalian berubah -> buat ulang).
drop function api_v1.daftar_transaksi(date, date, smallint);
create function api_v1.daftar_transaksi(p_dari date default null, p_sampai date default null, p_wilayah smallint default null)
returns table (id uuid, kode_struk text, waktu timestamptz, waktu_server timestamptz, wilayah_id smallint, pengumpul text,
               petani text, petani_kode text, komoditas text, kelas text, berat_gram bigint, harga_per_kg bigint,
               total bigint, dikoreksi boolean, diterima_gudang boolean, tanda text[], sumber text, no_nota text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('transaksi.baca_semua');
  return query
    select tb.id, tb.kode_struk, tb.waktu_perangkat, tb.waktu_server, tb.wilayah_id, g.nama, p.nama, p.kode,
           tb.komoditas, tb.kelas, tb.berat_gram, inti.harga_kelas(h, tb.kelas),
           inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas), tb.dikoreksi,
           exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id), tb.tanda, tb.sumber, t.no_nota
      from inti.transaksi_berlaku tb
      join inti.transaksi t on t.id = tb.id
      join inti.pengguna g on g.id = tb.pengumpul_id
      join inti.petani p on p.id = tb.petani_id
      join inti.harga_acuan h on h.id = tb.harga_id
     where (p_dari is null or tb.waktu_perangkat >= p_dari)
       and (p_sampai is null or tb.waktu_perangkat < p_sampai + 1)
       and (p_wilayah is null or tb.wilayah_id = p_wilayah)
     order by tb.waktu_perangkat desc
     limit 5000;
end
$$;
revoke execute on function api_v1.daftar_transaksi(date, date, smallint) from public, anon, authenticated, service_role;
grant execute on function api_v1.daftar_transaksi(date, date, smallint) to authenticated;

revoke execute on function inti.akhir_nota_kertas(), inti.proses_nota_kertas(inti.pengguna, jsonb, timestamptz, uuid),
  inti.proses_cocok_nota(inti.pengguna, jsonb, timestamptz), inti.data_nota_gudang(inti.pengguna)
  from public;
revoke execute on function api_v1.ringkasan_nota(int), api_v1.foto_nota(uuid) from public, anon, authenticated, service_role;
grant execute on function api_v1.ringkasan_nota(int), api_v1.foto_nota(uuid) to authenticated;
