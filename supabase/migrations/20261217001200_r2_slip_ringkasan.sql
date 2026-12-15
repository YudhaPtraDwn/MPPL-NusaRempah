-- Rilis 2, bagian 3 (dokumen v3.2: F10, P12 bagian ringkasan bulanan)
--  * F10  Slip transaksi: dikirim pengumpul lewat WhatsApp (pengganti SMS berbayar, keputusan Rilis 1).
--         Setiap kiriman dicatat supaya "slip terkirim ≥ 95%" (Gate 3) bisa diukur; kirim ulang dari riwayat.
--         Slip koreksi dikirim setelah koreksi disetujui.
--  * P12  Ringkasan bulanan tiap tanggal 1 untuk petani binaan: jumlah transaksi, berat, nilai, dibayar, sisa.
--  Catatan jujur: "terkirim" = pengumpul membuka WhatsApp berisi slip untuk nomor petani; sampainya pesan
--  tidak bisa dipastikan aplikasi (tanpa layanan berbayar).
--  Zona waktu bulan: Maluku = WIT (Asia/Jayapura).

create table inti.slip (
  id uuid primary key,                                      -- id_klien antrean (idempoten)
  jenis text not null check (jenis in ('transaksi', 'koreksi', 'ringkasan')),
  transaksi_id uuid references inti.transaksi (id),
  koreksi_id uuid references inti.koreksi (id),
  petani_id uuid not null references inti.petani (id),
  bulan date check (bulan is null or extract(day from bulan) = 1),
  saluran text not null default 'whatsapp' check (saluran in ('whatsapp', 'sms')),
  pengirim uuid not null references inti.pengguna (id),
  waktu_perangkat timestamptz not null,
  dicatat_pada timestamptz not null default now(),
  check ((jenis = 'transaksi') = (transaksi_id is not null and koreksi_id is null and bulan is null)
     and (jenis = 'koreksi') = (koreksi_id is not null and bulan is null)
     and (jenis = 'ringkasan') = (bulan is not null and transaksi_id is null and koreksi_id is null))
);
create index on inti.slip (transaksi_id);
create index on inti.slip (petani_id, bulan);
alter table inti.slip enable row level security;
create trigger slip_append_only before update or delete on inti.slip
  for each row execute function inti.tolak_ubah();

create function inti.bulan_wit(p timestamptz) returns date
language sql immutable set search_path = '' as $$
  select date_trunc('month', p at time zone 'Asia/Jayapura')::date
$$;

-- Ringkasan bulanan satu petani untuk satu bulan (semua pengumpul; nilai berlaku setelah koreksi).
create function inti.ringkasan_petani(p_petani uuid, p_bulan date) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object('petani_id', p_petani, 'bulan', p_bulan,
           'transaksi', count(*), 'berat_gram', coalesce(sum(tb.berat_gram), 0),
           'total', coalesce(sum(s.total), 0), 'terbayar', coalesce(sum(least(s.terbayar, s.total)), 0))
    from inti.transaksi_berlaku tb join inti.status_bayar s on s.transaksi_id = tb.id
   where tb.petani_id = p_petani and inti.bulan_wit(tb.waktu_perangkat) = p_bulan
$$;

