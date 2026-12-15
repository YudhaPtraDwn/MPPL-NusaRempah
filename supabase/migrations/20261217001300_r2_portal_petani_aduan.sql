-- Rilis 2, bagian 4 (dokumen v3.2: P3, P12 riwayat, P4)
--  * P3  Verifikasi struk (publik, tanpa login): kode struk / isi QR "NRS1:KODE" -> sah atau tidak, nilai berlaku
--        setelah koreksi, status bayar. Tanpa data pribadi (nama petani disamarkan).
--  * P12 Riwayat transaksi petani di web. Pengganti kode SMS berbayar (keputusan pengguna 15 Des 2026):
--        masuk dengan kode salah satu struk miliknya + 4 digit terakhir nomor HP terdaftar -> sesi 30 menit.
--  * P4  Pengaduan multi-kanal: web (boleh tanpa nama), SMS/lisan dicatat pendamping/admin. Status
--        baru -> ditindaklanjuti -> selesai, penanggung jawab, tenggat 3 hari kerja, tidak bisa dihapus,
--        penanda "berulang" untuk sprint review. Keuangan membaca pengaduan terkait pembayaran.
--        Catatan: balasan SMS "ADUAN" otomatis butuh gerbang SMS berbayar -> tidak dibangun; diganti
--        tautan pengaduan web (dicatat di v3.3).
--  * Pembatasan laju per IP untuk semua endpoint publik (dokumen: "pembatasan laju per IP pada verifikasi
--        struk, pengaduan, dan kode").

-- ---------------------------------------------------------------------------
-- Pembatasan laju endpoint publik
-- ---------------------------------------------------------------------------
create table inti.percobaan_publik (
  id bigint generated always as identity primary key,
  jenis text not null,            -- verifikasi | masuk_petani | aduan | cek_aduan
  ip text not null,
  kunci text,                     -- mis. kode struk untuk masuk_petani
  berhasil boolean not null,
  waktu timestamptz not null default now()
);
create index on inti.percobaan_publik (jenis, ip, waktu);
create index on inti.percobaan_publik (jenis, kunci, waktu);
alter table inti.percobaan_publik enable row level security;

create function inti.ip_peminta() returns text
language sql stable set search_path = '' as $$
  select coalesce(nullif(btrim(split_part(
           nullif(current_setting('request.headers', true), '')::json ->> 'x-forwarded-for', ',', 1)), ''), 'tanpa-ip')
$$;

-- true bila percobaan [jenis] dari IP ini (atau kunci ini) sudah mencapai batas dalam jendela waktu.
create function inti.lewat_batas(p_jenis text, p_maks_ip int, p_menit int, p_kunci text default null, p_maks_kunci int default null,
                                 p_hanya_gagal boolean default false) returns boolean
language sql stable set search_path = '' as $$
  select (select count(*) from inti.percobaan_publik
           where jenis = p_jenis and ip = inti.ip_peminta() and waktu > now() - make_interval(mins => p_menit)
             and (not p_hanya_gagal or not berhasil)) >= p_maks_ip
      or (p_kunci is not null and
          (select count(*) from inti.percobaan_publik
            where jenis = p_jenis and kunci = p_kunci and waktu > now() - make_interval(mins => p_menit)
              and (not p_hanya_gagal or not berhasil)) >= p_maks_kunci)
$$;

create function inti.catat_percobaan(p_jenis text, p_berhasil boolean, p_kunci text default null) returns void
language sql set search_path = '' as $$
  delete from inti.percobaan_publik where waktu < now() - interval '2 days';
  insert into inti.percobaan_publik (jenis, ip, kunci, berhasil) values (p_jenis, inti.ip_peminta(), p_kunci, p_berhasil);
$$;

create function inti.kode_struk_bersih(p text) returns text
language sql immutable set search_path = '' as $$
  select upper(regexp_replace(regexp_replace(coalesce(p, ''), '^\s*NRS1:', '', 'i'), '[^A-Za-z0-9]', '', 'g'))
$$;

create function inti.samarkan_nama(p text) returns text
language sql immutable set search_path = '' as $$
  select string_agg(left(w, 1) || repeat('*', least(greatest(length(w) - 1, 1), 4)), ' ')
    from regexp_split_to_table(btrim(coalesce(p, '')), '\s+') w
$$;

-- ---------------------------------------------------------------------------
-- P3 verifikasi struk
-- ---------------------------------------------------------------------------
create function api_v1.verifikasi_struk(p_kode text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_kode text := inti.kode_struk_bersih(p_kode);
  r record;
  v_ada boolean;
begin
  if inti.lewat_batas('verifikasi', 30, 10) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select t.kode_struk, t.waktu_perangkat, t.komoditas, tb.kelas, tb.berat_gram, t.harga_per_kg, s.total, tb.dikoreksi,
         inti.label_bayar(s.total, s.terbayar, s.dijadwalkan) as status_bayar, s.dibayar_pada, p.nama, w.kecamatan || ' (' || w.gudang || ')' as wilayah,
         g.nama as pengumpul, t.sumber
    into r
    from inti.transaksi t
    join inti.transaksi_berlaku tb on tb.id = t.id
    join inti.status_bayar s on s.transaksi_id = t.id
    join inti.petani p on p.id = tb.petani_id
    join inti.pengguna g on g.id = t.pengumpul_id
    left join inti.wilayah w on w.id = t.wilayah_id
   where t.kode_struk = v_kode;
  -- Catatan: PERFORM mengubah FOUND, jadi hasil pencarian disimpan dulu.
  v_ada := found;
  perform inti.catat_percobaan('verifikasi', v_ada);
  if not v_ada then
    return jsonb_build_object('sah', false);
  end if;
  return jsonb_build_object('sah', true, 'kode_struk', r.kode_struk, 'waktu', r.waktu_perangkat, 'komoditas', r.komoditas,
    'kelas', r.kelas, 'berat_gram', r.berat_gram, 'harga_per_kg', r.harga_per_kg, 'total', r.total, 'dikoreksi', r.dikoreksi,
    'status_bayar', r.status_bayar, 'dibayar_pada', r.dibayar_pada, 'petani', inti.samarkan_nama(r.nama), 'wilayah', r.wilayah,
    'pengumpul', inti.samarkan_nama(r.pengumpul), 'sumber', r.sumber);
end
$$;

-- ---------------------------------------------------------------------------
-- P12 riwayat petani: masuk dengan kode struk + 4 digit akhir HP
-- ---------------------------------------------------------------------------
create table inti.sesi_petani (
  token_hash bytea primary key,
  petani_id uuid not null references inti.petani (id),
  dibuat_pada timestamptz not null default now(),
  kedaluwarsa timestamptz not null
);
alter table inti.sesi_petani enable row level security;

create function api_v1.masuk_petani(p_kode_struk text, p_hp4 text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_kode text := inti.kode_struk_bersih(p_kode_struk);
  v_petani inti.petani;
  v_token text;
begin
  -- Galat dikembalikan sebagai nilai supaya catatan percobaan gagal tidak ikut dibatalkan.
  if inti.lewat_batas('masuk_petani', 10, 15, v_kode, 5, true) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select p.* into v_petani
    from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id join inti.petani p on p.id = tb.petani_id
   where t.kode_struk = v_kode;
  if not found or v_petani.no_hp is null or p_hp4 !~ '^[0-9]{4}$' or right(v_petani.no_hp, 4) <> p_hp4 then
    perform inti.catat_percobaan('masuk_petani', false, v_kode);
    return jsonb_build_object('galat', case when v_petani.id is not null and v_petani.no_hp is null then 'hp_belum_terdaftar'
                                            else 'data_tidak_cocok' end);
  end if;
  if v_petani.status <> 'aktif' then
    perform inti.catat_percobaan('masuk_petani', false, v_kode);
    return jsonb_build_object('galat', 'data_tidak_cocok');
  end if;
  perform inti.catat_percobaan('masuk_petani', true, v_kode);
  delete from inti.sesi_petani where kedaluwarsa < now();
  v_token := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into inti.sesi_petani (token_hash, petani_id, kedaluwarsa)
  values (pg_catalog.sha256(convert_to(v_token, 'UTF8')), v_petani.id, now() + interval '30 minutes');
  return jsonb_build_object('token', v_token, 'nama', v_petani.nama, 'kode', v_petani.kode, 'berlaku_menit', 30);
end
$$;

create function inti.petani_dari_token(p_token text) returns uuid
language sql stable set search_path = '' as $$
  select petani_id from inti.sesi_petani
   where token_hash = pg_catalog.sha256(convert_to(coalesce(p_token, ''), 'UTF8')) and kedaluwarsa > now()
$$;

create function api_v1.riwayat_petani(p_token text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_petani uuid := inti.petani_dari_token(p_token);
begin
  if v_petani is null then
    raise exception 'sesi_petani_habis' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'transaksi', (select coalesce(jsonb_agg(jsonb_build_object('kode_struk', t.kode_struk, 'waktu', t.waktu_perangkat,
                      'komoditas', t.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram, 'harga_per_kg', t.harga_per_kg,
                      'total', s.total, 'terbayar', s.terbayar, 'dikoreksi', tb.dikoreksi,
                      'status_bayar', inti.label_bayar(s.total, s.terbayar, s.dijadwalkan), 'dibayar_pada', s.dibayar_pada)
                      order by t.waktu_perangkat desc), '[]'::jsonb)
                    from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
                    join inti.status_bayar s on s.transaksi_id = t.id
                   where tb.petani_id = v_petani and t.waktu_perangkat > now() - interval '13 months'),
    'aduan', (select coalesce(jsonb_agg(jsonb_build_object('kode', a.kode, 'jenis', a.jenis, 'status', a.status,
                      'dibuat_pada', a.dibuat_pada) order by a.dibuat_pada desc), '[]'::jsonb)
                from inti.aduan a where a.petani_id = v_petani));
end
$$;

create function api_v1.keluar_petani(p_token text) returns void
language sql security definer set search_path = '' as $$
  delete from inti.sesi_petani where token_hash = pg_catalog.sha256(convert_to(coalesce(p_token, ''), 'UTF8'));
$$;

-- ---------------------------------------------------------------------------
-- P4 pengaduan
-- ---------------------------------------------------------------------------
create table inti.aduan (
  id uuid primary key default gen_random_uuid(),
  kode text not null unique check (kode ~ '^AD[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$'),
  kanal text not null check (kanal in ('web', 'sms', 'lisan')),
  jenis text not null check (jenis in ('bayar', 'timbang', 'harga', 'mutu', 'perilaku', 'data', 'lainnya')),
  isi text not null check (length(btrim(isi)) between 10 and 2000),
  transaksi_id uuid references inti.transaksi (id),
  petani_id uuid references inti.petani (id),
  kontak text check (kontak is null or length(kontak) <= 100),
  penanggung_jawab uuid references inti.pengguna (id),
  tenggat date not null,
  status text not null default 'baru' check (status in ('baru', 'ditindaklanjuti', 'selesai')),
  berulang boolean not null default false,
  dicatat_oleh uuid references inti.pengguna (id),           -- null = dikirim petani/publik lewat web
  dibuat_pada timestamptz not null default now(),
  diubah_pada timestamptz not null default now(),
  check (kanal = 'web' or dicatat_oleh is not null)
);
create index on inti.aduan (status, tenggat);
alter table inti.aduan enable row level security;
create trigger aduan_tidak_dihapus before delete on inti.aduan for each row execute function inti.tolak_ubah();

create table inti.aduan_tindak (
  id bigint generated always as identity primary key,
  aduan_id uuid not null references inti.aduan (id),
  oleh uuid not null references inti.pengguna (id),
  status text not null,
  catatan text not null,
  waktu timestamptz not null default now()
);
alter table inti.aduan_tindak enable row level security;
create trigger aduan_tindak_append_only before update or delete on inti.aduan_tindak
  for each row execute function inti.tolak_ubah();

-- Tenggat = tanggal + n hari kerja (Senin–Jumat; libur nasional belum dihitung).
create function inti.tambah_hari_kerja(p_tgl date, p_n int) returns date
language plpgsql immutable set search_path = '' as $$
declare
  d date := p_tgl;
  n int := 0;
begin
  while n < p_n loop
    d := d + 1;
    if extract(isodow from d) < 6 then
      n := n + 1;
    end if;
  end loop;
  return d;
end
$$;

create function inti.kode_aduan() returns text
language plpgsql volatile set search_path = '' as $$
declare
  v text;
begin
  loop
    select 'AD' || string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
      into v from generate_series(1, 6);
    exit when not exists (select 1 from inti.aduan where kode = v);
  end loop;
  return v;
end
$$;

create function inti.buat_aduan(p_kanal text, p_jenis text, p_isi text, p_kode_struk text, p_petani uuid, p_kontak text,
                                p_pencatat uuid) returns inti.aduan
language plpgsql set search_path = '' as $$
declare
  v_trx uuid;
  v_petani uuid := p_petani;
  a inti.aduan;
begin
  if p_jenis not in ('bayar', 'timbang', 'harga', 'mutu', 'perilaku', 'data', 'lainnya') then
    raise exception 'input_tidak_valid:jenis' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_isi, ''))) < 10 then
    raise exception 'input_tidak_valid:isi' using errcode = '22023';
  end if;
  if nullif(btrim(coalesce(p_kode_struk, '')), '') is not null then
    select t.id, tb.petani_id into v_trx, v_petani from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
     where t.kode_struk = inti.kode_struk_bersih(p_kode_struk);
    if v_trx is null then
      raise exception 'input_tidak_valid:kode_struk' using errcode = '22023';
    end if;
  end if;
  insert into inti.aduan (kode, kanal, jenis, isi, transaksi_id, petani_id, kontak, tenggat, dicatat_oleh)
  values (inti.kode_aduan(), p_kanal, p_jenis, left(btrim(p_isi), 2000), v_trx, v_petani,
          nullif(left(btrim(coalesce(p_kontak, '')), 100), ''), inti.tambah_hari_kerja((now() at time zone 'Asia/Jayapura')::date, 3),
          p_pencatat)
  returning * into a;
  return a;
