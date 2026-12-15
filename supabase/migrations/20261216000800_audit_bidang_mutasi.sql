-- Rilis 1 (lanjutan, 16 Des 2026):
--  1. Audit per bidang: admin melihat semua; peran lain hanya catatan bidangnya (keputusan pengguna 16 Des 2026).
--  2. Foto bukti koreksi: base64 tanpa baris baru (encode() PostgreSQL memotong tiap 76 karakter).
--  3. Riwayat mutasi stok (F3 "stok = saldo awal + mutasi"): ke HP gudang (tarik_data) dan web (daftar_mutasi).

-- 1. Audit per bidang ----------------------------------------------------------
create function inti.audit_terlihat(p_pengguna uuid, p_objek text, p_aksi text) returns boolean
language sql stable set search_path = '' as $$
  select exists (
    select 1 from inti.peran_pengguna pp
     where pp.pengguna_id = p_pengguna
       and case pp.peran
             when 'admin' then true
             when 'keuangan' then p_objek in ('transaksi', 'koreksi', 'penerimaan', 'opname', 'mutasi_stok', 'harga_acuan')
                                  or (p_objek = 'petani' and p_aksi in ('baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'))
             when 'pengurus' then p_objek in ('pengguna', 'perangkat', 'parameter', 'harga_acuan', 'opname')
             when 'pendamping' then p_objek = 'petani' and p_aksi <> 'baca_rekening'
             else false
           end)
$$;

create or replace function api_v1.baca_audit(p_batas int default 50, p_sebelum_id bigint default null)
returns table (id bigint, waktu timestamptz, pelaku uuid, nama_pelaku text, peran inti.peran, izin text, aksi text,
               objek text, objek_id text, sebelum jsonb, sesudah jsonb, alasan text, hash text)
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.wajib_izin('audit.baca');
begin
  return query
    select a.id, a.waktu, a.pelaku, g.nama, a.peran, a.izin, a.aksi, a.objek, a.objek_id, a.sebelum, a.sesudah,
           a.alasan, encode(a.hash, 'hex')
      from inti.audit a left join inti.pengguna g on g.id = a.pelaku
     where (p_sebelum_id is null or a.id < p_sebelum_id)
       and inti.audit_terlihat(u.id, a.objek, a.aksi)
     order by a.id desc
     limit least(greatest(coalesce(p_batas, 50), 1), 500);
end
$$;

-- 2. Foto bukti ------------------------------------------------------------------
create or replace function api_v1.foto_bukti_koreksi(p_id uuid) returns text
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('koreksi.setujui');
  return (select translate(encode(foto_bukti, 'base64'), E'\n\r', '') from inti.koreksi where id = p_id);
end
$$;

-- 3. Riwayat mutasi stok ------------------------------------------------------------
create function inti.riwayat_mutasi(p_wilayah smallint, p_batas int)
returns table (id uuid, wilayah_id smallint, gudang text, jenis text, komoditas text, kelas text, berat_gram bigint,
               keterangan text, dicatat_oleh text, waktu timestamptz)
language sql stable set search_path = '' as $$
  select m.id, m.wilayah_id, w.gudang, m.jenis, m.komoditas, m.kelas, m.berat_gram,
         case m.jenis
           when 'keluar' then 'Ke ' || coalesce(m.rujukan, '-') || coalesce(' · ' || nullif(m.alasan, ''), '')
           when 'masuk' then 'Dari ' || coalesce((select g.nama from inti.penerimaan r join inti.pengguna g on g.id = r.pengumpul_id
                                                   where 'penerimaan:' || r.id = m.rujukan), 'pengumpul')
           else coalesce(m.alasan, m.jenis)
         end,
         d.nama, coalesce(m.waktu_perangkat, m.waktu_server)
    from inti.mutasi_stok m
    join inti.wilayah w on w.id = m.wilayah_id
    left join inti.pengguna d on d.id = m.dicatat_oleh
   where p_wilayah is null or m.wilayah_id = p_wilayah
   order by coalesce(m.waktu_perangkat, m.waktu_server) desc, m.waktu_server desc
   limit least(greatest(coalesce(p_batas, 200), 1), 2000)
$$;