create function inti.proses_slip(u inti.pengguna, j jsonb, p_id uuid, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  v_jenis text := j ->> 'jenis';
  v_petani uuid;
  v_trx uuid;
  v_kor uuid;
  v_bulan date;
begin
  if v_jenis = 'transaksi' then
    select t.id, tb.petani_id into v_trx, v_petani
      from inti.transaksi t join inti.transaksi_berlaku tb on tb.id = t.id
     where t.id = (j ->> 'transaksi_id')::uuid and t.pengumpul_id = u.id;
  elsif v_jenis = 'koreksi' then
    select k.id, tb.petani_id into v_kor, v_petani
      from inti.koreksi k join inti.transaksi t on t.id = k.transaksi_id join inti.transaksi_berlaku tb on tb.id = t.id
     where k.id = (j ->> 'koreksi_id')::uuid and k.status = 'disetujui' and t.pengumpul_id = u.id;
  elsif v_jenis = 'ringkasan' then
    v_bulan := (j ->> 'bulan')::date;
    if v_bulan is null or extract(day from v_bulan) <> 1 or v_bulan >= inti.bulan_wit(now()) then
      raise exception 'input_tidak_valid:bulan' using errcode = '22023';
    end if;
    select p.id into v_petani from inti.petani p where p.id = (j ->> 'petani_id')::uuid and p.pengumpul_pj = u.id;
  else
    raise exception 'input_tidak_valid:jenis_slip' using errcode = '22023';
  end if;
  if v_petani is null then
    raise exception 'input_tidak_valid:slip' using errcode = '22023';
  end if;
  insert into inti.slip (id, jenis, transaksi_id, koreksi_id, petani_id, bulan, saluran, pengirim, waktu_perangkat)
  values (p_id, v_jenis, v_trx, v_kor, v_petani, v_bulan, coalesce(j ->> 'saluran', 'whatsapp'), u.id, least(p_waktu, now()));
  return null;
end
$$;

-- ---------------------------------------------------------------------------
-- kirim_antrean: jenis -> izin dan jenis -> proses dipisah ke fungsi sendiri, supaya jenis baru di
-- rilis berikutnya cukup mengganti dua fungsi kecil ini (bukan menulis ulang seluruh kirim_antrean).
-- ---------------------------------------------------------------------------
create function inti.izin_jenis_antrean(p_jenis text) returns text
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
  end
$$;

create function inti.proses_item_antrean(u inti.pengguna, p_jenis text, p_isi jsonb, p_id uuid, p_waktu timestamptz,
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
  end;
end
$$;

create or replace function api_v1.kirim_antrean(p_item jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
  v_perangkat uuid := inti.perangkat_dari_header();
  it jsonb;
  v_id uuid;
  v_jenis text;
  v_waktu timestamptz;
  v_izin text;
  v_hasil jsonb;
  v_ada inti.kiriman;
  v_keluar jsonb := '[]'::jsonb;
begin
  if jsonb_typeof(p_item) <> 'array' or jsonb_array_length(p_item) > 200 then
    raise exception 'input_tidak_valid:item' using errcode = '22023';
  end if;
  for it in select * from jsonb_array_elements(p_item) loop
    begin
      v_id := (it ->> 'id_klien')::uuid;
      v_jenis := it ->> 'jenis';
      v_waktu := (it ->> 'waktu_perangkat')::timestamptz;
    exception when others then
      v_keluar := v_keluar || jsonb_build_object('id_klien', it ->> 'id_klien', 'hasil', 'ditolak', 'galat', 'input_tidak_valid:item');
      continue;
    end;
    select * into v_ada from inti.kiriman where id_klien = v_id;
    if found then
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', v_ada.hasil, 'galat', v_ada.galat, 'ulang', true);
      continue;
    end if;
    v_izin := inti.izin_jenis_antrean(v_jenis);
    begin
      if v_izin is null then
        raise exception 'input_tidak_valid:jenis' using errcode = '22023';
      end if;
      if not inti.punya_izin(u.id, v_izin) then
        raise exception 'izin_ditolak:%', v_izin using errcode = '42501';
      end if;
      if not u.aktif and (u.nonaktif_pada is null or v_waktu > u.nonaktif_pada) then
        raise exception 'akun_nonaktif' using errcode = '42501';
      end if;
      perform set_config('nr.izin', v_izin, true);
      v_hasil := inti.proses_item_antrean(u, v_jenis, it -> 'isi', v_id, v_waktu, v_perangkat);
      insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, waktu_perangkat)
      values (v_id, u.id, v_perangkat, v_jenis, 'diterima', v_waktu);
      v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'diterima', 'data', v_hasil);
    exception when others then
      if sqlstate in ('22023', '42501', '23505', '23503', '23514', '22P02', '22003', 'P0001') then
        insert into inti.kiriman (id_klien, pengguna_id, perangkat_id, jenis, hasil, galat, waktu_perangkat)
        values (v_id, u.id, v_perangkat, coalesce(v_jenis, '?'), 'ditolak',
                case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                     when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end, v_waktu);
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'ditolak',
                      'galat', case when sqlstate in ('22023', '42501', 'P0001') then sqlerrm
                                    when sqlstate = '23505' then 'duplikat' else 'input_tidak_valid:data' end);
      else
        v_keluar := v_keluar || jsonb_build_object('id_klien', v_id, 'hasil', 'coba_lagi');
      end if;
    end;
  end loop;
  perform set_config('nr.izin', '', true);
  update inti.perangkat set terakhir_sinkron = now() where id = v_perangkat;
  return v_keluar;
end
$$;

