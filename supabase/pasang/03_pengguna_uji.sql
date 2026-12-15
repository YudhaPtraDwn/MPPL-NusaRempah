-- Membuat satu akun PENGUMPUL untuk uji (wilayah 1 = Maluku · Leihitu Barat)
-- dan menerbitkan kode aktivasi HP jarak jauh. Ganti nama/no HP bila perlu. Jalankan di SQL Editor.
-- Cara normal (Rilis 1): admin membuat pengguna & kode di web koperasi (menu Pengguna).
with baru as (
  insert into inti.pengguna (nama, no_hp, wilayah_id)
  values ('Pengumpul Uji', inti.normalisasi_hp('081200000001'), 1) returning id
)
insert into inti.peran_pengguna (pengguna_id, peran) select id, 'pengumpul' from baru;

select inti.terbitkan_kode(id, null, 'aplikasi', 'jarak_jauh') as hasil
from inti.pengguna where no_hp = inti.normalisasi_hp('081200000001');
-- Hasil: {"kode_aktivasi": "XXXX-XXXX", ...} sekali pakai. Saat aktivasi, pengguna juga
-- mengetik no HP terdaftarnya. Kode kedaluwarsa? Jalankan lagi perintah "select" di atas,
-- atau terbitkan dari web (menu Pengguna).