create function api_v1.daftar_mutasi(p_wilayah smallint default null, p_batas int default 500)
returns table (id uuid, wilayah_id smallint, gudang text, jenis text, komoditas text, kelas text, berat_gram bigint,
               keterangan text, dicatat_oleh text, waktu timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  perform inti.wajib_izin('stok.baca');
  return query select * from inti.riwayat_mutasi(p_wilayah, p_batas);
end
$$;

create or replace function api_v1.tarik_data() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare
  u inti.pengguna := inti.pengirim_antrean();
  v_pengumpul boolean := inti.punya_izin(u.id, 'transaksi.catat');
  v_gudang boolean := inti.punya_izin(u.id, 'stok.kelola');
  v_hari_ini date := inti.tanggal_lokal(now(), u.wilayah_id);
begin
  return jsonb_build_object(
    'waktu_server', now(),
    'harga', (select coalesce(jsonb_agg(to_jsonb(h) order by h.komoditas, h.berlaku_dari desc), '[]'::jsonb)
                from inti.harga_acuan h
               where (h.wilayah_id is null or h.wilayah_id = u.wilayah_id) and h.berlaku_sampai >= v_hari_ini - 30),
    'petani', case when v_pengumpul then
        (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kode', p.kode, 'nama', p.nama, 'desa', p.desa,
                  'no_hp', p.no_hp, 'status', p.status, 'digabung_ke', p.digabung_ke,
                  'lahan', (select coalesce(jsonb_agg(jsonb_build_object('id', l.id, 'komoditas', l.komoditas,
                                                                         'luas_ha', l.luas_ha)), '[]'::jsonb)
                              from inti.lahan l where l.petani_id = p.id))), '[]'::jsonb)
           from inti.petani p where p.pengumpul_pj = u.id)
      when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'kode', p.kode, 'nama', p.nama, 'desa', p.desa,
                                                      'status', p.status)), '[]'::jsonb)
           from inti.petani p where p.wilayah_id = u.wilayah_id)
      else '[]'::jsonb end,
    'transaksi', case when v_pengumpul then
        (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk, 'petani_id', tb.petani_id,
                  'petani', (select nama from inti.petani where id = tb.petani_id),
                  'komoditas', tb.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                  'harga_per_kg', (select inti.harga_kelas(h, tb.kelas) from inti.harga_acuan h where h.id = tb.harga_id),
                  'harga_versi', (select h.versi from inti.harga_acuan h where h.id = tb.harga_id),
                  'alasan_mutu', (select t.alasan_mutu from inti.transaksi t where t.id = tb.id),
                  'total', inti.total_berlaku(tb.berat_gram, tb.harga_id, tb.kelas), 'dikoreksi', tb.dikoreksi,
                  'diterima_gudang', exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id),
                  'waktu_perangkat', tb.waktu_perangkat) order by tb.waktu_perangkat desc), '[]'::jsonb)
           from inti.transaksi_berlaku tb
          where tb.pengumpul_id = u.id and tb.waktu_perangkat > now() - interval '90 days')
      when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', tb.id, 'kode_struk', tb.kode_struk,
                  'pengumpul_id', tb.pengumpul_id, 'pengumpul', (select nama from inti.pengguna where id = tb.pengumpul_id),
                  'petani', (select nama from inti.petani where id = tb.petani_id),
                  'komoditas', tb.komoditas, 'kelas', tb.kelas, 'berat_gram', tb.berat_gram,
                  'waktu_perangkat', tb.waktu_perangkat) order by tb.waktu_perangkat), '[]'::jsonb)
           from inti.transaksi_berlaku tb
          where tb.wilayah_id = u.wilayah_id
            and not exists (select 1 from inti.penerimaan_transaksi pt where pt.transaksi_id = tb.id))
      else '[]'::jsonb end,
    'koreksi', (select coalesce(jsonb_agg(jsonb_build_object('id', k.id, 'transaksi_id', k.transaksi_id, 'jenis', k.jenis,
                  'nilai_baru', k.nilai_baru, 'status', k.status, 'alasan_keputusan', k.alasan_keputusan,
                  'diajukan_pada', k.diajukan_pada)), '[]'::jsonb)
                  from inti.koreksi k where k.pengaju = u.id and k.diajukan_pada > now() - interval '90 days'),
    'pengajuan_petani', (select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'petani_id', a.petani_id,
                  'jenis', a.jenis, 'status', a.status, 'alasan_keputusan', a.alasan_keputusan)), '[]'::jsonb)
                  from inti.pengajuan_petani a where a.pengaju = u.id and a.diajukan_pada > now() - interval '90 days'),
    'stok', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('komoditas', s.komoditas, 'kelas', s.kelas, 'berat_gram', s.g)), '[]'::jsonb)
           from (select komoditas, kelas, sum(berat_gram) g from inti.mutasi_stok
                  where wilayah_id = u.wilayah_id group by 1, 2) s)
      else '[]'::jsonb end,
    'penerimaan', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', r.id, 'pengumpul', (select nama from inti.pengguna where id = r.pengumpul_id),
                  'komoditas', r.komoditas, 'kelas', r.kelas, 'berat_tercatat_gram', r.berat_tercatat_gram,
                  'berat_timbang_gram', r.berat_timbang_gram, 'selisih_persen', r.selisih_persen,
                  'perlu_periksa', r.perlu_periksa, 'waktu', r.waktu_perangkat) order by r.waktu_perangkat desc), '[]'::jsonb)
           from (select * from inti.penerimaan where wilayah_id = u.wilayah_id order by waktu_perangkat desc limit 100) r)
      else '[]'::jsonb end,
    'opname', case when v_gudang then
        (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'periode', o.periode, 'mode', o.mode, 'status', o.status,
                  'baris', o.baris) order by o.periode desc), '[]'::jsonb)
           from inti.opname o where o.wilayah_id = u.wilayah_id)
      else '[]'::jsonb end,
    'mutasi', case when v_gudang then
        (select coalesce(jsonb_agg(to_jsonb(m) order by m.waktu desc), '[]'::jsonb)
           from (select * from inti.riwayat_mutasi(u.wilayah_id, 100)) m)
      else '[]'::jsonb end,
    'saldo_awal_ada', exists (select 1 from inti.opname o where o.wilayah_id = u.wilayah_id and o.mode = 'saldo_awal')
                      or exists (select 1 from inti.mutasi_stok m where m.wilayah_id = u.wilayah_id));
end
$$;

revoke execute on function inti.audit_terlihat(uuid, text, text), inti.riwayat_mutasi(smallint, int) from public;
revoke execute on function api_v1.daftar_mutasi(smallint, int) from public, anon, authenticated, service_role;
grant execute on function api_v1.daftar_mutasi(smallint, int) to authenticated;