-- ---------------------------------------------------------------------------
-- Data slip & ringkasan untuk HP pengumpul
-- ---------------------------------------------------------------------------
create function inti.data_slip_pengumpul(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'slip', (select coalesce(jsonb_agg(jsonb_build_object('jenis', x.jenis, 'transaksi_id', x.transaksi_id, 'koreksi_id', x.koreksi_id,
                                                          'petani_id', x.petani_id, 'bulan', x.bulan, 'kali', x.kali, 'terakhir', x.terakhir)),
                             '[]'::jsonb)
               from (select jenis, transaksi_id, koreksi_id, petani_id, bulan, count(*) as kali, max(waktu_perangkat) as terakhir
                       from inti.slip where pengirim = u.id and dicatat_pada > now() - interval '120 days'
                      group by 1, 2, 3, 4, 5) x),
    'ringkasan_bulanan', (select coalesce(jsonb_agg(inti.ringkasan_petani(p.id, b.bulan)
                                                    || jsonb_build_object('petani', p.nama, 'no_hp', p.no_hp)
                                                    order by p.nama), '[]'::jsonb)
                            from inti.petani p
                            cross join (select (inti.bulan_wit(now()) - interval '1 month')::date as bulan) b
                           where p.pengumpul_pj = u.id and p.status = 'aktif' and p.digabung_ke is null
                             and exists (select 1 from inti.transaksi_berlaku tb
                                          where tb.petani_id = p.id and inti.bulan_wit(tb.waktu_perangkat) = b.bulan)))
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
                 else jsonb_build_object('slip', '[]'::jsonb, 'ringkasan_bulanan', '[]'::jsonb) end;
end
$$;

-- ---------------------------------------------------------------------------
-- Ukuran Gate 3 "slip terkirim ≥ 95%" (web: dasbor)
-- ---------------------------------------------------------------------------
create function api_v1.ringkasan_slip(p_hari int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_dari timestamptz := now() - make_interval(days => least(greatest(coalesce(p_hari, 30), 1), 366));
begin
  perform inti.wajib_izin('dasbor.baca');
  return (
    with t as (
      select t.id, t.pengumpul_id, exists (select 1 from inti.slip s where s.transaksi_id = t.id) as terkirim
        from inti.transaksi t where t.waktu_perangkat > v_dari and t.sumber = 'aplikasi'),
    k as (
      select k.id, exists (select 1 from inti.slip s where s.koreksi_id = k.id) as terkirim
        from inti.koreksi k where k.status = 'disetujui' and coalesce(k.diputuskan_keuangan_pada, k.diputuskan_pada) > v_dari),
    r as (
      select p.id, exists (select 1 from inti.slip s where s.jenis = 'ringkasan' and s.petani_id = p.id
                            and s.bulan = (inti.bulan_wit(now()) - interval '1 month')::date) as terkirim
        from inti.petani p
       where p.status = 'aktif' and p.digabung_ke is null and p.pengumpul_pj is not null
         and exists (select 1 from inti.transaksi_berlaku tb where tb.petani_id = p.id
                      and inti.bulan_wit(tb.waktu_perangkat) = (inti.bulan_wit(now()) - interval '1 month')::date))
    select jsonb_build_object(
      'transaksi', (select count(*) from t),
      'terkirim', (select count(*) from t where terkirim),
      'persen', (select case when count(*) = 0 then null
                             else round(100.0 * count(*) filter (where terkirim) / count(*), 1) end from t),
      'koreksi', (select count(*) from k), 'koreksi_terkirim', (select count(*) from k where terkirim),
      'ringkasan_bulan', (inti.bulan_wit(now()) - interval '1 month')::date,
      'ringkasan_petani', (select count(*) from r), 'ringkasan_terkirim', (select count(*) from r where terkirim),
      'per_pengumpul', (select coalesce(jsonb_agg(jsonb_build_object('pengumpul', g.nama, 'transaksi', x.n, 'terkirim', x.ok)
                                                  order by x.ok::numeric / x.n, g.nama), '[]'::jsonb)
                          from (select pengumpul_id, count(*) n, count(*) filter (where terkirim) ok from t group by 1) x
                          join inti.pengguna g on g.id = x.pengumpul_id))
  );
end
$$;

revoke execute on function inti.bulan_wit(timestamptz), inti.ringkasan_petani(uuid, date),
  inti.proses_slip(inti.pengguna, jsonb, uuid, timestamptz), inti.izin_jenis_antrean(text),
  inti.proses_item_antrean(inti.pengguna, text, jsonb, uuid, timestamptz, uuid), inti.data_slip_pengumpul(inti.pengguna)
  from public;
revoke execute on function api_v1.ringkasan_slip(int) from public, anon, authenticated, service_role;
grant execute on function api_v1.ringkasan_slip(int) to authenticated;