end
$$;

-- Web publik (boleh tanpa nama). Bila petani sedang masuk riwayat (p_token), pengaduan terhubung ke dirinya.
create function api_v1.kirim_aduan(p_jenis text, p_isi text, p_kode_struk text default null, p_kontak text default null,
                                   p_token text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  a inti.aduan;
begin
  if inti.lewat_batas('aduan', 5, 60) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  a := inti.buat_aduan('web', p_jenis, p_isi, p_kode_struk, inti.petani_dari_token(p_token), p_kontak, null);
  perform inti.catat_percobaan('aduan', true);
  return jsonb_build_object('kode', a.kode, 'tenggat', a.tenggat);
end
$$;

create function api_v1.cek_aduan(p_kode text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  a inti.aduan;
begin
  if inti.lewat_batas('cek_aduan', 30, 10) then
    return jsonb_build_object('galat', 'terlalu_banyak_percobaan');
  end if;
  select * into a from inti.aduan where kode = upper(btrim(coalesce(p_kode, '')));
  perform inti.catat_percobaan('cek_aduan', a.id is not null);
  if a.id is null then
    return jsonb_build_object('ada', false);
  end if;
  return jsonb_build_object('ada', true, 'kode', a.kode, 'jenis', a.jenis, 'status', a.status, 'tenggat', a.tenggat,
    'dibuat_pada', a.dibuat_pada,
    'tindak', (select coalesce(jsonb_agg(jsonb_build_object('status', t.status, 'catatan', t.catatan, 'waktu', t.waktu)
                                         order by t.waktu), '[]'::jsonb)
                 from inti.aduan_tindak t where t.aduan_id = a.id));
end
$$;

-- Pendamping/admin mencatat pengaduan SMS atau lisan.
create function api_v1.catat_aduan(p_kanal text, p_jenis text, p_isi text, p_kode_struk text default null,
                                   p_petani uuid default null, p_kontak text default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('aduan.catat');
  a inti.aduan;
begin
  if p_kanal not in ('sms', 'lisan') then
    raise exception 'input_tidak_valid:kanal' using errcode = '22023';
  end if;
  a := inti.buat_aduan(p_kanal, p_jenis, p_isi, p_kode_struk, p_petani, p_kontak, u.id);
  perform inti.catat_audit(u.id, 'catat_aduan', 'aduan', a.kode, null, jsonb_build_object('kanal', p_kanal, 'jenis', p_jenis), null);
  return jsonb_build_object('kode', a.kode, 'tenggat', a.tenggat);
end
$$;

create function api_v1.daftar_aduan(p_status text default null)
returns table (id uuid, kode text, kanal text, jenis text, isi text, kode_struk text, petani text, kontak text,
               penanggung_jawab_id uuid, penanggung_jawab text, tenggat date, lewat_tenggat boolean, status text, berulang boolean,
               dicatat_oleh text, dibuat_pada timestamptz, tindak jsonb)
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin(null);
  v_semua boolean := inti.punya_izin(u.id, 'aduan.kelola', current_setting('nr.kanal', true));
begin
  -- aduan.kelola: semua; aduan.baca_bayar (keuangan): hanya jenis bayar.
  perform inti.wajib_izin(case when v_semua then 'aduan.kelola' else 'aduan.baca_bayar' end);
  return query
    select a.id, a.kode, a.kanal, a.jenis, a.isi, t.kode_struk, p.nama, a.kontak, a.penanggung_jawab, pj.nama, a.tenggat,
           a.status <> 'selesai' and a.tenggat < (now() at time zone 'Asia/Jayapura')::date, a.status, a.berulang, c.nama, a.dibuat_pada,
           (select coalesce(jsonb_agg(jsonb_build_object('status', x.status, 'catatan', x.catatan, 'oleh', o.nama, 'waktu', x.waktu)
                                      order by x.waktu), '[]'::jsonb)
              from inti.aduan_tindak x join inti.pengguna o on o.id = x.oleh where x.aduan_id = a.id)
      from inti.aduan a
      left join inti.transaksi t on t.id = a.transaksi_id
      left join inti.petani p on p.id = a.petani_id
      left join inti.pengguna pj on pj.id = a.penanggung_jawab
      left join inti.pengguna c on c.id = a.dicatat_oleh
     where (v_semua or a.jenis = 'bayar') and (p_status is null or a.status = p_status)
     order by a.status = 'selesai', a.tenggat, a.dibuat_pada;
end
$$;

create function api_v1.tindak_aduan(p_id uuid, p_status text, p_catatan text, p_penanggung_jawab uuid default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('aduan.kelola');
  v_catatan text := inti.wajib_alasan(p_catatan);
  a inti.aduan;
begin
  select * into a from inti.aduan where id = p_id for update;
  if not found then
    raise exception 'input_tidak_valid:aduan' using errcode = '22023';
  end if;
  if p_status not in ('baru', 'ditindaklanjuti', 'selesai') then
    raise exception 'input_tidak_valid:status' using errcode = '22023';
  end if;
  if p_penanggung_jawab is not null and not exists (select 1 from inti.pengguna where id = p_penanggung_jawab and aktif) then
    raise exception 'input_tidak_valid:penanggung_jawab' using errcode = '22023';
  end if;
  update inti.aduan set status = p_status, penanggung_jawab = coalesce(p_penanggung_jawab, penanggung_jawab, u.id), diubah_pada = now()
   where id = a.id;
  insert into inti.aduan_tindak (aduan_id, oleh, status, catatan) values (a.id, u.id, p_status, v_catatan);
  perform inti.catat_audit(u.id, 'tindak_aduan', 'aduan', a.kode, jsonb_build_object('status', a.status),
                           jsonb_build_object('status', p_status), v_catatan);
end
$$;

create function api_v1.tandai_aduan_berulang(p_id uuid, p_berulang boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('aduan.kelola');
  v_kode text;
begin
  update inti.aduan set berulang = p_berulang, diubah_pada = now() where id = p_id returning kode into v_kode;
  if v_kode is null then
    raise exception 'input_tidak_valid:aduan' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'tandai_aduan_berulang', 'aduan', v_kode, null, jsonb_build_object('berulang', p_berulang), null);
end
$$;

-- Calon penanggung jawab: pengguna web berizin aduan.kelola.
create function api_v1.daftar_penanggung_jawab_aduan() returns table (id uuid, nama text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('aduan.kelola');
  return query select g.id, g.nama from inti.pengguna g
                where g.aktif and inti.punya_izin(g.id, 'aduan.kelola', 'web') order by g.nama;
end
$$;

-- Audit per bidang: pendamping juga melihat pengaduan.
create or replace function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan',
                                               'pembayaran', 'fee')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname')
             when 'pendamping' then (p_objek = 'petani' and p_aksi <> 'baca_rekening') or p_objek = 'aduan'
             else false
           end)
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil: verifikasi, masuk/riwayat petani, kirim/cek pengaduan terbuka untuk anon (publik).
-- ---------------------------------------------------------------------------
revoke execute on function inti.ip_peminta(), inti.lewat_batas(text, int, int, text, int, boolean), inti.catat_percobaan(text, boolean, text),
  inti.kode_struk_bersih(text), inti.samarkan_nama(text), inti.petani_dari_token(text), inti.tambah_hari_kerja(date, int),
  inti.kode_aduan(), inti.buat_aduan(text, text, text, text, uuid, text, uuid)
  from public;
revoke execute on function
  api_v1.verifikasi_struk(text), api_v1.masuk_petani(text, text), api_v1.riwayat_petani(text), api_v1.keluar_petani(text),
  api_v1.kirim_aduan(text, text, text, text, text), api_v1.cek_aduan(text), api_v1.catat_aduan(text, text, text, text, uuid, text),
  api_v1.daftar_aduan(text), api_v1.tindak_aduan(uuid, text, text, uuid), api_v1.tandai_aduan_berulang(uuid, boolean),
  api_v1.daftar_penanggung_jawab_aduan()
from public, anon, authenticated, service_role;
grant execute on function
  api_v1.verifikasi_struk(text), api_v1.masuk_petani(text, text), api_v1.riwayat_petani(text), api_v1.keluar_petani(text),
  api_v1.kirim_aduan(text, text, text, text, text), api_v1.cek_aduan(text)
to anon, authenticated;
grant execute on function
  api_v1.catat_aduan(text, text, text, text, uuid, text), api_v1.daftar_aduan(text), api_v1.tindak_aduan(uuid, text, text, uuid),
  api_v1.tandai_aduan_berulang(uuid, boolean), api_v1.daftar_penanggung_jawab_aduan()
to authenticated;
