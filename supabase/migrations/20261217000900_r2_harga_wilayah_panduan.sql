-- Rilis 2, bagian 1 (dokumen v3.2: P9, F13, F7)
--  * P9  Harga acuan berversi per komoditas & wilayah, dengan draf sebelum terbit.
--        harga_acuan tetap hanya berisi harga TERBIT (tidak pernah diubah); draf disimpan terpisah
--        sehingga aturan transaksi, harga_pada, dan tarik_data tidak berubah.
--  * F13 Papan harga gudang: harga yang berlaku hari ini per wilayah (dicetak dari web).
--  * F7  Panduan foto kelas mutu per komoditas & kelas; HP mengunduh hanya yang berubah lalu
--        membukanya tanpa sinyal.

-- P9: draf harga --------------------------------------------------------------------
create table inti.draf_harga (
  id bigint generated always as identity primary key,
  komoditas text not null references inti.komoditas (kode),
  wilayah_id smallint references inti.wilayah (id),      -- null = semua wilayah
  harga_a bigint not null check (harga_a > 0),
  harga_b bigint not null check (harga_b > 0),
  harga_c bigint not null check (harga_c > 0),
  berlaku_dari date not null,
  berlaku_sampai date not null,
  catatan text,
  status text not null default 'draf' check (status in ('draf', 'terbit', 'batal')),
  harga_id bigint references inti.harga_acuan (id),
  dibuat_oleh uuid not null references inti.pengguna (id),
  dibuat_pada timestamptz not null default now(),
  diputuskan_oleh uuid references inti.pengguna (id),
  diputuskan_pada timestamptz,
  check (harga_a >= harga_b and harga_b >= harga_c),
  check (berlaku_sampai >= berlaku_dari)
);
alter table inti.draf_harga enable row level security;

-- Inti penerbitan, dipakai terbitkan_harga (nasional), simpan_harga, dan terbitkan_draf_harga.
-- Versi bernomor per komoditas (unik); tumpang tindih & konfirmasi >15% dihitung per wilayah.
create function inti.terbitkan_harga_inti(u inti.pengguna, p_komoditas text, p_wilayah smallint, p_a bigint, p_b bigint,
                                          p_c bigint, p_dari date, p_sampai date, p_alasan text, p_konfirmasi boolean)
returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_lama inti.harga_acuan;
  v_banding inti.harga_acuan;
  v_versi int;
  v_id bigint;
