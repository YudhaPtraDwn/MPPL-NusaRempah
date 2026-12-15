-- Rilis 2, bagian 2 (dokumen v3.2: F5, F6, P2; aturan koreksi transaksi yang sudah dibayar)
--  * F5  Status pembayaran petani: keuangan menjadwalkan, lalu lunas lewat transfer (ditandai manual atau
--        cocok dari impor mutasi bank) atau tunai lewat pengumpul (pengumpul konfirmasi serah terima di HP,
--        keputusan pengguna 15 Des 2026). Petani dibayar sesuai struk (nilai berlaku setelah koreksi).
--  * F6  Ekspor daftar bayar (CSV, berita transfer = kode bayar) dan impor mutasi bank -> cocok / tidak cocok.
--  * P2  Fee pengumpul = fee_basis_poin × nilai berdasarkan berat DITERIMA gudang; selisih timbang > ambang
--        menahan fee sampai diperiksa keuangan; belum sampai gudang = "menyusul"; dibayar mingguan.
--  * Koreksi transaksi yang sudah dibayar: disetujui admin, lalu juga keuangan (izin koreksi.setujui_dibayar).
--        Selisih ditagihkan lagi (kurang bayar) atau tampil sebagai lebih bayar di rekonsiliasi.

-- ---------------------------------------------------------------------------
-- Tabel
-- ---------------------------------------------------------------------------
create table inti.bayar (
  id uuid primary key default gen_random_uuid(),
  kode text not null unique check (kode ~ '^NR[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$'),  -- berita transfer
  petani_id uuid not null references inti.petani (id),
  cara text not null check (cara in ('transfer', 'tunai')),
  pengumpul_id uuid references inti.pengguna (id),          -- wajib untuk tunai: yang menyerahkan uang
  jumlah bigint not null check (jumlah > 0),
  status text not null default 'dijadwalkan' check (status in ('dijadwalkan', 'dibayar', 'batal')),
  tanggal_jadwal date not null,
  catatan text,
  dijadwalkan_oleh uuid not null references inti.pengguna (id),
  dijadwalkan_pada timestamptz not null default now(),
  dibayar_pada timestamptz,
  dibayar_oleh uuid references inti.pengguna (id),
  sumber_lunas text check (sumber_lunas in ('manual', 'impor', 'hp')),
  rujukan text,
  dibatalkan_oleh uuid references inti.pengguna (id),
  check (cara <> 'tunai' or pengumpul_id is not null),
  check ((status = 'dibayar') = (dibayar_pada is not null))
);
alter table inti.bayar enable row level security;

create table inti.bayar_transaksi (
  bayar_id uuid not null references inti.bayar (id),
  transaksi_id uuid not null references inti.transaksi (id),
  jumlah bigint not null check (jumlah > 0),
  primary key (bayar_id, transaksi_id)
);
create index on inti.bayar_transaksi (transaksi_id);
alter table inti.bayar_transaksi enable row level security;

-- Baris mutasi bank yang pernah diimpor (impor ulang berkas yang sama tidak melunasi dua kali).
create table inti.mutasi_bank (
  id bigint generated always as identity primary key,
  tanggal date not null,
  jumlah bigint not null,
  keterangan text not null default '',
  rujukan text not null default '',
  hasil text not null,
  bayar_id uuid references inti.bayar (id),
  diimpor_oleh uuid not null references inti.pengguna (id),
  diimpor_pada timestamptz not null default now()
);
create unique index mutasi_bank_unik on inti.mutasi_bank (tanggal, jumlah, keterangan, rujukan);
alter table inti.mutasi_bank enable row level security;

create table inti.fee_bayar (
  id uuid primary key default gen_random_uuid(),
  pengumpul_id uuid not null references inti.pengguna (id),
  jumlah bigint not null check (jumlah > 0),
  rujukan text,
  dibayar_oleh uuid not null references inti.pengguna (id),
  dibayar_pada timestamptz not null default now()
);
alter table inti.fee_bayar enable row level security;

create table inti.fee_bayar_transaksi (
  transaksi_id uuid primary key references inti.transaksi (id),   -- fee satu transaksi dibayar sekali
  fee_bayar_id uuid not null references inti.fee_bayar (id),
  jumlah bigint not null check (jumlah >= 0)
);
alter table inti.fee_bayar_transaksi enable row level security;

-- Penerimaan bertanda selisih yang sudah diperiksa keuangan: fee-nya tidak ditahan lagi.
create table inti.periksa_penerimaan (
  penerimaan_id uuid primary key references inti.penerimaan (id),
  oleh uuid not null references inti.pengguna (id),
  alasan text not null,
  waktu timestamptz not null default now()
);
alter table inti.periksa_penerimaan enable row level security;

create trigger bayar_transaksi_append_only before update or delete on inti.bayar_transaksi
  for each row execute function inti.tolak_ubah();
create trigger mutasi_bank_append_only before update or delete on inti.mutasi_bank
  for each row execute function inti.tolak_ubah();
create trigger fee_bayar_append_only before update or delete on inti.fee_bayar
  for each row execute function inti.tolak_ubah();
