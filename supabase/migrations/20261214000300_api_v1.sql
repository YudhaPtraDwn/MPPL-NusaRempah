-- NusaRempah Digital — Tahap 0: API v1.
--
-- Semua fungsi SECURITY DEFINER dengan search_path kosong, memeriksa izin lewat
-- inti.wajib_izin(), dan mencatat audit untuk setiap perubahan.
-- Kode galat (pesan) yang dipakai aplikasi:
--   42501 tidak_terautentikasi | izin_ditolak:<izin> | perangkat_tidak_aktif
--   22023 input_tidak_valid:<kolom> | no_keputusan_wajib | alasan_wajib
--   P0001 tidak_boleh_diri_sendiri
--   (tukar_kode_aktivasi mengembalikan {"galat": "kode_tidak_valid" | "terlalu_banyak_percobaan"})

-- ---------------------------------------------------------------------------
-- Pembantu internal
-- ---------------------------------------------------------------------------
create function inti.normalisasi_hp(p text) returns text
language plpgsql immutable set search_path = '' as $$
declare
  v text := regexp_replace(coalesce(p, ''), '[\s\-().]', '', 'g');
begin
  if v like '+62%' then return v; end if;
  if v like '62%' then return '+' || v; end if;
  if v like '0%' then return '+62' || substr(v, 2); end if;
  return v;
end
$$;

create function inti.wajib_alasan(p text) returns text
language plpgsql immutable set search_path = '' as $$
begin
  if length(btrim(coalesce(p, ''))) < 5 then
    raise exception 'alasan_wajib' using errcode = '22023';
  end if;
  return btrim(p);
end
$$;

-- Kode 8 karakter dari 32 simbol tanpa huruf/angka mirip (I, O, 0, 1): 40 bit acak.
create function inti.buat_kode_acak() returns text
language plpgsql volatile set search_path = '' as $$
declare
  abjad constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  b bytea := uuid_send(gen_random_uuid());
  idx int[] := array[0, 1, 2, 3, 4, 5, 7, 9];  -- hindari bit versi/varian UUID
  k text := '';
  i int;
begin
  foreach i in array idx loop
    k := k || substr(abjad, (get_byte(b, i) % 32) + 1, 1);
  end loop;
  return substr(k, 1, 4) || '-' || substr(k, 5, 4);
end
$$;

create function inti.hash_kode(p_kode text) returns bytea
language sql immutable set search_path = '' as $$
  select pg_catalog.sha256(pg_catalog.convert_to(upper(regexp_replace(coalesce(p_kode, ''), '[^A-Za-z0-9]', '', 'g')), 'UTF8'))
$$;

-- Menerbitkan kode aktivasi baru (berlaku 24 jam) dan membatalkan kode lama.
create function inti.terbitkan_kode(p_pengguna uuid, p_oleh uuid) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_kode text := inti.buat_kode_acak();
  v_exp timestamptz := now() + interval '24 hours';
begin
  update inti.kode_aktivasi set dibatalkan_pada = now()
   where pengguna_id = p_pengguna and dipakai_pada is null and dibatalkan_pada is null;
  insert into inti.kode_aktivasi (pengguna_id, kode_hash, kedaluwarsa, diterbitkan_oleh)
  values (p_pengguna, inti.hash_kode(v_kode), v_exp, p_oleh);
  return jsonb_build_object('kode_aktivasi', v_kode, 'kedaluwarsa', v_exp);
end
$$;