begin
  if not exists (select 1 from inti.komoditas where kode = p_komoditas) then
    raise exception 'input_tidak_valid:komoditas' using errcode = '22023';
  end if;
  if p_wilayah is not null and not exists (select 1 from inti.wilayah where id = p_wilayah) then
    raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end if;
  if coalesce(p_a, 0) <= 0 or coalesce(p_b, 0) <= 0 or coalesce(p_c, 0) <= 0 then
    raise exception 'input_tidak_valid:harga' using errcode = '22023';
  end if;
  if not (p_a >= p_b and p_b >= p_c) then
    raise exception 'input_tidak_valid:urutan_harga' using errcode = '22023';
  end if;
  if p_dari is null or p_sampai is null or p_sampai < p_dari then
    raise exception 'input_tidak_valid:periode' using errcode = '22023';
  end if;
  -- Kunci baris komoditas supaya dua penerbitan bersamaan tidak mendapat versi yang sama.
  perform 1 from inti.komoditas where kode = p_komoditas for update;
  select * into v_lama from inti.harga_acuan
   where komoditas = p_komoditas and wilayah_id is not distinct from p_wilayah
   order by versi desc limit 1;
  if v_lama.id is not null and p_dari <= v_lama.berlaku_sampai then
    raise exception 'input_tidak_valid:periode_tumpang_tindih' using errcode = '22023';
  end if;
  -- Harga wilayah pertama dibandingkan dengan harga nasional yang berlaku saat itu.
  -- (coalesce tidak dipakai: variabel baris kosong tetap dianggap bukan NULL.)
  if v_lama.id is not null then
    v_banding := v_lama;
  else
    v_banding := inti.harga_pada(p_komoditas, p_wilayah, p_dari);
  end if;
  if v_banding.id is not null and not coalesce(p_konfirmasi, false)
     and (abs(p_a - v_banding.harga_a) * 100 > v_banding.harga_a * 15 or abs(p_b - v_banding.harga_b) * 100 > v_banding.harga_b * 15
          or abs(p_c - v_banding.harga_c) * 100 > v_banding.harga_c * 15) then
    raise exception 'perlu_konfirmasi_harga' using errcode = 'P0001';
  end if;
  v_versi := coalesce((select max(versi) from inti.harga_acuan where komoditas = p_komoditas), 0) + 1;
  insert into inti.harga_acuan (komoditas, versi, wilayah_id, harga_a, harga_b, harga_c, berlaku_dari, berlaku_sampai, dibuat_oleh)
  values (p_komoditas, v_versi, p_wilayah, p_a, p_b, p_c, p_dari, p_sampai, u.id) returning id into v_id;
  perform inti.catat_audit(u.id, 'terbitkan_harga', 'harga_acuan', v_id::text,
                           case when v_banding.id is null then null
                                else jsonb_build_object('versi', v_banding.versi, 'a', v_banding.harga_a, 'b', v_banding.harga_b,
                                                        'c', v_banding.harga_c) end,
                           jsonb_build_object('komoditas', p_komoditas, 'wilayah_id', p_wilayah, 'versi', v_versi, 'a', p_a,
                                              'b', p_b, 'c', p_c, 'dari', p_dari, 'sampai', p_sampai), p_alasan);
  return jsonb_build_object('id', v_id, 'versi', v_versi);
end
$$;

