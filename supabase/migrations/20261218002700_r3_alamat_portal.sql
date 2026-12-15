-- Rilis 3, tambahan: alamat portal eksportir di label QR batch (P6).
--  * QR label tetap "NRB1:KODE" (dibaca aplikasi). Pemindai kamera biasa hanya menampilkan teks itu, jadi label
--    juga menampilkan alamat portal "ALAMAT/?batch=KODE" untuk pembeli/eksportir.
--  * Alamat disimpan di parameter alamat_portal (tipe 'alamat'), diisi admin setelah web dipasang. Kosong = baris
--    alamat tidak tampil di label HP. Web koperasi memakai alamatnya sendiri.

alter table inti.parameter drop constraint parameter_tipe_check;
alter table inti.parameter add constraint parameter_tipe_check check (tipe in ('bulat', 'versi', 'tanggal', 'alamat'));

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
  elsif p.tipe = 'alamat' then
    -- Kosong (belum ada) atau https://host[:port][/jalur]; tanpa kueri/fragmen; garis miring akhir dibuang.
    v_nilai := rtrim(v_nilai, '/');
    if v_nilai <> '' and (length(v_nilai) > 100
       or v_nilai !~ '^https?://[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]*[A-Za-z0-9])?)*(:[0-9]{1,5})?(/[A-Za-z0-9._~-]+)*$') then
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