create trigger fee_bayar_transaksi_append_only before update or delete on inti.fee_bayar_transaksi
  for each row execute function inti.tolak_ubah();
create trigger periksa_penerimaan_append_only before update or delete on inti.periksa_penerimaan
  for each row execute function inti.tolak_ubah();

-- ---------------------------------------------------------------------------
-- Status bayar & fee per transaksi
-- ---------------------------------------------------------------------------
create view inti.status_bayar as
select tb.id as transaksi_id,
       inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas) as total,
       coalesce(sum(bt.jumlah) filter (where b.status = 'dibayar'), 0)::bigint as terbayar,
       coalesce(sum(bt.jumlah) filter (where b.status = 'dijadwalkan'), 0)::bigint as dijadwalkan,
       max(b.dibayar_pada) filter (where b.status = 'dibayar') as dibayar_pada,
       (array_agg(b.cara order by b.dijadwalkan_pada desc) filter (where b.status <> 'batal'))[1] as cara
  from inti.transaksi_berlaku tb
  left join inti.bayar_transaksi bt on bt.transaksi_id = tb.id
  left join inti.bayar b on b.id = bt.bayar_id
 group by tb.id, tb.berat_gram, tb.harga_id, tb.kelas;

create function inti.label_bayar(p_total bigint, p_terbayar bigint, p_dijadwalkan bigint) returns text
language sql immutable set search_path = '' as $$
  select case when p_terbayar > p_total then 'lebih_bayar'
              when p_terbayar = p_total then 'dibayar'
              when p_dijadwalkan > 0 then 'dijadwalkan'
              when p_terbayar > 0 then 'sebagian'
              else 'belum' end
$$;

-- Sama persis dengan feeTransaksi() di packages/nr_core (pembulatan ke rupiah terdekat).
create function inti.fee_transaksi(p_total bigint, p_tercatat bigint, p_timbang bigint) returns bigint
language sql stable set search_path = '' as $$
  select case when coalesce(p_tercatat, 0) <= 0 then 0::bigint else
    floor((p_total::numeric * (select nilai::int from inti.parameter where kunci = 'fee_basis_poin')
           * least(p_timbang, p_tercatat) * 2 + p_tercatat::numeric * 10000) / (p_tercatat::numeric * 10000 * 2))::bigint end
$$;

create view inti.fee_rinci as
select tb.id as transaksi_id, tb.kode_struk, tb.pengumpul_id, tb.wilayah_id, tb.waktu_perangkat,
       inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas) as total,
       r.id as penerimaan_id, r.selisih_persen, r.perlu_periksa,
       (pr.penerimaan_id is not null) as diperiksa,
       coalesce(fb.jumlah, case when r.id is null then 0
                                else inti.fee_transaksi(inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas),
                                                        r.berat_tercatat_gram, r.berat_timbang_gram) end) as fee,
       fb.fee_bayar_id,
       case when fb.transaksi_id is not null then 'dibayar'
            when r.id is null then 'menyusul'
            when r.perlu_periksa and pr.penerimaan_id is null then 'ditahan'
            else 'siap' end as status
  from inti.transaksi_berlaku tb
  left join inti.penerimaan_transaksi pt on pt.transaksi_id = tb.id
  left join inti.penerimaan r on r.id = pt.penerimaan_id
  left join inti.periksa_penerimaan pr on pr.penerimaan_id = r.id
  left join inti.fee_bayar_transaksi fb on fb.transaksi_id = tb.id;

create function inti.kode_bayar() returns text
language plpgsql volatile set search_path = '' as $$
declare
  v text;
begin
  loop
    select 'NR' || string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
      into v from generate_series(1, 6);
    exit when not exists (select 1 from inti.bayar where kode = v);
  end loop;
  return v;
end
$$;

-- Audit per bidang: keuangan juga melihat pembayaran & fee.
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
             when 'pendamping' then p_objek = 'petani' and p_aksi <> 'baca_rekening'
             else false
           end)
$$;