-- API lama (Rilis 1) tetap ada: harga nasional langsung terbit.
create or replace function api_v1.terbitkan_harga(p_komoditas text, p_a bigint, p_b bigint, p_c bigint, p_dari date,
                                                  p_sampai date, p_alasan text, p_konfirmasi boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  return inti.terbitkan_harga_inti(u, p_komoditas, null, p_a, p_b, p_c, p_dari, p_sampai, v_alasan, p_konfirmasi);
end
$$;

-- Simpan harga untuk satu wilayah (atau semua): sebagai draf, atau langsung terbit.
create function api_v1.simpan_harga(p_komoditas text, p_wilayah smallint, p_a bigint, p_b bigint, p_c bigint, p_dari date,
                                    p_sampai date, p_alasan text, p_draf boolean default false,
                                    p_konfirmasi boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_id bigint;
begin
  if not coalesce(p_draf, false) then
    return inti.terbitkan_harga_inti(u, p_komoditas, p_wilayah, p_a, p_b, p_c, p_dari, p_sampai, v_alasan, p_konfirmasi);
  end if;
  if not exists (select 1 from inti.komoditas where kode = p_komoditas)
     or (p_wilayah is not null and not exists (select 1 from inti.wilayah where id = p_wilayah)) then
    raise exception 'input_tidak_valid:komoditas' using errcode = '22023';
  end if;
  if coalesce(p_a, 0) <= 0 or coalesce(p_b, 0) <= 0 or coalesce(p_c, 0) <= 0 then
    raise exception 'input_tidak_valid:harga' using errcode = '22023';
  end if;
  if not (p_a >= p_b and p_b >= p_c) then
    raise exception 'input_tidak_valid:urutan_harga' using errcode = '22023';
  end if;
  if p_dari is null or p_sampai is null or p_sampai < p_dari then
    raise exception 'input_tidak_valid:periode' using errcode = '22023';
  end if;
  insert into inti.draf_harga (komoditas, wilayah_id, harga_a, harga_b, harga_c, berlaku_dari, berlaku_sampai, catatan, dibuat_oleh)
  values (p_komoditas, p_wilayah, p_a, p_b, p_c, p_dari, p_sampai, v_alasan, u.id) returning id into v_id;
  perform inti.catat_audit(u.id, 'simpan_draf_harga', 'harga_acuan', 'draf:' || v_id, null,
                           jsonb_build_object('komoditas', p_komoditas, 'wilayah_id', p_wilayah, 'a', p_a, 'b', p_b, 'c', p_c,
                                              'dari', p_dari, 'sampai', p_sampai), v_alasan);
  return jsonb_build_object('id_draf', v_id);
end
$$;

create function api_v1.daftar_draf_harga()
returns table (id bigint, komoditas text, wilayah_id smallint, harga_a bigint, harga_b bigint, harga_c bigint,
               berlaku_dari date, berlaku_sampai date, catatan text, dibuat_oleh text, dibuat_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('harga.kelola');
  return query
    select d.id, d.komoditas, d.wilayah_id, d.harga_a, d.harga_b, d.harga_c, d.berlaku_dari, d.berlaku_sampai, d.catatan,
           g.nama, d.dibuat_pada
      from inti.draf_harga d join inti.pengguna g on g.id = d.dibuat_oleh
     where d.status = 'draf'
     order by d.berlaku_dari, d.komoditas;
end
$$;

create function api_v1.terbitkan_draf_harga(p_id bigint, p_alasan text, p_konfirmasi boolean default false)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  d inti.draf_harga;
  r jsonb;
begin
  select * into d from inti.draf_harga where id = p_id and status = 'draf' for update;
  if not found then
    raise exception 'input_tidak_valid:draf' using errcode = '22023';
  end if;
  r := inti.terbitkan_harga_inti(u, d.komoditas, d.wilayah_id, d.harga_a, d.harga_b, d.harga_c, d.berlaku_dari,
                                 d.berlaku_sampai, v_alasan, p_konfirmasi);
  update inti.draf_harga set status = 'terbit', harga_id = (r ->> 'id')::bigint, diputuskan_oleh = u.id,
         diputuskan_pada = now() where id = d.id;
  return r;
end
$$;

create function api_v1.batalkan_draf_harga(p_id bigint, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  update inti.draf_harga set status = 'batal', diputuskan_oleh = u.id, diputuskan_pada = now()
   where id = p_id and status = 'draf';
  if not found then
    raise exception 'input_tidak_valid:draf' using errcode = '22023';
  end if;
  perform inti.catat_audit(u.id, 'batalkan_draf_harga', 'harga_acuan', 'draf:' || p_id, null, null, v_alasan);
end
$$;

-- F13: papan harga = harga yang berlaku hari ini (zona waktu wilayah) per komoditas.
create function api_v1.papan_harga(p_wilayah smallint)
returns table (komoditas text, nama_komoditas text, versi int, berlaku_untuk text, harga_a bigint, harga_b bigint,
               harga_c bigint, berlaku_dari date, berlaku_sampai date)
language plpgsql stable security definer set search_path = '' as $$
declare
  v_hari date;
begin
  perform inti.wajib_izin('harga.baca');
  if not exists (select 1 from inti.wilayah where id = p_wilayah) then
    raise exception 'input_tidak_valid:wilayah' using errcode = '22023';
  end if;
  v_hari := inti.tanggal_lokal(now(), p_wilayah);
  return query
    select k.kode, k.nama, h.versi, case when h.wilayah_id is null then 'Semua wilayah' else 'Wilayah ini' end,
           h.harga_a, h.harga_b, h.harga_c, h.berlaku_dari, h.berlaku_sampai
      from inti.komoditas k
      cross join lateral (select * from inti.harga_pada(k.kode, p_wilayah, v_hari)) h
     where h.id is not null
     order by k.kode;
end
$$;

-- F7: panduan foto kelas mutu --------------------------------------------------------
create table inti.panduan_mutu (
  komoditas text not null references inti.komoditas (kode),
  kelas text not null check (inti.cek_kelas(kelas)),
  ciri text not null check (length(ciri) between 5 and 600),
  foto bytea check (foto is null or octet_length(foto) <= 300000),
  diubah_oleh uuid references inti.pengguna (id),
  diubah_pada timestamptz not null default clock_timestamp(),
  primary key (komoditas, kelas)
);
alter table inti.panduan_mutu enable row level security;

create function api_v1.simpan_panduan_mutu(p_komoditas text, p_kelas text, p_ciri text, p_foto_base64 text, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('harga.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_foto bytea;
  v_ciri text := btrim(coalesce(p_ciri, ''));
begin
  if not exists (select 1 from inti.komoditas where kode = p_komoditas) or not coalesce(inti.cek_kelas(p_kelas), false) then
    raise exception 'input_tidak_valid:komoditas' using errcode = '22023';
  end if;
  if length(v_ciri) < 5 or length(v_ciri) > 600 then
    raise exception 'input_tidak_valid:ciri' using errcode = '22023';
  end if;
  if p_foto_base64 is not null then
    begin
      v_foto := decode(p_foto_base64, 'base64');
    exception when others then
      raise exception 'input_tidak_valid:foto' using errcode = '22023';
    end;
    -- Hanya JPEG atau PNG, maksimal 300 KB (HP kelas bawah).
    if octet_length(v_foto) > 300000
       or not (substr(v_foto, 1, 3) = '\xffd8ff'::bytea or substr(v_foto, 1, 4) = '\x89504e47'::bytea) then
      raise exception 'input_tidak_valid:foto' using errcode = '22023';
    end if;
  end if;
  insert into inti.panduan_mutu (komoditas, kelas, ciri, foto, diubah_oleh)
  values (p_komoditas, p_kelas, v_ciri, v_foto, u.id)
  on conflict (komoditas, kelas) do update
    set ciri = excluded.ciri, foto = coalesce(excluded.foto, inti.panduan_mutu.foto), diubah_oleh = excluded.diubah_oleh,
        diubah_pada = clock_timestamp();
  perform inti.catat_audit(u.id, 'ubah_panduan_mutu', 'panduan_mutu', p_komoditas || ':' || p_kelas, null,
                           jsonb_build_object('ciri', v_ciri, 'foto_baru', v_foto is not null), v_alasan);
end
$$;

-- p_sejak = diubah_pada terbesar yang sudah dimiliki HP (dari server, bukan jam HP).
create function api_v1.panduan_mutu(p_sejak timestamptz default null)
returns table (komoditas text, kelas text, ciri text, foto text, diubah_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('harga.baca');
  return query
    select m.komoditas, m.kelas, m.ciri, translate(encode(m.foto, 'base64'), E'\n\r', ''), m.diubah_pada
      from inti.panduan_mutu m
     where p_sejak is null or m.diubah_pada > p_sejak
     order by m.komoditas, m.kelas;
end
$$;

-- Hak panggil ------------------------------------------------------------------------
revoke execute on function inti.terbitkan_harga_inti(inti.pengguna, text, smallint, bigint, bigint, bigint, date, date, text, boolean)
  from public;
revoke execute on function
  api_v1.simpan_harga(text, smallint, bigint, bigint, bigint, date, date, text, boolean, boolean),
  api_v1.daftar_draf_harga(),
  api_v1.terbitkan_draf_harga(bigint, text, boolean),
  api_v1.batalkan_draf_harga(bigint, text),
  api_v1.papan_harga(smallint),
  api_v1.simpan_panduan_mutu(text, text, text, text, text),
  api_v1.panduan_mutu(timestamptz)
from public, anon, authenticated, service_role;
grant execute on function
  api_v1.simpan_harga(text, smallint, bigint, bigint, bigint, date, date, text, boolean, boolean),
  api_v1.daftar_draf_harga(),
  api_v1.terbitkan_draf_harga(bigint, text, boolean),
  api_v1.batalkan_draf_harga(bigint, text),
  api_v1.papan_harga(smallint),
  api_v1.simpan_panduan_mutu(text, text, text, text, text),
  api_v1.panduan_mutu(timestamptz)
to authenticated;