create function inti.ringkas_pengguna(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('id', u.id, 'nama', u.nama, 'no_hp', u.no_hp, 'peran', u.peran,
                            'wilayah_id', u.wilayah_id, 'aktif', u.aktif)
$$;

-- Admin pertama dibuat sekali lewat SQL editor (peran postgres). Tidak bisa
-- dipanggil klien karena skema inti tidak diberikan ke anon/authenticated.
create function inti.bootstrap_admin(p_nama text, p_no_hp text) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_id uuid;
begin
  if exists (select 1 from inti.pengguna where peran = 'admin') then
    raise exception 'admin sudah ada; gunakan api_v1.buat_pengguna' using errcode = 'P0001';
  end if;
  insert into inti.pengguna (nama, no_hp, peran) values (btrim(p_nama), inti.normalisasi_hp(p_no_hp), 'admin')
  returning id into v_id;
  perform inti.catat_audit(null, 'bootstrap_admin', 'pengguna', v_id::text, null,
                           (select inti.ringkas_pengguna(p) from inti.pengguna p where p.id = v_id), 'Pemasangan awal');
  return jsonb_build_object('pengguna_id', v_id) || inti.terbitkan_kode(v_id, null);
end
$$;

-- ---------------------------------------------------------------------------
-- Identitas
-- ---------------------------------------------------------------------------
create function api_v1.saya() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
begin
  return jsonb_build_object(
    'id', u.id, 'nama', u.nama, 'peran', u.peran,
    'wilayah', (select to_jsonb(w) from inti.wilayah w where w.id = u.wilayah_id),
    'izin', (select coalesce(jsonb_agg(ip.izin order by ip.izin), '[]'::jsonb) from inti.izin_peran ip where ip.peran = u.peran),
    'parameter', (select jsonb_object_agg(p.kunci, p.nilai) from inti.parameter p),
    'waktu_server', now());
end
$$;

-- ---------------------------------------------------------------------------
-- Parameter
-- ---------------------------------------------------------------------------
create function api_v1.daftar_parameter()
returns table (kunci text, nilai text, tipe text, min_nilai int, maks_nilai int, keterangan text,
               butuh_keputusan_board boolean, no_keputusan text, diubah_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('parameter.baca');
  return query select p.kunci, p.nilai, p.tipe, p.min_nilai, p.maks_nilai, p.keterangan,
                      p.butuh_keputusan_board, p.no_keputusan, p.diubah_pada
                 from inti.parameter p order by p.kunci;
end
$$;

create function api_v1.ubah_parameter(p_kunci text, p_nilai text, p_alasan text, p_no_keputusan text default null)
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
-- Pengguna & perangkat (admin)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_pengguna()
returns table (id uuid, nama text, no_hp text, peran inti.peran, wilayah_id smallint, aktif boolean,
               sudah_aktivasi boolean, perangkat_id uuid, perangkat_model text, versi_app text,
               terakhir_sinkron timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('pengguna.kelola');
  return query
    select u.id, u.nama, u.no_hp, u.peran, u.wilayah_id, u.aktif, u.auth_uid is not null,
           d.id, d.model, d.versi_app, d.terakhir_sinkron
      from inti.pengguna u
      left join inti.perangkat d on d.pengguna_id = u.id and d.status = 'aktif'
     order by u.aktif desc, u.nama;
end
$$;

create function api_v1.buat_pengguna(p_nama text, p_no_hp text, p_peran text, p_wilayah_id smallint default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_peran inti.peran;
  v_baru inti.pengguna;
begin
  begin
    v_peran := p_peran::inti.peran;
  exception when invalid_text_representation then
    raise exception 'input_tidak_valid:peran' using errcode = '22023';
  end;
  begin
    insert into inti.pengguna (nama, no_hp, peran, wilayah_id, dibuat_oleh)
    values (btrim(coalesce(p_nama, '')), inti.normalisasi_hp(p_no_hp), v_peran, p_wilayah_id, u.id)
    returning * into v_baru;
  exception
    when unique_violation then raise exception 'input_tidak_valid:no_hp_sudah_terdaftar' using errcode = '22023';
    when check_violation then raise exception 'input_tidak_valid:%', sqlerrm using errcode = '22023';
    when foreign_key_violation then raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end;
  perform inti.catat_audit(u.id, 'buat_pengguna', 'pengguna', v_baru.id::text, null, inti.ringkas_pengguna(v_baru), null);
  return jsonb_build_object('pengguna_id', v_baru.id) || inti.terbitkan_kode(v_baru.id, u.id);
end
$$;

-- Untuk aktivasi pertama, ganti HP, atau membuka kunci setelah salah PIN.
create function api_v1.terbitkan_kode_aktivasi(p_pengguna_id uuid, p_alasan text)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if not exists (select 1 from inti.pengguna where id = p_pengguna_id and aktif) then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'terbitkan_kode_aktivasi', 'pengguna', p_pengguna_id::text, null, null, v_alasan);
  return inti.terbitkan_kode(p_pengguna_id, u.id);
end
$$;

create function api_v1.ubah_status_pengguna(p_pengguna_id uuid, p_aktif boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('pengguna.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  t inti.pengguna;
begin
  select * into t from inti.pengguna where id = p_pengguna_id for update;
  if not found then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
  if t.id = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  -- Larangan menonaktifkan diri sendiri sekaligus menjamin selalu tersisa
  -- minimal satu admin aktif (pemanggil adalah admin aktif yang lain).
  if t.aktif = p_aktif then
    return;
  end if;
  update inti.pengguna set aktif = p_aktif, alasan_nonaktif = case when p_aktif then null else v_alasan end
   where id = t.id;
  -- Perangkat TIDAK dicabut (dokumen v3.1 Bagian 7): akun nonaktif berhenti
  -- mencatat, tetapi transaksi tertunda di HP-nya tetap diterima saat sinkron.
  -- Penghapusan data lokal hanya untuk perangkat yang dicabut (hilang/diganti).
  if not p_aktif then
    update inti.kode_aktivasi set dibatalkan_pada = now()
     where pengguna_id = t.id and dipakai_pada is null and dibatalkan_pada is null;
  end if;
  perform inti.catat_audit(u.id, case when p_aktif then 'aktifkan_pengguna' else 'nonaktifkan_pengguna' end,
                           'pengguna', t.id::text, jsonb_build_object('aktif', t.aktif),
                           jsonb_build_object('aktif', p_aktif), v_alasan);
end
$$;

create function api_v1.cabut_perangkat(p_perangkat_id uuid, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('perangkat.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  d inti.perangkat;
begin
  update inti.perangkat set status = 'dicabut', alasan_cabut = v_alasan, dicabut_pada = now()
   where id = p_perangkat_id and status = 'aktif'
  returning * into d;
  if not found then
    raise exception 'input_tidak_valid:perangkat' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'cabut_perangkat', 'perangkat', d.id::text,
                           jsonb_build_object('status', 'aktif', 'pengguna_id', d.pengguna_id),
                           jsonb_build_object('status', 'dicabut'), v_alasan);
end
$$;

-- Status perangkat untuk HP itu sendiri. Bisa dipanggil tanpa login karena HP
-- yang sudah diganti/dicabut tidak bisa login lagi, padahal harus tahu bahwa ia
-- wajib menghapus data lokalnya. Yang bocor hanya status sebuah UUID acak
-- yang hanya diketahui HP itu dan admin.
create function api_v1.status_perangkat(p_perangkat_id uuid)
returns text
language sql stable security definer set search_path = '' as $$
  select coalesce((select d.status from inti.perangkat d where d.id = p_perangkat_id), 'tidak_dikenal')
$$;

-- ---------------------------------------------------------------------------
-- Aktivasi (hanya service_role, dipanggil Edge Function `aktivasi`)
-- ---------------------------------------------------------------------------
-- Langkah 1: tukar kode (atomik, sekali pakai). Untuk peran aplikasi sekaligus
-- mendaftarkan perangkat baru dan mencabut perangkat lama.
-- p_kanal: dari mana klien mengaktifkan ('aplikasi' = HP lapangan, 'web' = web koperasi).
-- Bila tidak cocok dengan peran, kode TIDAK dianggap terpakai.
create function api_v1.tukar_kode_aktivasi(p_kode text, p_kanal text, p_id_perangkat text default null,
                                           p_model text default null, p_versi_app text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  k inti.kode_aktivasi;
  t inti.pengguna;
  v_perangkat uuid;
  v_kanal text;
begin
  -- Galat dikembalikan sebagai nilai (bukan exception) supaya catatan percobaan
  -- gagal tetap tersimpan dan pembatas brute-force bekerja.
  if (select count(*) from inti.percobaan_aktivasi_gagal where waktu > now() - interval '15 minutes') >= 20 then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select * into k from inti.kode_aktivasi
   where kode_hash = inti.hash_kode(p_kode) and dipakai_pada is null and dibatalkan_pada is null
     and kedaluwarsa > now()
   for update;
  if found then
    select * into t from inti.pengguna where id = k.pengguna_id and aktif;
  end if;
  if t.id is null then
    insert into inti.percobaan_aktivasi_gagal default values;
    return jsonb_build_object('galat', 'kode_tidak_valid');
  end if;
  v_kanal := case when inti.peran_aplikasi(t.peran) then 'aplikasi' else 'web' end;
  if p_kanal is distinct from v_kanal then
    return jsonb_build_object('galat', 'kanal_tidak_sesuai', 'kanal', v_kanal);
  end if;
  if v_kanal = 'aplikasi' and length(coalesce(p_id_perangkat, '')) < 8 then
    raise exception 'input_tidak_valid:id_perangkat' using errcode = '22023';
  end if;

  update inti.kode_aktivasi set dipakai_pada = now() where id = k.id;

  if inti.peran_aplikasi(t.peran) then
    update inti.perangkat set status = 'dicabut', alasan_cabut = 'Diganti perangkat baru', dicabut_pada = now()
     where pengguna_id = t.id and status = 'aktif';
    insert into inti.perangkat (pengguna_id, id_perangkat_hash, model, versi_app)
    values (t.id, pg_catalog.sha256(convert_to(p_id_perangkat, 'UTF8')), left(p_model, 80), left(p_versi_app, 20))
    returning id into v_perangkat;
  end if;

  perform inti.catat_audit(t.id, 'aktivasi', 'pengguna', t.id::text, null,
                           jsonb_build_object('perangkat_id', v_perangkat, 'model', left(p_model, 80)), null);
  return jsonb_build_object('pengguna_id', t.id, 'auth_uid', t.auth_uid, 'peran', t.peran,
                            'kanal', v_kanal, 'perangkat_id', v_perangkat);
end
$$;

-- Langkah 2 (hanya aktivasi pertama): tautkan akun Supabase Auth ke pengguna.
create function api_v1.tautkan_auth(p_pengguna_id uuid, p_auth_uid uuid)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  update inti.pengguna set auth_uid = p_auth_uid where id = p_pengguna_id and auth_uid is null;
  if not found then
    raise exception 'input_tidak_valid:pengguna' using errcode = '22023';
  end if;
end
$$;

-- ---------------------------------------------------------------------------
-- Sinkron perangkat
-- ---------------------------------------------------------------------------
create function api_v1.lapor_sinkron(p_versi_app text, p_jam_perangkat timestamptz)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('perangkat.aktivasi_sendiri');
  v_perangkat uuid := inti.perangkat_dari_header();
  v_min text := (select nilai from inti.parameter where kunci = 'versi_app_minimum');
  v_ambang int := (select nilai::int from inti.parameter where kunci = 'ambang_selisih_jam_menit');
  v_selisih numeric := abs(extract(epoch from (now() - p_jam_perangkat))) / 60;
  v_curiga boolean := v_selisih > v_ambang;
  v_perlu_update boolean;
begin
  begin
    v_perlu_update := string_to_array(split_part(coalesce(p_versi_app, '0.0.0'), '+', 1), '.')::int[]
                      < string_to_array(v_min, '.')::int[];
  exception when others then
    v_perlu_update := true;
  end;
  update inti.perangkat
     set terakhir_sinkron = now(), versi_app = left(p_versi_app, 20), jam_perangkat_terakhir = p_jam_perangkat
   where id = v_perangkat;
  if v_curiga then
    perform inti.catat_audit(u.id, 'jam_perangkat_mencurigakan', 'perangkat', v_perangkat::text, null,
                             jsonb_build_object('jam_perangkat', p_jam_perangkat, 'selisih_menit', round(v_selisih)), null);
  end if;
  return jsonb_build_object('waktu_server', now(), 'versi_minimum', v_min, 'perlu_update', v_perlu_update,
                            'jam_mencurigakan', v_curiga,
                            'parameter', (select jsonb_object_agg(p.kunci, p.nilai) from inti.parameter p));
end
$$;

-- ---------------------------------------------------------------------------
-- Audit
-- ---------------------------------------------------------------------------
create function api_v1.baca_audit(p_batas int default 50, p_sebelum_id bigint default null)
returns table (id bigint, waktu timestamptz, pelaku uuid, nama_pelaku text, peran inti.peran, aksi text,
               objek text, objek_id text, sebelum jsonb, sesudah jsonb, alasan text, hash text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('audit.baca');
  return query
    select a.id, a.waktu, a.pelaku, u.nama, a.peran, a.aksi, a.objek, a.objek_id, a.sebelum, a.sesudah,
           a.alasan, encode(a.hash, 'hex')
      from inti.audit a left join inti.pengguna u on u.id = a.pelaku
     where p_sebelum_id is null or a.id < p_sebelum_id
     order by a.id desc
     limit least(greatest(coalesce(p_batas, 50), 1), 500);
end
$$;

create function api_v1.verifikasi_audit() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  r inti.audit;
  v_prev bytea;
  n bigint := 0;
begin
  perform inti.wajib_izin('audit.baca');
  for r in select * from inti.audit order by id loop
    n := n + 1;
    if r.hash_sebelumnya is distinct from v_prev
       or r.hash <> inti.hash_audit(r.hash_sebelumnya, r.waktu, r.pelaku, r.peran, r.aksi, r.objek, r.objek_id,
                                    r.sebelum, r.sesudah, r.alasan) then
      return jsonb_build_object('utuh', false, 'jumlah', n, 'id_rusak_pertama', r.id);
    end if;
    v_prev := r.hash;
  end loop;
  return jsonb_build_object('utuh', true, 'jumlah', n, 'id_rusak_pertama', null);
end
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil: klien login (authenticated) hanya fungsi di bawah; anon tidak ada.
-- Izin per peran tetap diperiksa di dalam tiap fungsi.
-- ---------------------------------------------------------------------------
revoke execute on all functions in schema api_v1 from public, anon, authenticated, service_role;
revoke execute on all functions in schema inti from public;

grant execute on function
  api_v1.saya(),
  api_v1.daftar_parameter(),
  api_v1.ubah_parameter(text, text, text, text),
  api_v1.daftar_pengguna(),
  api_v1.buat_pengguna(text, text, text, smallint),
  api_v1.terbitkan_kode_aktivasi(uuid, text),
  api_v1.ubah_status_pengguna(uuid, boolean, text),
  api_v1.cabut_perangkat(uuid, text),
  api_v1.lapor_sinkron(text, timestamptz),
  api_v1.baca_audit(int, bigint),
  api_v1.verifikasi_audit()
to authenticated;

grant execute on function api_v1.status_perangkat(uuid) to anon, authenticated;

grant execute on function
  api_v1.tukar_kode_aktivasi(text, text, text, text, text),
  api_v1.tautkan_auth(uuid, uuid)
to service_role;