-- ---------------------------------------------------------------------------
-- F5/F6: pembayaran petani (web keuangan)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_tagihan(p_wilayah smallint default null)
returns table (transaksi_id uuid, kode_struk text, waktu timestamptz, wilayah_id smallint, petani_id uuid, petani text,
               pengumpul_id uuid, pengumpul text, total bigint, terbayar bigint, sisa bigint, umur_hari int,
               rekening_ada boolean, dikoreksi boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('bayar.kelola');
  return query
    select tb.id, tb.kode_struk, tb.waktu_perangkat, tb.wilayah_id, tb.petani_id, p.nama, tb.pengumpul_id, g.nama,
           s.total, s.terbayar, s.total - s.terbayar, (current_date - tb.waktu_perangkat::date)::int,
           (p.rekening_no is not null and p.rekening_bank is not null), tb.dikoreksi
      from inti.transaksi_berlaku tb
      join inti.status_bayar s on s.transaksi_id = tb.id
      join inti.petani p on p.id = tb.petani_id
      join inti.pengguna g on g.id = tb.pengumpul_id
     where s.total > s.terbayar and s.dijadwalkan = 0
       and (p_wilayah is null or tb.wilayah_id = p_wilayah)
     order by tb.waktu_perangkat;
end
$$;

create function api_v1.jadwalkan_bayar(p_transaksi uuid[], p_cara text, p_tanggal date default null, p_catatan text default null)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  g record;
  v_id uuid;
  v_kode text;
  v_keluar jsonb := '[]'::jsonb;
begin
  if p_cara not in ('transfer', 'tunai') then
    raise exception 'input_tidak_valid:cara' using errcode = '22023';
  end if;
  if coalesce(cardinality(p_transaksi), 0) = 0 or cardinality(p_transaksi) > 500 then
    raise exception 'input_tidak_valid:tagihan' using errcode = '22023';
  end if;
  -- Kunci transaksi supaya dua keuangan tidak menjadwalkan tagihan yang sama bersamaan.
  perform 1 from inti.transaksi where id = any (p_transaksi) order by id for update;
  if (select count(*) from inti.transaksi where id = any (p_transaksi)) <> cardinality(array(select distinct unnest(p_transaksi)))
     or exists (select 1 from inti.status_bayar s where s.transaksi_id = any (p_transaksi)
                 and (s.total <= s.terbayar or s.dijadwalkan > 0)) then
    raise exception 'input_tidak_valid:tagihan' using errcode = '22023';
  end if;
  -- Satu pembayaran per petani (transfer) atau per petani + pengumpul penyerah (tunai).
  for g in
    select tb.petani_id, case when p_cara = 'tunai' then tb.pengumpul_id end as pengumpul_id,
           sum(s.total - s.terbayar)::bigint as jumlah, array_agg(tb.id) as ids
      from inti.transaksi_berlaku tb join inti.status_bayar s on s.transaksi_id = tb.id
     where tb.id = any (p_transaksi)
     group by 1, 2
  loop
    if p_cara = 'transfer' and not exists (select 1 from inti.petani p where p.id = g.petani_id
                                            and p.rekening_no is not null and p.rekening_bank is not null) then
      raise exception 'rekening_kosong' using errcode = 'P0001';
    end if;
    v_kode := inti.kode_bayar();
    insert into inti.bayar (kode, petani_id, cara, pengumpul_id, jumlah, tanggal_jadwal, catatan, dijadwalkan_oleh)
    values (v_kode, g.petani_id, p_cara, g.pengumpul_id, g.jumlah, coalesce(p_tanggal, current_date), nullif(btrim(p_catatan), ''), u.id)
    returning id into v_id;
    insert into inti.bayar_transaksi (bayar_id, transaksi_id, jumlah)
    select v_id, s.transaksi_id, s.total - s.terbayar from inti.status_bayar s where s.transaksi_id = any (g.ids);
    perform inti.catat_audit(u.id, 'jadwalkan_bayar', 'pembayaran', v_kode, null,
                             jsonb_build_object('cara', p_cara, 'jumlah', g.jumlah, 'transaksi', to_jsonb(g.ids)), p_catatan);
    v_keluar := v_keluar || jsonb_build_object('id', v_id, 'kode', v_kode, 'jumlah', g.jumlah, 'cara', p_cara,
                                               'petani', (select nama from inti.petani where id = g.petani_id));
  end loop;
  return v_keluar;
end
$$;

create function api_v1.daftar_bayar(p_status text default null, p_batas int default 500)
returns table (id uuid, kode text, petani_id uuid, petani text, cara text, pengumpul text, jumlah bigint, status text,
               tanggal_jadwal date, dijadwalkan_oleh text, dibayar_pada timestamptz, sumber_lunas text, rujukan text,
               struk text[], catatan text)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('bayar.kelola');
  return query
    select b.id, b.kode, b.petani_id, p.nama, b.cara, g.nama, b.jumlah, b.status, b.tanggal_jadwal, d.nama,
           b.dibayar_pada, b.sumber_lunas, b.rujukan,
           array(select t.kode_struk from inti.bayar_transaksi bt join inti.transaksi t on t.id = bt.transaksi_id
                  where bt.bayar_id = b.id order by t.kode_struk), b.catatan
      from inti.bayar b
      join inti.petani p on p.id = b.petani_id
      join inti.pengguna d on d.id = b.dijadwalkan_oleh
      left join inti.pengguna g on g.id = b.pengumpul_id
     where p_status is null or b.status = p_status
     order by b.dijadwalkan_pada desc
     limit least(greatest(coalesce(p_batas, 500), 1), 2000);
end
$$;

-- Daftar untuk bank: rekening tampil lengkap hanya di sini (keuangan) dan tercatat di audit.
create function api_v1.ekspor_daftar_bayar()
returns table (kode text, petani text, bank text, nomor_rekening text, atas_nama text, jumlah bigint, tanggal_jadwal date)
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  v_n int;
begin
  if not inti.punya_izin(u.id, 'petani.baca_rekening', current_setting('nr.kanal', true)) then
    raise exception 'izin_ditolak:petani.baca_rekening' using errcode = '42501';
  end if;
  select count(*) into v_n from inti.bayar where status = 'dijadwalkan' and cara = 'transfer';
  perform inti.catat_audit(u.id, 'ekspor_daftar_bayar', 'pembayaran', null, null, jsonb_build_object('baris', v_n), null);
  return query
    select b.kode, p.nama, p.rekening_bank, p.rekening_no, p.rekening_nama, b.jumlah, b.tanggal_jadwal
      from inti.bayar b join inti.petani p on p.id = b.petani_id
     where b.status = 'dijadwalkan' and b.cara = 'transfer'
     order by b.tanggal_jadwal, p.nama;
end
$$;

create function api_v1.tandai_dibayar(p_bayar uuid, p_rujukan text, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  b inti.bayar;
begin
  select * into b from inti.bayar where id = p_bayar and status = 'dijadwalkan' for update;
  if not found then
    raise exception 'input_tidak_valid:bayar' using errcode = '22023';
  end if;
  -- Tunai hanya dilunasi oleh pengumpul yang menyerahkan (konfirmasi di HP).
  if b.cara <> 'transfer' then
    raise exception 'input_tidak_valid:cara' using errcode = '22023';
  end if;
  if length(btrim(coalesce(p_rujukan, ''))) < 3 then
    raise exception 'input_tidak_valid:rujukan' using errcode = '22023';
  end if;
  update inti.bayar set status = 'dibayar', dibayar_pada = now(), dibayar_oleh = u.id, sumber_lunas = 'manual',
         rujukan = btrim(p_rujukan) where id = b.id;
  perform inti.catat_audit(u.id, 'tandai_dibayar', 'pembayaran', b.kode, null,
                           jsonb_build_object('jumlah', b.jumlah, 'rujukan', btrim(p_rujukan)), v_alasan);
end
$$;

create function api_v1.batalkan_bayar(p_bayar uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  b inti.bayar;
begin
  select * into b from inti.bayar where id = p_bayar and status = 'dijadwalkan' for update;
  if not found then
    raise exception 'input_tidak_valid:bayar' using errcode = '22023';
  end if;
  update inti.bayar set status = 'batal', dibatalkan_oleh = u.id where id = b.id;
  perform inti.catat_audit(u.id, 'batalkan_bayar', 'pembayaran', b.kode, jsonb_build_object('jumlah', b.jumlah), null, v_alasan);
end
$$;

-- p_baris: [{tanggal, jumlah, keterangan, rujukan}] hasil baca CSV mutasi bank di peramban.
create function api_v1.impor_mutasi_bank(p_baris jsonb) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('bayar.kelola');
  r jsonb;
  i int := 0;
  v_tgl date;
  v_jml bigint;
  v_ket text;
  v_ruj text;
  v_kode text;
  v_hasil text;
  b inti.bayar;
  v_keluar jsonb := '[]'::jsonb;
  v_cocok int := 0;
begin
  if jsonb_typeof(p_baris) <> 'array' or jsonb_array_length(p_baris) > 2000 then
    raise exception 'input_tidak_valid:baris' using errcode = '22023';
  end if;
  for r in select * from jsonb_array_elements(p_baris) loop
    i := i + 1;
    b := null;
    v_kode := null;
    begin
      v_tgl := (r ->> 'tanggal')::date;
      v_jml := abs(round((r ->> 'jumlah')::numeric))::bigint;
      v_ket := left(btrim(coalesce(r ->> 'keterangan', '')), 300);
      v_ruj := left(btrim(coalesce(r ->> 'rujukan', '')), 100);
      if v_tgl is null or v_jml <= 0 then
        raise exception 'x';
      end if;
    exception when others then
      v_keluar := v_keluar || jsonb_build_object('baris', i, 'hasil', 'baris_tidak_valid');
      continue;
    end;
    if exists (select 1 from inti.mutasi_bank m where m.tanggal = v_tgl and m.jumlah = v_jml and m.keterangan = v_ket
                and m.rujukan = v_ruj) then
      v_keluar := v_keluar || jsonb_build_object('baris', i, 'tanggal', v_tgl, 'jumlah', v_jml, 'keterangan', v_ket,
                                                 'hasil', 'sudah_diimpor');
      continue;
    end if;
    v_kode := substring(upper(v_ket) from 'NR[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}');
    if v_kode is not null then
      select * into b from inti.bayar where kode = v_kode for update;
    end if;
    v_hasil := case when b.id is null then 'kode_tidak_ditemukan'
                    when b.status = 'dibayar' then 'sudah_dibayar'
                    when b.status = 'batal' then 'bayar_dibatalkan'
                    when b.cara <> 'transfer' then 'bukan_transfer'
                    when b.jumlah <> v_jml then 'jumlah_beda'
                    else 'cocok' end;
    if v_hasil = 'cocok' then
      update inti.bayar set status = 'dibayar', dibayar_pada = (v_tgl + time '12:00') at time zone 'Asia/Jakarta',
             dibayar_oleh = u.id, sumber_lunas = 'impor', rujukan = nullif(v_ruj, '') where id = b.id;
      v_cocok := v_cocok + 1;
    end if;
    insert into inti.mutasi_bank (tanggal, jumlah, keterangan, rujukan, hasil, bayar_id, diimpor_oleh)
    values (v_tgl, v_jml, v_ket, v_ruj, v_hasil, b.id, u.id);
    v_keluar := v_keluar || jsonb_build_object('baris', i, 'tanggal', v_tgl, 'jumlah', v_jml, 'keterangan', v_ket, 'kode', v_kode,
                                               'hasil', v_hasil, 'jumlah_bayar', b.jumlah,
                                               'petani', (select nama from inti.petani where id = b.petani_id));
  end loop;
  perform inti.catat_audit(u.id, 'impor_mutasi_bank', 'pembayaran', null, null,
                           jsonb_build_object('baris', i, 'cocok', v_cocok), null);
  return v_keluar;
end
$$;

-- Rekonsiliasi: rata-rata hari bayar (target Gate 3: ≤ 8 hari), tunggakan, lebih bayar setelah koreksi.
create function api_v1.ringkasan_bayar(p_hari int default 30) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  v_hari int := least(greatest(coalesce(p_hari, 30), 1), 366);
begin
  perform inti.wajib_izin('bayar.kelola');
  return jsonb_build_object(
    'rata_hari_bayar', (select round(avg(extract(epoch from (b.dibayar_pada - t.waktu_perangkat)) / 86400)::numeric, 1)
                          from inti.bayar b join inti.bayar_transaksi bt on bt.bayar_id = b.id
                          join inti.transaksi t on t.id = bt.transaksi_id
                         where b.status = 'dibayar' and b.dibayar_pada > now() - make_interval(days => v_hari)),
    'dibayar_jumlah', (select coalesce(sum(jumlah), 0) from inti.bayar
                        where status = 'dibayar' and dibayar_pada > now() - make_interval(days => v_hari)),
    'tagihan_belum', (select coalesce(sum(s.total - s.terbayar - s.dijadwalkan), 0) from inti.status_bayar s
                       where s.total > s.terbayar + s.dijadwalkan),
    'dijadwalkan', (select coalesce(sum(jumlah), 0) from inti.bayar where status = 'dijadwalkan'),
    'lewat_8_hari', (select count(*) from inti.status_bayar s join inti.transaksi t on t.id = s.transaksi_id
                      where s.total > s.terbayar and t.waktu_perangkat < now() - interval '8 days'),
    'lebih_bayar', (select coalesce(jsonb_agg(jsonb_build_object('transaksi_id', s.transaksi_id, 'kode_struk', t.kode_struk,
                                                                 'petani', p.nama, 'total', s.total, 'terbayar', s.terbayar,
                                                                 'selisih', s.terbayar - s.total)), '[]'::jsonb)
                      from inti.status_bayar s join inti.transaksi_berlaku t on t.id = s.transaksi_id
                      join inti.petani p on p.id = t.petani_id
                     where s.terbayar > s.total));
end
$$;

-- ---------------------------------------------------------------------------
-- Koreksi transaksi yang sudah dibayar: admin lalu keuangan
-- ---------------------------------------------------------------------------
alter table inti.koreksi drop constraint koreksi_status_check;
alter table inti.koreksi add constraint koreksi_status_check
  check (status in ('menunggu', 'menunggu_keuangan', 'disetujui', 'ditolak', 'ditarik'));
alter table inti.koreksi add column penyetuju_keuangan uuid references inti.pengguna (id),
                         add column diputuskan_keuangan_pada timestamptz,
                         add constraint koreksi_keuangan_bukan_pengaju check (penyetuju_keuangan is null or penyetuju_keuangan <> pengaju);
drop index inti.koreksi_satu_menunggu;
create unique index koreksi_satu_menunggu on inti.koreksi (transaksi_id) where status in ('menunggu', 'menunggu_keuangan');

create or replace function api_v1.putuskan_koreksi(p_id uuid, p_setuju boolean, p_alasan text)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('koreksi.setujui');
  v_alasan text := inti.wajib_alasan(p_alasan);
  k inti.koreksi;
  s inti.status_bayar;
  v_status text;
begin
  select * into k from inti.koreksi where id = p_id and status = 'menunggu' for update;
  if not found then
    raise exception 'input_tidak_valid:koreksi' using errcode = '22023';
  end if;
  if k.pengaju = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  select * into s from inti.status_bayar where transaksi_id = k.transaksi_id;
  if p_setuju and s.dijadwalkan > 0 then
    -- Jumlah yang dijadwalkan akan berubah: batalkan jadwal bayar dulu supaya bank tidak membayar nilai lama.
    raise exception 'bayar_terjadwal' using errcode = 'P0001';
  end if;
  v_status := case when not p_setuju then 'ditolak' when s.terbayar > 0 then 'menunggu_keuangan' else 'disetujui' end;
  update inti.koreksi set status = v_status, penyetuju = u.id, alasan_keputusan = v_alasan,
         diputuskan_pada = clock_timestamp() where id = k.id;
  perform inti.catat_audit(u.id, case v_status when 'disetujui' then 'setujui_koreksi' when 'ditolak' then 'tolak_koreksi'
                                               else 'setujui_koreksi_admin' end, 'transaksi',
                           k.transaksi_id::text, null, jsonb_build_object('jenis', k.jenis, 'nilai_baru', k.nilai_baru), v_alasan);
end
$$;

create function api_v1.daftar_koreksi_dibayar()
returns table (id uuid, transaksi_id uuid, kode_struk text, pengaju text, petani text, jenis text, nilai_lama jsonb,
               nilai_baru jsonb, keterangan text, ada_foto boolean, disetujui_admin text, alasan_admin text,
               total_lama bigint, terbayar bigint, diajukan_pada timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui_dibayar');
  return query
    select k.id, k.transaksi_id, t.kode_struk, g.nama, p.nama, k.jenis,
           jsonb_build_object('berat_gram', tb.berat_gram, 'kelas', tb.kelas, 'petani_id', tb.petani_id),
           k.nilai_baru, k.keterangan, k.foto_bukti is not null, a.nama, k.alasan_keputusan, s.total, s.terbayar, k.diajukan_pada
      from inti.koreksi k
      join inti.transaksi t on t.id = k.transaksi_id
      join inti.transaksi_berlaku tb on tb.id = k.transaksi_id
      join inti.status_bayar s on s.transaksi_id = k.transaksi_id
      join inti.pengguna g on g.id = k.pengaju
      join inti.pengguna a on a.id = k.penyetuju
      join inti.petani p on p.id = tb.petani_id
     where k.status = 'menunggu_keuangan'
     order by k.diputuskan_pada;
end
$$;

create function api_v1.foto_bukti_koreksi_dibayar(p_id uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui_dibayar');
  return (select translate(encode(foto_bukti, 'base64'), E'\n\r', '') from inti.koreksi
           where id = p_id and status = 'menunggu_keuangan');
end
$$;

create function api_v1.putuskan_koreksi_dibayar(p_id uuid, p_setuju boolean, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('koreksi.setujui_dibayar');
  v_alasan text := inti.wajib_alasan(p_alasan);
  k inti.koreksi;
begin
  select * into k from inti.koreksi where id = p_id and status = 'menunggu_keuangan' for update;
  if not found then
    raise exception 'input_tidak_valid:koreksi' using errcode = '22023';
  end if;
  if k.pengaju = u.id or k.penyetuju = u.id then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  update inti.koreksi set status = case when p_setuju then 'disetujui' else 'ditolak' end, penyetuju_keuangan = u.id,
         diputuskan_keuangan_pada = clock_timestamp() where id = k.id;
  perform inti.catat_audit(u.id, case when p_setuju then 'setujui_koreksi_dibayar' else 'tolak_koreksi_dibayar' end, 'koreksi',
                           k.id::text, null, jsonb_build_object('transaksi_id', k.transaksi_id, 'jenis', k.jenis,
                                                                'nilai_baru', k.nilai_baru), v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- P2: fee pengumpul (web keuangan)
-- ---------------------------------------------------------------------------
create function api_v1.daftar_fee()
returns table (pengumpul_id uuid, pengumpul text, wilayah_id smallint, siap bigint, n_siap bigint, ditahan bigint, n_ditahan bigint,
               menyusul bigint, n_menyusul bigint, dibayar bigint, terakhir_dibayar timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('fee.kelola');
  return query
    select g.id, g.nama, g.wilayah_id,
           coalesce(sum(f.fee) filter (where f.status = 'siap'), 0)::bigint, count(*) filter (where f.status = 'siap'),
           coalesce(sum(f.fee) filter (where f.status = 'ditahan'), 0)::bigint, count(*) filter (where f.status = 'ditahan'),
           coalesce(sum(inti.fee_transaksi(f.total, 1, 1)) filter (where f.status = 'menyusul'), 0)::bigint,
           count(*) filter (where f.status = 'menyusul'),
           coalesce(sum(f.fee) filter (where f.status = 'dibayar'), 0)::bigint,
           (select max(b.dibayar_pada) from inti.fee_bayar b where b.pengumpul_id = g.id)
      from inti.pengguna g join inti.fee_rinci f on f.pengumpul_id = g.id
     group by g.id, g.nama, g.wilayah_id
     order by g.nama;
end
$$;

create function api_v1.rinci_fee(p_pengumpul uuid)
returns table (transaksi_id uuid, kode_struk text, waktu timestamptz, total bigint, fee bigint, status text,
               penerimaan_id uuid, selisih_persen numeric, diperiksa boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('fee.kelola');
  return query
    select f.transaksi_id, f.kode_struk, f.waktu_perangkat, f.total, f.fee, f.status, f.penerimaan_id, f.selisih_persen, f.diperiksa
      from inti.fee_rinci f where f.pengumpul_id = p_pengumpul
     order by f.waktu_perangkat desc;
end
$$;

create function api_v1.bayar_fee(p_pengumpul uuid, p_rujukan text, p_alasan text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('fee.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
  v_id uuid;
  v_jumlah bigint;
  v_n int;
begin
  if u.id = p_pengumpul then
    raise exception 'tidak_boleh_diri_sendiri' using errcode = 'P0001';
  end if;
  -- Kunci per pengumpul supaya fee tidak terbayar dua kali.
  perform 1 from inti.pengguna where id = p_pengumpul for update;
  select coalesce(sum(fee), 0), count(*) into v_jumlah, v_n from inti.fee_rinci where pengumpul_id = p_pengumpul and status = 'siap';
  if v_jumlah <= 0 then
    raise exception 'input_tidak_valid:fee_kosong' using errcode = '22023';
  end if;
  insert into inti.fee_bayar (pengumpul_id, jumlah, rujukan, dibayar_oleh)
  values (p_pengumpul, v_jumlah, nullif(btrim(p_rujukan), ''), u.id) returning id into v_id;
  insert into inti.fee_bayar_transaksi (transaksi_id, fee_bayar_id, jumlah)
  select transaksi_id, v_id, fee from inti.fee_rinci where pengumpul_id = p_pengumpul and status = 'siap';
  perform inti.catat_audit(u.id, 'bayar_fee', 'fee', p_pengumpul::text, null,
                           jsonb_build_object('jumlah', v_jumlah, 'transaksi', v_n, 'rujukan', p_rujukan), v_alasan);
  return jsonb_build_object('id', v_id, 'jumlah', v_jumlah, 'transaksi', v_n);
end
$$;

create function api_v1.lepas_tahan_fee(p_penerimaan uuid, p_alasan text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('fee.kelola');
  v_alasan text := inti.wajib_alasan(p_alasan);
begin
  if not exists (select 1 from inti.penerimaan where id = p_penerimaan and perlu_periksa) then
    raise exception 'input_tidak_valid:penerimaan' using errcode = '22023';
  end if;
  insert into inti.periksa_penerimaan (penerimaan_id, oleh, alasan) values (p_penerimaan, u.id, v_alasan)
  on conflict (penerimaan_id) do nothing;
  perform inti.catat_audit(u.id, 'lepas_tahan_fee', 'fee', p_penerimaan::text, null, null, v_alasan);
end
$$;

-- ---------------------------------------------------------------------------
-- HP: serah tunai (antrean) + status bayar & fee di tarik_data
-- ---------------------------------------------------------------------------
create function inti.proses_serah_tunai(u inti.pengguna, j jsonb, p_waktu timestamptz) returns jsonb
language plpgsql set search_path = '' as $$
declare
  b inti.bayar;
begin
  select * into b from inti.bayar where id = (j ->> 'bayar_id')::uuid for update;
  if not found or b.cara <> 'tunai' or b.pengumpul_id <> u.id then
    raise exception 'input_tidak_valid:bayar' using errcode = '22023';
  end if;
  if b.status <> 'dijadwalkan' then
    raise exception 'input_tidak_valid:status_bayar' using errcode = '22023';
  end if;
  update inti.bayar set status = 'dibayar', dibayar_pada = least(p_waktu, now()), dibayar_oleh = u.id, sumber_lunas = 'hp'
   where id = b.id;
  perform inti.catat_audit(u.id, 'serah_tunai', 'pembayaran', b.kode, null, jsonb_build_object('jumlah', b.jumlah), null);
  return jsonb_build_object('kode', b.kode);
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
    v_izin := case v_jenis
      when 'petani_daftar' then 'petani.daftar'
      when 'petani_ubah_kontak' then 'petani.ubah_kontak'
      when 'petani_ajukan' then 'petani.ajukan_ubah_sensitif'
      when 'transaksi' then 'transaksi.catat'
      when 'cetak_struk' then 'transaksi.catat'
      when 'koreksi_ajukan' then 'koreksi.ajukan'
      when 'koreksi_tarik' then 'koreksi.ajukan'
      when 'penerimaan' then 'stok.kelola'
      when 'mutasi_keluar' then 'stok.kelola'
      when 'opname' then 'opname.kelola'
      when 'serah_tunai' then 'bayar.serah_tunai'
    end;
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
      v_hasil := case v_jenis
        when 'petani_daftar' then inti.proses_petani_daftar(u, it -> 'isi', v_waktu)
        when 'petani_ubah_kontak' then inti.proses_petani_ubah_kontak(u, it -> 'isi')
        when 'petani_ajukan' then inti.proses_petani_ajukan(u, it -> 'isi')
        when 'transaksi' then inti.proses_transaksi(u, it -> 'isi', v_waktu, v_perangkat)
        when 'cetak_struk' then inti.proses_cetak_struk(u, it -> 'isi', v_waktu)
        when 'koreksi_ajukan' then inti.proses_koreksi_ajukan(u, it -> 'isi', v_waktu)
        when 'koreksi_tarik' then inti.proses_koreksi_tarik(u, it -> 'isi')
        when 'penerimaan' then inti.proses_penerimaan(u, it -> 'isi', v_waktu)
        when 'mutasi_keluar' then inti.proses_mutasi_keluar(u, it -> 'isi', v_waktu)
        when 'opname' then inti.proses_opname(u, it -> 'isi', v_waktu)
        when 'serah_tunai' then inti.proses_serah_tunai(u, it -> 'isi', v_waktu)
      end;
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

-- Data bayar & fee untuk HP pengumpul (ditambahkan ke tarik_data lewat fungsi terpisah supaya
-- tarik_data cukup digabung, tidak ditulis ulang).
create function inti.data_bayar_pengumpul(u inti.pengguna) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'status_bayar', (select coalesce(jsonb_agg(jsonb_build_object('transaksi_id', s.transaksi_id,
                        'status', inti.label_bayar(s.total, s.terbayar, s.dijadwalkan), 'terbayar', s.terbayar,
                        'cara', s.cara, 'dibayar_pada', s.dibayar_pada)), '[]'::jsonb)
                       from inti.status_bayar s join inti.transaksi t on t.id = s.transaksi_id
                      where t.pengumpul_id = u.id and t.waktu_perangkat > now() - interval '90 days'),
    'bayar_tunai', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'kode', b.kode, 'petani', p.nama,
                        'jumlah', b.jumlah, 'status', b.status, 'tanggal_jadwal', b.tanggal_jadwal, 'dibayar_pada', b.dibayar_pada,
                        'struk', array(select t.kode_struk from inti.bayar_transaksi bt join inti.transaksi t on t.id = bt.transaksi_id
                                        where bt.bayar_id = b.id order by t.kode_struk))
                        order by b.tanggal_jadwal), '[]'::jsonb)
                      from inti.bayar b join inti.petani p on p.id = b.petani_id
                     where b.cara = 'tunai' and b.pengumpul_id = u.id
                       and (b.status = 'dijadwalkan' or (b.status = 'dibayar' and b.dibayar_pada > now() - interval '14 days'))),
    'fee', jsonb_build_object(
      'basis_poin', (select nilai::int from inti.parameter where kunci = 'fee_basis_poin'),
      'rinci', (select coalesce(jsonb_agg(jsonb_build_object('transaksi_id', f.transaksi_id, 'fee', f.fee, 'status', f.status)),
                                '[]'::jsonb)
                  from inti.fee_rinci f where f.pengumpul_id = u.id and f.waktu_perangkat > now() - interval '90 days'),
      'menyusul_perkiraan', (select coalesce(sum(inti.fee_transaksi(f.total, 1, 1)), 0) from inti.fee_rinci f
                              where f.pengumpul_id = u.id and f.status = 'menyusul'),
      'dibayar', (select coalesce(jsonb_agg(jsonb_build_object('jumlah', b.jumlah, 'rujukan', b.rujukan, 'dibayar_pada', b.dibayar_pada,
                                  'transaksi', (select count(*) from inti.fee_bayar_transaksi x where x.fee_bayar_id = b.id))
                                  order by b.dibayar_pada desc), '[]'::jsonb)
                    from (select * from inti.fee_bayar where pengumpul_id = u.id order by dibayar_pada desc limit 12) b)))
$$;

-- tarik_data versi Rilis 2 = versi sebelumnya + data bayar & fee untuk pengumpul.
alter function api_v1.tarik_data() rename to tarik_data_r1;
revoke execute on function api_v1.tarik_data_r1() from public, anon, authenticated, service_role;
alter function api_v1.tarik_data_r1() set schema inti;

create function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
begin
  return inti.tarik_data_r1()
         || case when inti.punya_izin(u.id, 'fee.baca_sendiri') then inti.data_bayar_pengumpul(u)
                 else jsonb_build_object('status_bayar', '[]'::jsonb, 'bayar_tunai', '[]'::jsonb) end;
end
$$;

-- ---------------------------------------------------------------------------
-- Hak panggil
-- ---------------------------------------------------------------------------
revoke execute on function inti.label_bayar(bigint, bigint, bigint), inti.fee_transaksi(bigint, bigint, bigint), inti.kode_bayar(),
  inti.proses_serah_tunai(inti.pengguna, jsonb, timestamptz), inti.data_bayar_pengumpul(inti.pengguna), inti.tarik_data_r1()
  from public;
revoke execute on function
  api_v1.daftar_tagihan(smallint), api_v1.jadwalkan_bayar(uuid[], text, date, text), api_v1.daftar_bayar(text, int),
  api_v1.ekspor_daftar_bayar(), api_v1.tandai_dibayar(uuid, text, text), api_v1.batalkan_bayar(uuid, text),
  api_v1.impor_mutasi_bank(jsonb), api_v1.ringkasan_bayar(int), api_v1.daftar_koreksi_dibayar(),
  api_v1.foto_bukti_koreksi_dibayar(uuid), api_v1.putuskan_koreksi_dibayar(uuid, boolean, text), api_v1.daftar_fee(),
  api_v1.rinci_fee(uuid), api_v1.bayar_fee(uuid, text, text), api_v1.lepas_tahan_fee(uuid, text), api_v1.tarik_data()
from public, anon, authenticated, service_role;
grant execute on function
  api_v1.daftar_tagihan(smallint), api_v1.jadwalkan_bayar(uuid[], text, date, text), api_v1.daftar_bayar(text, int),
  api_v1.ekspor_daftar_bayar(), api_v1.tandai_dibayar(uuid, text, text), api_v1.batalkan_bayar(uuid, text),
  api_v1.impor_mutasi_bank(jsonb), api_v1.ringkasan_bayar(int), api_v1.daftar_koreksi_dibayar(),
  api_v1.foto_bukti_koreksi_dibayar(uuid), api_v1.putuskan_koreksi_dibayar(uuid, boolean, text), api_v1.daftar_fee(),
  api_v1.rinci_fee(uuid), api_v1.bayar_fee(uuid, text, text), api_v1.lepas_tahan_fee(uuid, text), api_v1.tarik_data()
to authenticated;
