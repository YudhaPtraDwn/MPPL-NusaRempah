// Uji otomatis migrasi Supabase di PGlite (PostgreSQL WASM, tanpa Docker).
//   cd tools/dbtest && npm install && npm test
import { PGlite } from '@electric-sql/pglite';
import { readFileSync, readdirSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { randomUUID } from 'node:crypto';

const here = dirname(fileURLToPath(import.meta.url));
const migrasiDir = join(here, '..', '..', 'supabase', 'migrations');

const db = new PGlite();

await db.exec(readFileSync(join(here, 'stub_supabase.sql'), 'utf8'));
for (const f of readdirSync(migrasiDir).filter((f) => f.endsWith('.sql')).sort()) {
  try {
    await db.exec(readFileSync(join(migrasiDir, f), 'utf8'));
  } catch (e) {
    console.error(`MIGRASI GAGAL ${f}: ${e.message}`);
    process.exit(1);
  }
}

// ---------------------------------------------------------------------------
// Kerangka uji kecil
// ---------------------------------------------------------------------------
let lulus = 0;
const gagal = [];
async function uji(nama, fn) {
  try {
    await fn();
    lulus++;
  } catch (e) {
    gagal.push(`${nama}\n    ${e.message}`);
  }
}
function harus(kondisi, pesan) {
  if (!kondisi) throw new Error(pesan);
}
function sama(a, b, pesan = '') {
  const sa = JSON.stringify(a), sb = JSON.stringify(b);
  if (sa !== sb) throw new Error(`${pesan} diharapkan ${sb}, didapat ${sa}`);
}

// Konteks pemanggil: siapa (role + JWT sub) dan header perangkat.
// Setiap panggilan dalam transaksi tersendiri; `simpan=false` me-rollback.
async function sebagai(ktx, sql, params = [], { simpan = true } = {}) {
  await db.exec('begin');
  try {
    await db.query(`select set_config('request.jwt.claims', $1, true), set_config('request.headers', $2, true)`, [
      ktx.uid ? JSON.stringify({ sub: ktx.uid, role: ktx.role }) : '',
      JSON.stringify({ ...(ktx.perangkat ? { 'x-nr-perangkat': ktx.perangkat } : {}), ...(ktx.ip ? { 'x-forwarded-for': `${ktx.ip}, 10.9.9.9` } : {}) }),
    ]);
    await db.exec(`set local role ${ktx.role}`);
    const r = await db.query(sql, params);
    await db.exec(simpan ? 'commit' : 'rollback');
    return r.rows;
  } catch (e) {
    await db.exec('rollback');
    throw e;
  }
}
async function galat(promise) {
  try {
    await promise;
  } catch (e) {
    return e.message;
  }
  return null;
}
const SERVICE = { role: 'service_role' };
const ANON = { role: 'anon' };
const su = async (sql, params = []) => (await db.query(sql, params)).rows;

// Aktivasi meniru Edge Function: tukar kode -> buat akun auth -> tautkan.
const kodeTerbit = [];
// `hp` undefined = pakai nomor terdaftar pemilik kode (meniru pengguna yang jujur).
async function aktivasi(kode, idPerangkat = null, kanal = idPerangkat ? 'aplikasi' : 'web', hp = undefined) {
  if (/^[A-Z2-9]{4}-[A-Z2-9]{4}$/.test(kode)) kodeTerbit.push(kode);
  if (hp === undefined) {
    hp = (await su(`select u.no_hp from inti.kode_aktivasi k join inti.pengguna u on u.id = k.pengguna_id
                     where k.kode_hash = inti.hash_kode(regexp_replace($1, '^NR1:', '')) limit 1`, [kode]))[0]?.no_hp ?? null;
  }
  const [{ r }] = await sebagai(SERVICE, `select api_v1.tukar_kode_aktivasi($1, $2, $3, $4, 'Uji', '0.1.0') r`,
                                [kode, kanal, hp, idPerangkat]);
  if (r.galat) return r;
  let uid = r.auth_uid;
  if (!uid) {
    uid = r.auth_id_baru;
    await sebagai(SERVICE, `select api_v1.tautkan_auth($1, $2, $3)`, [r.pengguna_id, uid, r.kanal]);
  }
  return { ...r, uid };
}
function ktxDari(a) {
  return { role: 'authenticated', uid: a.uid, perangkat: a.perangkat_id ?? undefined };
}

// ---------------------------------------------------------------------------
// Data uji: admin pertama + satu pengguna per peran
// ---------------------------------------------------------------------------
const boot = (await su(`select inti.bootstrap_admin('Admin Uji', '081200000001') r`))[0].r;
const admin = ktxDari(await aktivasi(boot.kode_aktivasi));

const PERAN = ['pengumpul', 'gudang', 'mutu', 'keuangan', 'admin', 'pendamping', 'pengurus'];
const APLIKASI = new Set(['pengumpul', 'gudang', 'mutu']);
const pengguna = {};
let nomor = 100;
// Menerbitkan kode seperti admin: HP lewat QR tatap muka, web lewat kode jarak jauh.
async function terbitkan(id, kanal, metode = kanal === 'aplikasi' ? 'qr' : 'jarak_jauh', ktx = admin) {
  const [{ r }] = await sebagai(ktx, `select api_v1.terbitkan_kode_aktivasi($1, $2, $3, 'aktivasi awal') r`, [id, kanal, metode]);
  return r;
}
async function buatPengguna(peran, aktifkan = true) {
  nomor++;
  const daftar = Array.isArray(peran) ? peran : [peran];
  const [{ r }] = await sebagai(admin, `select api_v1.buat_pengguna($1, $2, $3, $4) r`, [
    `Uji ${daftar.join('+')} ${nomor}`, `0812000${String(nomor).padStart(5, '0')}`, daftar,
    daftar.every((p) => ['admin', 'keuangan', 'pengurus'].includes(p)) ? null : 1,
  ]);
  const kanal = daftar.some((p) => APLIKASI.has(p)) ? 'aplikasi' : 'web';
  const k = await terbitkan(r.pengguna_id, kanal);
  if (!aktifkan) return { ...r, ...k };
  const a = await aktivasi(k.kode_aktivasi, kanal === 'aplikasi' ? `hp-${randomUUID()}` : null);
  return { ...a, ktx: ktxDari(a) };
}
for (const p of PERAN) pengguna[p] = await buatPengguna(p);
// Pengguna lapangan di wilayah lain (untuk uji batas wilayah).
async function buatPenggunaWilayah(peran, wilayah) {
  nomor++;
  const [{ r }] = await sebagai(admin, `select api_v1.buat_pengguna($1, $2, $3, $4) r`,
                                [`Uji ${peran} w${wilayah} ${nomor}`, `0812000${String(nomor).padStart(5, '0')}`, [peran], wilayah]);
  const k = await terbitkan(r.pengguna_id, 'aplikasi');
  const a = await aktivasi(k.kode_aktivasi, `hp-${randomUUID()}`);
  return { ...a, ktx: ktxDari(a) };
}

// ---------------------------------------------------------------------------
// 1. Matriks otorisasi: setiap endpoint x setiap peran (+ anon)
// ---------------------------------------------------------------------------
// Setiap endpoint yang boleh dipanggil `authenticated` WAJIB tercantum di sini;
// uji 1b memastikan tidak ada yang terlewat.
const ENDPOINT = {
  'saya()': { izin: null, sql: `select api_v1.saya()` },
  'daftar_parameter()': { izin: 'parameter.baca', sql: `select * from api_v1.daftar_parameter()` },
  'ubah_parameter(text,text,text,text)': {
    izin: 'parameter.ubah',
    sql: `select api_v1.ubah_parameter('pin_maks_gagal', '5', 'uji otorisasi', null)`,
  },
  'daftar_pengguna()': { izin: 'pengguna.kelola', sql: `select * from api_v1.daftar_pengguna()` },
  'buat_pengguna(text,text,text[],smallint)': {
    izin: 'pengguna.kelola',
    sql: `select api_v1.buat_pengguna('Calon Uji', '081299999999', array['pengumpul'], 1::smallint)`,
  },
  'ubah_peran_pengguna(uuid,text[],smallint,text)': {
    izin: 'pengguna.kelola',
    sql: () => [`select api_v1.ubah_peran_pengguna($1, array['pendamping','admin'], 1::smallint, 'uji otorisasi')`,
                [pengguna.pendamping.pengguna_id]],
  },
  'terbitkan_kode_aktivasi(uuid,text,text,text)': {
    izin: 'pengguna.kelola',
    sql: () => [`select api_v1.terbitkan_kode_aktivasi($1, 'web', 'jarak_jauh', 'uji otorisasi')`, [pengguna.pengurus.pengguna_id]],
  },
  'keluar_perangkat(integer)': { izin: 'perangkat.aktivasi_sendiri', sql: `select api_v1.keluar_perangkat(0)` },
  'ubah_status_pengguna(uuid,boolean,text)': {
    izin: 'pengguna.kelola',
    sql: () => [`select api_v1.ubah_status_pengguna($1, false, 'uji otorisasi')`, [pengguna.pendamping.pengguna_id]],
  },
  'cabut_perangkat(uuid,text)': {
    izin: 'perangkat.kelola',
    sql: () => [`select api_v1.cabut_perangkat($1, 'uji otorisasi')`, [pengguna.mutu.perangkat_id]],
  },
  'lapor_sinkron(text,timestamp with time zone,integer)': {
    izin: 'perangkat.aktivasi_sendiri',
    sql: `select api_v1.lapor_sinkron('0.1.0', now(), 0)`,
  },
  // Rilis 1 — sinkron data lapangan (izin per item diperiksa di dalam; lihat uji 9).
  'kirim_antrean(jsonb)': { izin: 'perangkat.aktivasi_sendiri', sql: `select api_v1.kirim_antrean('[]'::jsonb)` },
  'tarik_data()': { izin: 'perangkat.aktivasi_sendiri', sql: `select api_v1.tarik_data()` },
  // Rilis 1 — web. `galatBoleh`: galat bisnis yang wajar bagi peran yang berizin (data uji acak).
  'daftar_petani(text,boolean)': { izin: 'petani.baca_semua', sql: `select * from api_v1.daftar_petani(null, false)` },
  'impor_petani(jsonb,smallint,uuid,text)': {
    izin: 'petani.kelola', sql: `select api_v1.impor_petani('[]'::jsonb, 1::smallint, null, 'uji otorisasi')`,
  },
  'gabung_petani(uuid,uuid,text)': {
    izin: 'petani.kelola', galatBoleh: 'input_tidak_valid:petani',
    sql: `select api_v1.gabung_petani(gen_random_uuid(), gen_random_uuid(), 'uji otorisasi')`,
  },
  'tandai_bukan_ganda(uuid,text)': { izin: 'petani.kelola', sql: `select api_v1.tandai_bukan_ganda(gen_random_uuid(), 'uji otorisasi')` },
  'daftar_pengajuan_petani(text)': { izin: 'petani.setujui_ubah_sensitif', sql: `select * from api_v1.daftar_pengajuan_petani('menunggu')` },
  'putuskan_pengajuan_petani(uuid,boolean,text)': {
    izin: 'petani.setujui_ubah_sensitif', galatBoleh: 'input_tidak_valid:pengajuan',
    sql: `select api_v1.putuskan_pengajuan_petani(gen_random_uuid(), true, 'uji otorisasi')`,
  },
  'baca_rekening_petani(uuid)': { izin: 'petani.baca_rekening', sql: `select * from api_v1.baca_rekening_petani(gen_random_uuid())` },
  'daftar_harga()': { izin: 'harga.baca', sql: `select * from api_v1.daftar_harga()` },
  'terbitkan_harga(text,bigint,bigint,bigint,date,date,text,boolean)': {
    izin: 'harga.kelola',
    sql: `select api_v1.terbitkan_harga('pala', 90000, 80000, 70000, '2020-01-01', '2020-01-31', 'uji otorisasi', false)`,
  },
  'simpan_harga(text,smallint,bigint,bigint,bigint,date,date,text,boolean,boolean)': {
    izin: 'harga.kelola',
    sql: `select api_v1.simpan_harga('pala', 3::smallint, 90000, 80000, 70000, '2020-01-01', '2020-01-31', 'uji otorisasi', true, false)`,
  },
  'daftar_draf_harga()': { izin: 'harga.kelola', sql: `select * from api_v1.daftar_draf_harga()` },
  'terbitkan_draf_harga(bigint,text,boolean)': {
    izin: 'harga.kelola', galatBoleh: 'input_tidak_valid:draf', sql: `select api_v1.terbitkan_draf_harga(-1, 'uji otorisasi', false)`,
  },
  'batalkan_draf_harga(bigint,text)': {
    izin: 'harga.kelola', galatBoleh: 'input_tidak_valid:draf', sql: `select api_v1.batalkan_draf_harga(-1, 'uji otorisasi')`,
  },
  'papan_harga(smallint)': { izin: 'harga.baca', sql: `select * from api_v1.papan_harga(1::smallint)` },
  'simpan_panduan_mutu(text,text,text,text,text)': {
    izin: 'harga.kelola',
    sql: `select api_v1.simpan_panduan_mutu('pala', 'C', 'Biji kecil, retak', null, 'uji otorisasi')`,
  },
  'panduan_mutu(timestamp with time zone)': { izin: 'harga.baca', sql: `select * from api_v1.panduan_mutu(null)` },
  'daftar_tagihan(smallint)': { izin: 'bayar.kelola', sql: `select * from api_v1.daftar_tagihan(null)` },
  'jadwalkan_bayar(uuid[],text,date,text)': {
    izin: 'bayar.kelola', galatBoleh: 'input_tidak_valid:tagihan', sql: `select api_v1.jadwalkan_bayar(array[gen_random_uuid()], 'transfer', null, null)`,
  },
  'daftar_bayar(text,integer)': { izin: 'bayar.kelola', sql: `select * from api_v1.daftar_bayar(null, 10)` },
  'ekspor_daftar_bayar()': { izin: 'bayar.kelola', sql: `select * from api_v1.ekspor_daftar_bayar()` },
  'tandai_dibayar(uuid,text,text)': {
    izin: 'bayar.kelola', galatBoleh: 'input_tidak_valid:bayar', sql: `select api_v1.tandai_dibayar(gen_random_uuid(), 'REF123', 'uji otorisasi')`,
  },
  'batalkan_bayar(uuid,text)': {
    izin: 'bayar.kelola', galatBoleh: 'input_tidak_valid:bayar', sql: `select api_v1.batalkan_bayar(gen_random_uuid(), 'uji otorisasi')`,
  },
  'impor_mutasi_bank(jsonb)': { izin: 'bayar.kelola', sql: `select api_v1.impor_mutasi_bank('[]'::jsonb)` },
  'ringkasan_bayar(integer)': { izin: 'bayar.kelola', sql: `select api_v1.ringkasan_bayar(30)` },
  'ringkasan_slip(integer)': { izin: 'dasbor.baca', sql: `select api_v1.ringkasan_slip(30)` },
  'daftar_koreksi_dibayar()': { izin: 'koreksi.setujui_dibayar', sql: `select * from api_v1.daftar_koreksi_dibayar()` },
  'foto_bukti_koreksi_dibayar(uuid)': { izin: 'koreksi.setujui_dibayar', sql: `select api_v1.foto_bukti_koreksi_dibayar(gen_random_uuid())` },
  'putuskan_koreksi_dibayar(uuid,boolean,text)': {
    izin: 'koreksi.setujui_dibayar', galatBoleh: 'input_tidak_valid:koreksi',
    sql: `select api_v1.putuskan_koreksi_dibayar(gen_random_uuid(), true, 'uji otorisasi')`,
  },
  'daftar_fee()': { izin: 'fee.kelola', sql: `select * from api_v1.daftar_fee()` },
  'rinci_fee(uuid)': { izin: 'fee.kelola', sql: `select * from api_v1.rinci_fee(gen_random_uuid())` },
  'bayar_fee(uuid,text,text)': {
    izin: 'fee.kelola', galatBoleh: 'input_tidak_valid:fee_kosong', sql: `select api_v1.bayar_fee(gen_random_uuid(), 'REF', 'uji otorisasi')`,
  },
  'lepas_tahan_fee(uuid,text)': {
    izin: 'fee.kelola', galatBoleh: 'input_tidak_valid:penerimaan', sql: `select api_v1.lepas_tahan_fee(gen_random_uuid(), 'uji otorisasi')`,
  },
  'daftar_transaksi(date,date,smallint)': { izin: 'transaksi.baca_semua', sql: `select * from api_v1.daftar_transaksi(null, null, null)` },
  'daftar_koreksi(text)': { izin: 'koreksi.setujui', sql: `select * from api_v1.daftar_koreksi('menunggu')` },
  'foto_bukti_koreksi(uuid)': { izin: 'koreksi.setujui', sql: `select api_v1.foto_bukti_koreksi(gen_random_uuid())` },
  'putuskan_koreksi(uuid,boolean,text)': {
    izin: 'koreksi.setujui', galatBoleh: 'input_tidak_valid:koreksi',
    sql: `select api_v1.putuskan_koreksi(gen_random_uuid(), true, 'uji otorisasi')`,
  },
  'daftar_mutasi(smallint,integer)': { izin: 'stok.baca', sql: `select * from api_v1.daftar_mutasi(null, 10)` },
  'lihat_stok(smallint)': { izin: 'stok.baca', sql: `select * from api_v1.lihat_stok(null)` },
  'daftar_opname(text)': { izin: 'stok.baca', sql: `select * from api_v1.daftar_opname(null)` },
  'ttd_opname(uuid)': {
    izin: 'opname.ttd_keuangan', galatBoleh: 'input_tidak_valid:opname', sql: `select api_v1.ttd_opname(gen_random_uuid())`,
  },
  'monitor_sinkron()': { izin: 'perangkat.kelola', sql: `select * from api_v1.monitor_sinkron()` },
  'kiriman_ditolak(uuid)': { izin: 'perangkat.kelola', sql: `select * from api_v1.kiriman_ditolak(gen_random_uuid())` },
  'daftar_wilayah()': { izin: null, sql: `select * from api_v1.daftar_wilayah()` },
  'baca_audit(integer,bigint)': { izin: 'audit.baca', sql: `select * from api_v1.baca_audit(10, null)` },
  // Rilis 3 — celah R1–2
  'status_petani(uuid)': { izin: 'petani.baca_semua', galatBoleh: 'input_tidak_valid:petani', sql: `select api_v1.status_petani(gen_random_uuid())` },
  'cari_petani_persetujuan(text)': { izin: 'petani.tarik_persetujuan', sql: `select * from api_v1.cari_petani_persetujuan('X')` },
  'tarik_persetujuan_petani(uuid,text)': {
    izin: 'petani.tarik_persetujuan', galatBoleh: 'input_tidak_valid:petani',
    sql: `select api_v1.tarik_persetujuan_petani(gen_random_uuid(), 'uji otorisasi')`,
  },
  'arsipkan_petani(uuid,text)': { izin: 'petani.kelola', galatBoleh: 'input_tidak_valid:petani', sql: `select api_v1.arsipkan_petani(gen_random_uuid(), 'uji otorisasi')` },
  'buka_arsip_petani(uuid,text)': { izin: 'petani.kelola', galatBoleh: 'input_tidak_valid:petani', sql: `select api_v1.buka_arsip_petani(gen_random_uuid(), 'uji otorisasi')` },
  'pulihkan_gabung_petani(uuid,text)': {
    izin: 'petani.kelola', galatBoleh: 'input_tidak_valid:petani',
    sql: `select api_v1.pulihkan_gabung_petani(gen_random_uuid(), 'uji otorisasi')`,
  },
  'pratinjau_retensi()': { izin: 'petani.kelola', sql: `select api_v1.pratinjau_retensi()` },
  'jalankan_retensi(text)': { izin: 'petani.kelola', sql: `select api_v1.jalankan_retensi('uji otorisasi')` },
  'daftar_perangkat_cadangan()': { izin: 'perangkat.kelola', sql: `select api_v1.daftar_perangkat_cadangan()` },
  'simpan_perangkat_cadangan(uuid,text,text,smallint,text,text,text)': {
    izin: 'perangkat.kelola', galatBoleh: 'input_tidak_valid:label',
    sql: `select api_v1.simpan_perangkat_cadangan(null, '!', null, null, 'siap', null, 'uji otorisasi')`,
  },
  'ringkasan_grading(integer)': { izin: 'dasbor.baca', sql: `select api_v1.ringkasan_grading(30)` },
  // Rilis 3 — batch & pengiriman
  'daftar_batch(text)': { izin: 'batch.baca', sql: `select * from api_v1.daftar_batch(null)` },
  'rinci_batch(uuid)': { izin: 'batch.baca', galatBoleh: 'input_tidak_valid:batch', sql: `select api_v1.rinci_batch(gen_random_uuid())` },
  'ringkasan_penolakan(integer)': { izin: 'batch.baca', sql: `select api_v1.ringkasan_penolakan(90)` },
  'data_bulanan(date)': { izin: 'data_bulanan.baca', izinAtau: ['data_bulanan.isi', 'survei.isi'], sql: `select api_v1.data_bulanan((date_trunc('month', now() at time zone 'Asia/Jakarta'))::date)` },
  'daftar_data_bulanan()': { izin: 'data_bulanan.baca', izinAtau: ['data_bulanan.isi', 'survei.isi'], sql: `select api_v1.daftar_data_bulanan()` },
  'simpan_data_bulanan(date,jsonb,integer,text)': {
    izin: 'data_bulanan.isi', sql: `select api_v1.simpan_data_bulanan((date_trunc('month', now() at time zone 'Asia/Jakarta'))::date, '{"cloud": 4000000}'::jsonb, 10, null)`,
  },
  'simpan_survei(date,smallint,integer,integer,text)': {
    izin: 'survei.isi', sql: `select api_v1.simpan_survei((date_trunc('month', now() at time zone 'Asia/Jakarta'))::date, 1::smallint, 40, 30, 'Pendamping Pemda')`,
  },
  'ambil_sampel_telusur(date)': { izin: 'data_bulanan.isi', galatBoleh: 'tidak_ada_batch', sql: `select api_v1.ambil_sampel_telusur((date_trunc('month', now() at time zone 'Asia/Jakarta'))::date)` },
  'kunci_data_bulanan(date,text)': { izin: 'data_bulanan.kunci', sql: `select api_v1.kunci_data_bulanan(((date_trunc('month', now() at time zone 'Asia/Jakarta'))::date - interval '1 month')::date, 'uji otorisasi')` },
  'koreksi_data_bulanan(date,jsonb,integer,text)': {
    izin: 'data_bulanan.kunci', galatBoleh: 'periode_belum_terkunci',
    sql: `select api_v1.koreksi_data_bulanan(((date_trunc('month', now() at time zone 'Asia/Jakarta'))::date - interval '1 month')::date, '{}'::jsonb, null, 'uji otorisasi')`,
  },
  'status_cadangan()': { izin: 'cadangan.baca', izinAtau: ['cadangan.kelola'], sql: `select api_v1.status_cadangan()` },
  'catat_uji_pulih(timestamp with time zone,date,text,numeric,text,integer,integer,bigint,boolean,boolean,text)': {
    izin: 'cadangan.kelola',
    sql: `select api_v1.catat_uji_pulih(now() - interval '1 day', current_date, 'nr-uji.dump', 12.5, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 25, 60, 1000, true, true, null)`,
  },
  'dasbor_mov(date)': { izin: 'dasbor.baca', sql: `select api_v1.dasbor_mov(null)` },
  'simpan_mov_dasar(text,numeric,text,text)': {
    izin: 'data_bulanan.kunci', sql: `select api_v1.simpan_mov_dasar('hari_bayar', 14, 'Data kasus', 'uji otorisasi')`,
  },
  'catat_ekspor(text,integer)': { izin: 'transaksi.baca_semua', sql: `select api_v1.catat_ekspor('transaksi', 0)` },
  'verifikasi_audit()': { izin: 'audit.baca', sql: `select api_v1.verifikasi_audit()` },
  'catat_aduan(text,text,text,text,uuid,text)': {
    izin: 'aduan.catat', sql: `select api_v1.catat_aduan('lisan', 'lainnya', 'uji otorisasi pengaduan lisan')`,
  },
  'daftar_aduan(text)': { izin: 'aduan.kelola', izinAtau: ['aduan.baca_bayar'], sql: `select * from api_v1.daftar_aduan(null)` },
  'tindak_aduan(uuid,text,text,uuid)': {
    izin: 'aduan.kelola', galatBoleh: 'input_tidak_valid:aduan',
    sql: `select api_v1.tindak_aduan(gen_random_uuid(), 'selesai', 'uji otorisasi')`,
  },
  'tandai_aduan_berulang(uuid,boolean)': {
    izin: 'aduan.kelola', galatBoleh: 'input_tidak_valid:aduan', sql: `select api_v1.tandai_aduan_berulang(gen_random_uuid(), true)`,
  },
  'daftar_penanggung_jawab_aduan()': { izin: 'aduan.kelola', sql: `select * from api_v1.daftar_penanggung_jawab_aduan()` },
  'ringkasan_nota(integer)': { izin: 'dasbor.baca', sql: `select api_v1.ringkasan_nota(30)` },
  'foto_nota(uuid)': { izin: 'transaksi.baca_semua', sql: `select api_v1.foto_nota(gen_random_uuid())` },
  // Nilai strategis S1–S3: tindak lanjut permintaan penawaran
  'daftar_permintaan(text)': { izin: 'pembeli.kelola', sql: `select api_v1.daftar_permintaan(null)` },
  'tindak_permintaan(uuid,text,bigint,date,text)': {
    izin: 'pembeli.kelola', galatBoleh: 'input_tidak_valid:permintaan', sql: `select api_v1.tindak_permintaan(gen_random_uuid(), 'dihubungi')`,
  },
};

// Fungsi publik (tanpa login) — sengaja sedikit dan hanya membaca.
const PUBLIK = {
  'status_perangkat(uuid)': true,
  // Portal petani (Rilis 2): dibatasi laju per IP, tanpa data pribadi kecuali untuk petani yang masuk.
  'verifikasi_struk(text)': true, 'telusur_batch(text)': true, 'masuk_petani(text,text)': true, 'riwayat_petani(text)': true, 'keluar_petani(text)': true,
  'kirim_aduan(text,text,text,text,text)': true, 'cek_aduan(text)': true,
  // Katalog pembeli: permintaan & bukti penawaran, bukti mutu bulan terkunci.
  'kirim_permintaan(text,text,text,text,text,integer,date,text)': true, 'cek_permintaan(text)': true, 'bukti_mutu()': true,
  'balas_penawaran(text,text,text,text,bigint)': true,
};

const izinPeran = {};
for (const { peran, izin } of await su(`select peran::text, izin from inti.izin_peran`)) {
  (izinPeran[peran] ??= new Set()).add(izin);
}

for (const [nama, ep] of Object.entries(ENDPOINT)) {
  const [sql, params] = typeof ep.sql === 'function' ? ep.sql() : [ep.sql, []];
  for (const peran of PERAN) {
    const boleh = ep.izin === null || [ep.izin, ...(ep.izinAtau ?? [])].some((i) => izinPeran[peran]?.has(i));
    await uji(`1a ${nama} oleh ${peran} -> ${boleh ? 'boleh' : 'ditolak'}`, async () => {
      const e = await galat(sebagai(pengguna[peran].ktx, sql, params, { simpan: false }));
      if (boleh) harus(e === null || e === ep.galatBoleh, `seharusnya boleh, galat: ${e}`);
      else harus(e?.startsWith('izin_ditolak:'), `seharusnya izin_ditolak, didapat: ${e}`);
    });
  }
  await uji(`1a ${nama} oleh anon -> ditolak`, async () => {
    const e = await galat(sebagai(ANON, sql, params, { simpan: false }));
    harus(e?.includes('permission denied'), `anon seharusnya tidak punya hak panggil, didapat: ${e}`);
  });
  await uji(`1a ${nama} tanpa JWT -> tidak_terautentikasi`, async () => {
    const e = await galat(sebagai({ role: 'authenticated' }, sql, params, { simpan: false }));
    harus(e === 'tidak_terautentikasi', `didapat: ${e}`);
  });
}

await uji('1b semua fungsi yang bisa dipanggil authenticated tercakup di matriks', async () => {
  const rows = await su(`
    select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'api_v1' and has_function_privilege('authenticated', p.oid, 'execute')`);
  const norm = (s) => s.replace(/\bp_\w+ /g, '').replace(/, /g, ',');
  const ada = rows.map((r) => norm(r.sig)).sort();
  sama(ada, [...Object.keys(ENDPOINT), ...Object.keys(PUBLIK)].sort(), 'endpoint authenticated:');
});
await uji('1c anon hanya bisa memanggil fungsi publik yang tercatat', async () => {
  const rows = await su(`select p.proname || '(' || pg_get_function_identity_arguments(p.oid) || ')' sig
      from pg_proc p join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'api_v1' and has_function_privilege('anon', p.oid, 'execute')`);
  sama(rows.map((r) => r.sig.replace(/\bp_\w+ /g, '').replace(/, /g, ',')).sort(), Object.keys(PUBLIK).sort());
});
await uji('1d fungsi aktivasi hanya untuk service_role', async () => {
  for (const f of ['tukar_kode_aktivasi(text,text,text,text,text,text)', 'tautkan_auth(uuid,uuid,text)']) {
    const [{ a, s }] = await su(`select has_function_privilege('authenticated', 'api_v1.${f}', 'execute') a,
                                        has_function_privilege('service_role', 'api_v1.${f}', 'execute') s`);
    harus(!a && s, f);
  }
});
await uji('1e tabel inti tidak bisa dibaca langsung oleh klien', async () => {
  for (const ktx of [ANON, admin]) {
    const e = await galat(sebagai(ktx, `select * from inti.pengguna`, [], { simpan: false }));
    harus(e?.includes('permission denied'), `didapat: ${e}`);
  }
});
await uji('1f pengecekan silang: hanya admin bisa kelola pengguna, hanya keuangan baca rekening', async () => {
  sama(PERAN.filter((p) => izinPeran[p]?.has('pengguna.kelola')), ['admin']);
  sama(PERAN.filter((p) => izinPeran[p]?.has('petani.baca_rekening')), ['keuangan']);
});

// ---------------------------------------------------------------------------
// 2. Perangkat: peran aplikasi wajib memakai perangkat aktif miliknya
// ---------------------------------------------------------------------------
await uji('2a pengumpul tanpa header perangkat ditolak', async () => {
  const { uid } = pengguna.pengumpul;
  const e = await galat(sebagai({ role: 'authenticated', uid }, `select api_v1.saya()`));
  sama(e, 'perangkat_tidak_aktif');
});
await uji('2b pengumpul memakai id perangkat milik orang lain ditolak', async () => {
  const e = await galat(sebagai({ ...pengguna.pengumpul.ktx, perangkat: pengguna.gudang.perangkat_id }, `select api_v1.saya()`));
  sama(e, 'perangkat_tidak_aktif');
});
await uji('2c peran web tidak butuh perangkat', async () => {
  const [{ saya }] = await sebagai(pengguna.keuangan.ktx, `select api_v1.saya() saya`);
  sama(saya.peran, ['keuangan']);
});
await uji('2d aktivasi ulang (ganti HP) mencabut perangkat lama', async () => {
  const p = await buatPengguna('pengumpul');
  const r = await terbitkan(p.pengguna_id, 'aplikasi');
  const baru = await aktivasi(r.kode_aktivasi, `hp-${randomUUID()}`);
  sama(baru.uid, p.uid, 'akun auth sama:');
  const eLama = await galat(sebagai(p.ktx, `select api_v1.saya()`));
  sama(eLama, 'perangkat_tidak_aktif', 'HP lama:');
  const [{ s }] = await sebagai(ktxDari(baru), `select api_v1.saya() s`);
  sama(s.id, p.pengguna_id);
  const [{ alasan }] = await su(`select alasan_cabut alasan from inti.perangkat where id = $1`, [p.perangkat_id]);
  sama(alasan, 'Diganti perangkat baru');
});
await uji('2e cabut perangkat menutup akses HP itu', async () => {
  const p = await buatPengguna('gudang');
  await sebagai(admin, `select api_v1.cabut_perangkat($1, 'HP hilang di pasar')`, [p.perangkat_id]);
  sama(await galat(sebagai(p.ktx, `select api_v1.saya()`)), 'perangkat_tidak_aktif');
});

// ---------------------------------------------------------------------------
// 3. Kode aktivasi
// ---------------------------------------------------------------------------
await uji('3a kode sekali pakai', async () => {
  const r = await buatPengguna('keuangan', false);
  const a = await aktivasi(r.kode_aktivasi);
  harus(!a.galat, 'pertama harus berhasil');
  sama((await aktivasi(r.kode_aktivasi)).galat, 'kode_tidak_valid');
});
await uji('3b kode tidak peka huruf besar/kecil & tanda hubung', async () => {
  const r = await buatPengguna('pengurus', false);
  const a = await aktivasi(r.kode_aktivasi.toLowerCase().replace('-', ' '));
  harus(!a.galat, `galat: ${a.galat}`);
});
await uji('3c kode lama batal saat kode baru diterbitkan', async () => {
  const r = await buatPengguna('pendamping', false);
  await terbitkan(r.pengguna_id, 'web');
  sama((await aktivasi(r.kode_aktivasi)).galat, 'kode_tidak_valid');
});
await uji('3d kode kedaluwarsa ditolak', async () => {
  const r = await buatPengguna('pengurus', false);
  await su(`update inti.kode_aktivasi set kedaluwarsa = now() - interval '1 minute' where pengguna_id = $1`, [r.pengguna_id]);
  sama((await aktivasi(r.kode_aktivasi)).galat, 'kode_tidak_valid');
});
await uji('3e kanal tidak cocok tidak menghabiskan kode; aplikasi wajib id perangkat', async () => {
  const r = await buatPengguna('mutu', false);
  const k1 = await aktivasi(r.kode_aktivasi, null, 'web');
  sama([k1.galat, k1.kanal], ['kanal_tidak_sesuai', 'aplikasi']);
  const e = await galat(aktivasi(r.kode_aktivasi, 'pendek', 'aplikasi'));
  sama(e, 'input_tidak_valid:id_perangkat');
  harus(!(await aktivasi(r.kode_aktivasi, 'hp-cadangan-1')).galat, 'kode masih berlaku');
  const w = await buatPengguna('keuangan', false);
  sama((await aktivasi(w.kode_aktivasi, 'hp-keuangan-01', 'aplikasi')).galat, 'kanal_tidak_sesuai');
  harus(!(await aktivasi(w.kode_aktivasi)).galat, 'kode web masih berlaku');
});
await uji('3f percobaan gagal tercatat & dibatasi 20 per 15 menit', async () => {
  await su(`delete from inti.percobaan_aktivasi_gagal`);
  for (let i = 0; i < 20; i++) sama((await aktivasi('ZZZZ-ZZZZ')).galat, 'kode_tidak_valid');
  const r = await buatPengguna('pengurus', false);
  sama((await aktivasi(r.kode_aktivasi)).galat, 'terlalu_banyak_percobaan', 'kode benar pun ditahan:');
  await su(`delete from inti.percobaan_aktivasi_gagal`);
  harus(!(await aktivasi(r.kode_aktivasi)).galat, 'setelah jeda kode benar diterima');
});
await uji('3g format kode XXXX-XXXX tanpa huruf/angka mirip', async () => {
  const rows = await su(`select inti.buat_kode_acak() k from generate_series(1, 200)`);
  for (const { k } of rows) harus(/^[A-HJ-NP-Z2-9]{4}-[A-HJ-NP-Z2-9]{4}$/.test(k), k);
  harus(new Set(rows.map((r) => r.k)).size === 200, 'kode berulang');
});

// ---------------------------------------------------------------------------
// 4. Pengguna
// ---------------------------------------------------------------------------
await uji('4a nomor HP dinormalisasi & tidak boleh ganda', async () => {
  const [{ r }] = await sebagai(admin, `select api_v1.buat_pengguna('Ibu Normal', '0813-1111 2222', array['keuangan'], null) r`);
  const [{ no_hp }] = await su(`select no_hp from inti.pengguna where id = $1`, [r.pengguna_id]);
  sama(no_hp, '+6281311112222');
  const e = await galat(sebagai(admin, `select api_v1.buat_pengguna('Ibu Ganda', '+62 813 1111 2222', array['keuangan'], null)`));
  sama(e, 'input_tidak_valid:no_hp_sudah_terdaftar');
});
await uji('4b peran lapangan wajib wilayah, peran tak dikenal ditolak', async () => {
  const e1 = await galat(sebagai(admin, `select api_v1.buat_pengguna('Tanpa Wilayah', '081377770001', array['pengumpul'], null)`));
  harus(e1?.startsWith('input_tidak_valid:'), e1);
  const e2 = await galat(sebagai(admin, `select api_v1.buat_pengguna('Petani Uji', '081377770002', array['petani'], 1::smallint)`));
  sama(e2, 'input_tidak_valid:peran');
});
await uji('4c admin tidak bisa menonaktifkan diri sendiri', async () => {
  const e = await galat(sebagai(admin, `select api_v1.ubah_status_pengguna($1, false, 'coba sendiri')`, [boot.pengguna_id]));
  sama(e, 'tidak_boleh_diri_sendiri');
});
await uji('4d admin bisa menonaktifkan admin lain; selalu tersisa admin aktif', async () => {
  await sebagai(pengguna.admin.ktx, `select api_v1.ubah_status_pengguna($1, false, 'rotasi tugas')`, [boot.pengguna_id]);
  sama(await galat(sebagai(admin, `select api_v1.saya()`)), 'tidak_terautentikasi', 'admin pertama nonaktif:');
  const e = await galat(sebagai(pengguna.admin.ktx, `select api_v1.ubah_status_pengguna($1, false, 'coba sendiri')`,
                                [pengguna.admin.pengguna_id]));
  sama(e, 'tidak_boleh_diri_sendiri');
  await sebagai(pengguna.admin.ktx, `select api_v1.ubah_status_pengguna($1, true, 'kembali bertugas')`, [boot.pengguna_id]);
  const [{ n }] = await su(`select count(*)::int n from inti.pengguna u join inti.peran_pengguna pp on pp.pengguna_id = u.id where pp.peran = 'admin' and u.aktif`);
  sama(n, 2);
});
await uji('4f penonaktifan: akses tertutup & kode batal, perangkat TIDAK dicabut (transaksi tertunda tetap diterima)', async () => {
  const p = await buatPengguna('pengumpul');
  await terbitkan(p.pengguna_id, 'aplikasi');
  await sebagai(admin, `select api_v1.ubah_status_pengguna($1, false, 'Berhenti jadi agen')`, [p.pengguna_id]);
  sama(await galat(sebagai(p.ktx, `select api_v1.saya()`)), 'tidak_terautentikasi');
  const [{ st }] = await sebagai(ANON, `select api_v1.status_perangkat($1) st`, [p.perangkat_id]);
  sama(st, 'aktif', 'data HP tidak dihapus:');
  const [{ k }] = await su(`select count(*)::int k from inti.kode_aktivasi where pengguna_id = $1
                              and dipakai_pada is null and dibatalkan_pada is null`, [p.pengguna_id]);
  sama(k, 0);
  await sebagai(admin, `select api_v1.ubah_status_pengguna($1, true, 'Kembali jadi agen')`, [p.pengguna_id]);
  const [{ s: saya }] = await sebagai(p.ktx, `select api_v1.saya() s`);
  sama(saya.id, p.pengguna_id, 'aktif lagi tanpa aktivasi ulang:');
});
await uji('4h status_perangkat: dicabut / diganti / tidak dikenal (bisa tanpa login)', async () => {
  const p = await buatPengguna('gudang');
  const st = async (id) => (await sebagai(ANON, `select api_v1.status_perangkat($1) st`, [id]))[0].st;
  sama(await st(p.perangkat_id), 'aktif');
  await sebagai(admin, `select api_v1.cabut_perangkat($1, 'HP hilang di pasar')`, [p.perangkat_id]);
  sama(await st(p.perangkat_id), 'dicabut');
  sama(await st(randomUUID()), 'tidak_dikenal');
  const q = await buatPengguna('pengumpul');
  const r = await terbitkan(q.pengguna_id, 'aplikasi');
  await aktivasi(r.kode_aktivasi, `hp-${randomUUID()}`);
  sama(await st(q.perangkat_id), 'dicabut', 'HP lama setelah diganti:');
});
await uji('4g alasan wajib untuk tindakan admin', async () => {
  const e = await galat(sebagai(admin, `select api_v1.cabut_perangkat($1, 'ok')`, [pengguna.gudang.perangkat_id]));
  sama(e, 'alasan_wajib');
});

// ---------------------------------------------------------------------------
// 5. Parameter
// ---------------------------------------------------------------------------
await uji('5a fee wajib nomor keputusan board', async () => {
  const e = await galat(sebagai(admin, `select api_v1.ubah_parameter('fee_basis_poin', '60', 'naik sesuai rapat', null)`));
  sama(e, 'no_keputusan_wajib');
  await sebagai(admin, `select api_v1.ubah_parameter('fee_basis_poin', '60', 'naik sesuai rapat', 'KB-03/IV/2027')`);
  const [{ nilai, no_keputusan }] = await su(`select nilai, no_keputusan from inti.parameter where kunci = 'fee_basis_poin'`);
  sama([nilai, no_keputusan], ['60', 'KB-03/IV/2027']);
  const [a] = await su(`select sebelum, sesudah, alasan from inti.audit where aksi = 'ubah_parameter' order by id desc limit 1`);
  sama(a.sebelum.nilai, '50');
  sama(a.sesudah.nilai, '60');
});
await uji('5b nilai di luar batas / format salah ditolak', async () => {
  for (const [k, v] of [['fee_basis_poin', '500'], ['pin_maks_gagal', '2'], ['batas_berat_kg', '-1'],
                        ['batas_berat_kg', '1e3'], ['versi_app_minimum', '1.2'], ['tidak_ada', '1']]) {
    const e = await galat(sebagai(admin, `select api_v1.ubah_parameter($1, $2, 'uji batas nilai', 'KB-1')`, [k, v]));
    harus(e?.startsWith('input_tidak_valid:'), `${k}=${v} -> ${e}`);
  }
});
await uji('5c alamat portal: kosong bawaan, https dirapikan, format lain ditolak, ikut ke HP lewat sinkron', async () => {
  const [{ nilai, tipe }] = await su(`select nilai, tipe from inti.parameter where kunci = 'alamat_portal'`);
  sama(nilai, ''); sama(tipe, 'alamat');
  for (const v of ['nusarempah.id', 'ftp://x.id', 'https://x.id/?batch=1', 'https://x.id/a b', 'https://-x.id', 'javascript:alert(1)', 'https://' + 'a'.repeat(100) + '.id']) {
    const e = await galat(sebagai(admin, `select api_v1.ubah_parameter('alamat_portal', $1, 'isi alamat portal', null)`, [v]));
    sama(e, 'input_tidak_valid:nilai', v);
  }
  await sebagai(admin, `select api_v1.ubah_parameter('alamat_portal', ' https://koperasi.example.org/nr/ ', 'web sudah dipasang', null)`);
  const [{ n }] = await su(`select nilai n from inti.parameter where kunci = 'alamat_portal'`);
  sama(n, 'https://koperasi.example.org/nr');
  const [{ r }] = await sebagai(pengguna.pengumpul.ktx, `select api_v1.lapor_sinkron('0.10.0', now()) r`);
  sama(r.parameter.alamat_portal, 'https://koperasi.example.org/nr');
  await sebagai(admin, `select api_v1.ubah_parameter('alamat_portal', '', 'kosongkan lagi', null)`);
  const e = await galat(sebagai(pengguna.pengurus.ktx, `select api_v1.ubah_parameter('alamat_portal', 'https://x.id', 'bukan admin', null)`));
  sama(e, 'izin_ditolak:parameter.ubah');
});

// ---------------------------------------------------------------------------
// 6. Sinkron perangkat
// ---------------------------------------------------------------------------
await uji('6a versi di bawah minimum diminta update', async () => {
  await sebagai(admin, `select api_v1.ubah_parameter('versi_app_minimum', '0.2.0', 'rilis perbaikan sinkron', null)`);
  const ktx = pengguna.pengumpul.ktx;
  const [{ r }] = await sebagai(ktx, `select api_v1.lapor_sinkron('0.1.9+12', now()) r`);
  harus(r.perlu_update === true, 'harus perlu update');
  const [{ r: r2 }] = await sebagai(ktx, `select api_v1.lapor_sinkron('0.10.0', now()) r`);
  harus(r2.perlu_update === false, '0.10.0 >= 0.2.0');
  const [{ r: r3 }] = await sebagai(ktx, `select api_v1.lapor_sinkron('rusak', now()) r`);
  harus(r3.perlu_update === true, 'versi rusak dianggap perlu update');
});
await uji('6b jam perangkat mencurigakan ditandai & diaudit, tetap diterima', async () => {
  const ktx = pengguna.pengumpul.ktx;
  const [{ r }] = await sebagai(ktx, `select api_v1.lapor_sinkron('0.2.0', now() - interval '2 hours') r`);
  harus(r.jam_mencurigakan === true, 'harus ditandai');
  const [{ n }] = await su(`select count(*)::int n from inti.audit where aksi = 'jam_perangkat_mencurigakan'`);
  harus(n >= 1, 'audit tercatat');
  const [{ t }] = await su(`select terakhir_sinkron is not null t from inti.perangkat where id = $1`, [pengguna.pengumpul.perangkat_id]);
  harus(t, 'terakhir_sinkron diperbarui');
});

// ---------------------------------------------------------------------------
// 7. Jejak audit
// ---------------------------------------------------------------------------
await uji('7a audit tidak bisa diubah, dihapus, atau dikosongkan (bahkan oleh pemilik)', async () => {
  for (const sql of [`update inti.audit set alasan = 'x'`, `delete from inti.audit`, `truncate inti.audit`]) {
    const e = await galat(su(sql));
    harus(e?.includes('append-only'), `${sql} -> ${e}`);
  }
});
await uji('7b rantai hash utuh', async () => {
  const [{ v }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.verifikasi_audit() v`);
  harus(v.utuh === true && v.jumlah > 10, JSON.stringify(v));
});
await uji('7c perubahan diam-diam (trigger dimatikan) terdeteksi', async () => {
  await db.exec('begin');
  try {
    await db.exec(`alter table inti.audit disable trigger audit_append_only`);
    const [{ id }] = (await db.query(`select id from inti.audit where aksi = 'ubah_parameter' order by id limit 1`)).rows;
    await db.query(`update inti.audit set sesudah = '{"nilai":"5"}' where id = $1`, [id]);
    await db.exec(`alter table inti.audit enable trigger audit_append_only`);
    await db.query(`select set_config('request.jwt.claims', $1, true)`, [JSON.stringify({ sub: pengguna.pengurus.uid })]);
    const [{ v }] = (await db.query(`select api_v1.verifikasi_audit() v`)).rows;
    harus(v.utuh === false && v.id_rusak_pertama === Number(id), JSON.stringify(v));
  } finally {
    await db.exec('rollback');
  }
});
await uji('7d audit mencatat pelaku & peran; kode aktivasi tidak pernah tersimpan polos', async () => {
  const [a] = await su(`select pelaku, peran::text from inti.audit where aksi = 'buat_pengguna' order by id limit 1`);
  sama(a.peran, 'admin');
  const [{ n }] = await su(
    `select count(*)::int n from inti.audit a, unnest($1::text[]) k
      where position(k in coalesce(a.sebelum::text, '') || coalesce(a.sesudah::text, '') || coalesce(a.alasan, '')) > 0`,
    [kodeTerbit]);
  sama(n, 0, 'kode aktivasi polos di audit:');
  const kolom = (await su(`select column_name from information_schema.columns
                            where table_schema = 'inti' and table_name = 'kode_aktivasi'`)).map((r) => r.column_name);
  harus(!kolom.includes('kode') && kolom.includes('kode_hash'), 'hanya hash yang disimpan');
});
await uji('7e baca_audit dibatasi maksimal 500 baris & bisa dipaging', async () => {
  const rows = await sebagai(admin, `select * from api_v1.baca_audit(3, null)`);
  sama(rows.length, 3);
  const lanjut = await sebagai(admin, `select * from api_v1.baca_audit(3, $1)`, [rows[2].id]);
  harus(Number(lanjut[0].id) < Number(rows[2].id), 'paging mundur');
});

// ---------------------------------------------------------------------------
// 8. Multi-peran (Rilis 1) & aktivasi QR / jarak jauh
// ---------------------------------------------------------------------------
const saya = async (ktx) => (await sebagai(ktx, `select api_v1.saya() s`))[0].s;

await uji('8a gudang + mutu: satu HP, menu = gabungan izin kedua peran', async () => {
  const p = await buatPengguna(['gudang', 'mutu']);
  const s = await saya(p.ktx);
  sama(s.peran, ['gudang', 'mutu']);
  harus(s.izin.includes('stok.kelola') && s.izin.includes('penerimaan.catat'), JSON.stringify(s.izin));
  harus(new Set(s.izin).size === s.izin.length, 'izin tidak boleh dobel');
});
await uji('8b kombinasi terlarang ditolak saat buat & ubah peran', async () => {
  for (const kombinasi of [['pengumpul', 'gudang'], ['pengumpul', 'mutu'], ['keuangan', 'admin']]) {
    const e = await galat(sebagai(admin, `select api_v1.buat_pengguna('Rangkap Terlarang', '081355550001', $1, 1::smallint)`, [kombinasi]));
    sama(e, 'input_tidak_valid:kombinasi_peran', kombinasi.join('+'));
  }
  const p = await buatPengguna('gudang');
  const e = await galat(sebagai(admin, `select api_v1.ubah_peran_pengguna($1, array['gudang','pengumpul'], 1::smallint, 'jadi agen juga')`, [p.pengguna_id]));
  sama(e, 'input_tidak_valid:kombinasi_peran');
  sama(await galat(sebagai(admin, `select api_v1.buat_pengguna('Tanpa Peran', '081355550002', array[]::text[], 1::smallint)`)),
       'input_tidak_valid:peran_kosong');
});
await uji('8c peran HP + web: akun login terpisah per kanal, izin tidak menyeberang', async () => {
  const p = await buatPengguna(['gudang', 'pengurus']);            // aktivasi HP
  const k = await terbitkan(p.pengguna_id, 'web');
  const w = await aktivasi(k.kode_aktivasi);                       // aktivasi web
  harus(w.uid !== p.uid, 'akun auth web harus beda dengan HP');
  sama(w.email, `${(await su(`select substr(no_hp, 2) n from inti.pengguna where id = $1`, [p.pengguna_id]))[0].n}@web.nusarempah.invalid`);
  const wktx = ktxDari(w);
  sama((await saya(p.ktx)).peran, ['gudang'], 'di HP:');
  sama((await saya(wktx)).peran, ['pengurus'], 'di web:');
  sama(await galat(sebagai(p.ktx, `select api_v1.verifikasi_audit()`)), 'izin_ditolak:audit.baca', 'izin web di HP:');
  const [{ v }] = await sebagai(wktx, `select api_v1.verifikasi_audit() v`);
  harus(v.utuh, 'web boleh baca audit tanpa header perangkat');
  sama(await galat(sebagai(wktx, `select api_v1.lapor_sinkron('0.2.0', now())`)), 'izin_ditolak:perangkat.aktivasi_sendiri');
});
await uji('8d audit mencatat izin & peran "sebagai apa"; rantai hash v1+v2 tetap utuh', async () => {
  const p = await buatPengguna(['admin', 'pendamping']);
  const k = await terbitkan(p.pengguna_id, 'web');
  const w = ktxDari(await aktivasi(k.kode_aktivasi));
  await sebagai(w, `select api_v1.buat_pengguna('Dibuat Rangkap', '081355550003', array['pendamping'], 1::smallint)`);
  const [a] = await su(`select peran::text, izin, versi from inti.audit where aksi = 'buat_pengguna' order by id desc limit 1`);
  sama([a.peran, a.izin, a.versi], ['admin', 'pengguna.kelola', 2]);
  const [{ v }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.verifikasi_audit() v`);
  harus(v.utuh, JSON.stringify(v));
});
await uji('8e kode jarak jauh: wajib nomor HP terdaftar; salah nomor tidak menghanguskan kode', async () => {
  const p = await buatPengguna('pengumpul', false);
  const k = await terbitkan(p.pengguna_id, 'aplikasi', 'jarak_jauh');
  sama((await aktivasi(k.kode_aktivasi, 'hp-penyusup-01', 'aplikasi', '081299990000')).galat, 'kode_tidak_valid', 'nomor lain:');
  sama((await aktivasi(k.kode_aktivasi, 'hp-penyusup-01', 'aplikasi', null)).galat, 'kode_tidak_valid', 'tanpa nomor:');
  const [{ no_hp }] = await su(`select no_hp from inti.pengguna where id = $1`, [p.pengguna_id]);
  const lokal = '0' + no_hp.slice(3);
  harus(!(await aktivasi(k.kode_aktivasi, 'hp-pemilik-01', 'aplikasi', lokal)).galat, 'pemilik dengan format 08.. diterima');
});
await uji('8f kode QR: berlaku 15 menit, isi "NR1:<kode>" diterima, hanya untuk HP', async () => {
  const p = await buatPengguna('mutu', false);
  const k = await terbitkan(p.pengguna_id, 'aplikasi', 'qr');
  harus(k.isi_qr === `NR1:${k.kode_aktivasi}`, k.isi_qr);
  const [{ menit }] = await su(`select round(extract(epoch from kedaluwarsa - diterbitkan_pada) / 60)::int menit
                                  from inti.kode_aktivasi where pengguna_id = $1 and dipakai_pada is null and dibatalkan_pada is null`,
                               [p.pengguna_id]);
  sama(menit, 15);
  harus(!(await aktivasi(k.isi_qr, 'hp-mutu-qr-01', 'aplikasi', null)).galat, 'QR tanpa nomor HP diterima');
  const w = await buatPengguna('keuangan', false);
  const e = await galat(sebagai(admin, `select api_v1.terbitkan_kode_aktivasi($1, 'web', 'qr', 'coba qr web')`, [w.pengguna_id]));
  sama(e, 'input_tidak_valid:metode');
  const e2 = await galat(sebagai(admin, `select api_v1.terbitkan_kode_aktivasi($1, 'aplikasi', 'qr', 'tidak punya peran HP')`, [w.pengguna_id]));
  sama(e2, 'input_tidak_valid:kanal');
});
await uji('8g ubah peran: tidak untuk diri sendiri; mencabut semua peran HP ikut mencabut perangkat', async () => {
  sama(await galat(sebagai(admin, `select api_v1.ubah_peran_pengguna($1, array['admin','pendamping'], 1::smallint, 'tambah sendiri')`,
                           [boot.pengguna_id])), 'tidak_boleh_diri_sendiri');
  const p = await buatPengguna(['gudang', 'pengurus']);
  await sebagai(admin, `select api_v1.ubah_peran_pengguna($1, array['pengurus'], null, 'pindah tugas ke pengurus')`, [p.pengguna_id]);
  sama((await sebagai(ANON, `select api_v1.status_perangkat($1) st`, [p.perangkat_id]))[0].st, 'dicabut');
  const [a] = await su(`select sebelum->'peran' s, sesudah->'peran' t from inti.audit where aksi = 'ubah_peran_pengguna' order by id desc limit 1`);
  sama([a.s, a.t], [['gudang', 'pengurus'], ['pengurus']]);
});
await uji('8h keluar dari HP ini: ditolak bila ada data tertunda; berhasil = perangkat dicabut', async () => {
  const p = await buatPengguna('pengumpul');
  sama(await galat(sebagai(p.ktx, `select api_v1.keluar_perangkat(3)`)), 'masih_ada_data_tertunda');
  await sebagai(p.ktx, `select api_v1.keluar_perangkat(0)`);
  sama((await sebagai(ANON, `select api_v1.status_perangkat($1) st`, [p.perangkat_id]))[0].st, 'dicabut');
  sama(await galat(sebagai(p.ktx, `select api_v1.saya()`)), 'perangkat_tidak_aktif');
});
await uji('8i matriks pemisahan tugas di DB sama dengan Dart (diisi generator)', async () => {
  const rows = await su(`select peran_a::text || '+' || peran_b::text k from inti.kombinasi_peran_terlarang order by 1`);
  sama(rows.map((r) => r.k), ['keuangan+admin', 'pengumpul+gudang', 'pengumpul+mutu']);
});

// ---------------------------------------------------------------------------
// 9. Rilis 1: petani, harga, transaksi, koreksi, gudang, opname, sinkron
// ---------------------------------------------------------------------------
const ABJAD = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
const kodeStruk = () => Array.from({ length: 10 }, () => ABJAD[Math.floor(Math.random() * ABJAD.length)]).join('');
const totalDari = (g, h) => Math.floor((g * h + 500) / 1000);
// Kirim item antrean seperti HP. `waktu` default sekarang.
async function kirim(ktx, ...item) {
  const isi = item.map((it) => ({ id_klien: it.id_klien ?? randomUUID(), waktu_perangkat: it.waktu ?? new Date().toISOString(),
                                  jenis: it.jenis, isi: it.isi }));
  const [{ r }] = await sebagai(ktx, `select api_v1.kirim_antrean($1::jsonb) r`, [JSON.stringify(isi)]);
  return r.map((x, i) => ({ ...x, id_klien: isi[i].id_klien }));
}
const satu = async (ktx, it) => (await kirim(ktx, it))[0];
const P = pengguna.pengumpul, G = pengguna.gudang;
let harga1;
const petaniIds = {};
async function daftarPetani(ktx, nama, desa = 'Hila', extra = {}) {
  const id = randomUUID();
  const r = await satu(ktx, { jenis: 'petani_daftar', isi: { id, nama, desa, persetujuan_pada: new Date().toISOString(),
                                                             lahan: [{ id: randomUUID(), komoditas: 'cengkeh', luas_ha: 1.5 }], ...extra } });
  return { id, r };
}
function itemTransaksi(petani, berat, kelas = 'A', extra = {}) {
  const h = { A: harga1.harga_a, B: harga1.harga_b, C: harga1.harga_c }[kelas];
  return { jenis: 'transaksi', isi: { id: randomUUID(), kode_struk: kodeStruk(), petani_id: petani, komoditas: 'cengkeh', kelas,
           alasan_mutu: kelas === 'A' ? [] : ['kadar_air'], berat_gram: berat, harga_id: harga1.id, harga_per_kg: h,
           total: totalDari(berat, h), ...extra } };
}

await uji('9a harga: A>=B>=C, tidak tumpang tindih, perubahan >15% minta konfirmasi', async () => {
  sama(await galat(sebagai(admin, `select api_v1.terbitkan_harga('cengkeh', 100000, 110000, 85000, current_date - 10, current_date + 20, 'urutan salah')`)),
       'input_tidak_valid:urutan_harga');
  const [{ r }] = await sebagai(admin, `select api_v1.terbitkan_harga('cengkeh', 110000, 100000, 85000, current_date - 10, current_date + 20, 'harga awal musim') r`);
  sama(r.versi, 1);
  sama(await galat(sebagai(admin, `select api_v1.terbitkan_harga('cengkeh', 110000, 100000, 85000, current_date + 5, current_date + 30, 'tumpang')`)),
       'input_tidak_valid:periode_tumpang_tindih');
  sama(await galat(sebagai(admin, `select api_v1.terbitkan_harga('cengkeh', 140000, 100000, 85000, current_date + 21, current_date + 40, 'naik tajam')`, [], { simpan: false })),
       'perlu_konfirmasi_harga');
  harus(!(await galat(sebagai(admin, `select api_v1.terbitkan_harga('cengkeh', 140000, 100000, 85000, current_date + 21, current_date + 40, 'naik tajam', true)`, [], { simpan: false }))),
        'dengan konfirmasi kedua diterima');
  [harga1] = await su(`select * from inti.harga_acuan where id = $1`, [r.id]);
  harga1.harga_a = Number(harga1.harga_a); harga1.harga_b = Number(harga1.harga_b); harga1.harga_c = Number(harga1.harga_c); harga1.id = Number(harga1.id);
  sama(await galat(sebagai(P.ktx, `select api_v1.terbitkan_harga('cengkeh', 1, 1, 1, current_date + 50, current_date + 60, 'pengumpul')`)),
       'izin_ditolak:harga.kelola');
});
await uji('9b daftar petani offline: kode anggota, data mirip ditandai, kiriman ulang tidak dobel', async () => {
  const a = await daftarPetani(P.ktx, 'Yosef Latumahina');
  sama(a.r.hasil, 'diterima');
  harus(/^P1-\d{5}$/.test(a.r.data.kode), a.r.data.kode);
  sama(a.r.data.kemungkinan_ganda, false);
  petaniIds.yosef = a.id;
  const b = await daftarPetani(P.ktx, 'yosef latumahina');
  sama(b.r.data.kemungkinan_ganda, true, 'nama+desa sama:');
  petaniIds.yosefGanda = b.id;
  const idk = randomUUID();
  const it = { id_klien: idk, jenis: 'petani_daftar', isi: { id: randomUUID(), nama: 'Maria Tuhumury', desa: 'Hila', persetujuan_pada: new Date().toISOString() } };
  sama((await satu(P.ktx, it)).hasil, 'diterima');
  const ulang = await satu(P.ktx, it);
  sama([ulang.hasil, ulang.ulang], ['diterima', true]);
  sama((await su(`select count(*)::int n from inti.petani where nama = 'Maria Tuhumury'`))[0].n, 1);
  petaniIds.maria = it.isi.id;
  sama((await satu(P.ktx, { jenis: 'petani_daftar', isi: { id: randomUUID(), nama: 'Tanpa Setuju', desa: 'Hila' } })).galat,
       'input_tidak_valid:persetujuan');
  const [{ d }] = await sebagai(P.ktx, `select api_v1.tarik_data() d`);
  const yosef = d.petani.find((x) => x.id === petaniIds.yosef);
  harus(yosef && yosef.lahan.length === 1, 'petani & lahan tertarik ke HP');
  harus(!JSON.stringify(d.petani).includes('rekening'), 'rekening tidak pernah dikirim ke HP');
});
await uji('9c transaksi: total diperiksa server, alasan mutu B/C, konfirmasi >500 kg, item gagal tidak menghambat item lain', async () => {
  const ok = itemTransaksi(petaniIds.yosef, 12500, 'A');
  const salahTotal = itemTransaksi(petaniIds.yosef, 12500, 'A', { total: 999 });
  const bTanpaAlasan = itemTransaksi(petaniIds.yosef, 5000, 'B', { alasan_mutu: [] });
  const besar = itemTransaksi(petaniIds.yosef, 600000, 'A');
  const besarOk = itemTransaksi(petaniIds.maria, 600000, 'C', { berat_besar_dikonfirmasi: true });
  const h = await kirim(P.ktx, ok, salahTotal, bTanpaAlasan, besar, besarOk);
  sama(h.map((x) => x.galat ?? x.hasil), ['diterima', 'input_tidak_valid:total', 'input_tidak_valid:alasan_mutu',
                                          'perlu_konfirmasi_berat', 'diterima']);
  sama(h[4].data.tanda, ['berat_besar']);
  const [t] = await su(`select total, harga_per_kg from inti.transaksi where id = $1`, [ok.isi.id]);
  sama([Number(t.total), Number(t.harga_per_kg)], [1375000, 110000]);
  petaniIds.trxOk = ok.isi.id;
  petaniIds.trxBesar = besarOk.isi.id;
  // Mutu tidak berhak mencatat pembelian; append-only bahkan untuk superuser.
  const m = await satu(pengguna.mutu.ktx, itemTransaksi(petaniIds.yosef, 1000));
  sama(m.galat, 'izin_ditolak:transaksi.catat');
  harus((await galat(su(`update inti.transaksi set total = 1 where id = $1`, [ok.isi.id])))?.includes('append-only'), 'append-only');
  // Petani wilayah lain ditolak.
  const p2 = await buatPenggunaWilayah('pengumpul', 2);
  sama((await satu(p2.ktx, itemTransaksi(petaniIds.yosef, 1000))).galat, 'input_tidak_valid:petani');
});
await uji('9d koreksi: foto wajib untuk berat, satu menunggu per transaksi, penyetuju bukan pengaju, nilai berlaku berubah', async () => {
  const dasar = { transaksi_id: petaniIds.trxOk, jenis: 'berat', nilai_baru: { berat_gram: 12000 }, keterangan: 'salah baca timbangan' };
  sama((await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: randomUUID(), ...dasar } })).galat, 'input_tidak_valid:foto');
  const kid = randomUUID();
  sama((await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: kid, ...dasar, foto_base64: Buffer.from('foto').toString('base64') } })).hasil, 'diterima');
  sama((await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: randomUUID(), ...dasar, foto_base64: 'AAAA' } })).galat,
       'koreksi_masih_menunggu');
  const [k] = await sebagai(admin, `select * from api_v1.daftar_koreksi('menunggu') where id = $1`, [kid]);
  sama([k.ada_foto, k.nilai_lama.berat_gram], [true, 12500]);
  await sebagai(admin, `select api_v1.putuskan_koreksi($1, true, 'foto timbangan jelas')`, [kid]);
  const [{ d }] = await sebagai(P.ktx, `select api_v1.tarik_data() d`);
  const t = d.transaksi.find((x) => x.id === petaniIds.trxOk);
  sama([t.berat_gram, t.total, t.dikoreksi], [12000, 1320000, true]);
  sama(d.koreksi.find((x) => x.id === kid).status, 'disetujui');
  // Orang yang sama (pengumpul + admin, akun HP & web terpisah) tidak boleh menyetujui koreksinya sendiri.
  const rangkap = await buatPengguna(['pengumpul', 'admin']);
  const kw = await terbitkan(rangkap.pengguna_id, 'web');
  const web = ktxDari(await aktivasi(kw.kode_aktivasi));
  const pt = await daftarPetani(rangkap.ktx, 'Petani Rangkap');
  const tr = itemTransaksi(pt.id, 2000);
  await kirim(rangkap.ktx, tr);
  const k2 = randomUUID();
  await satu(rangkap.ktx, { jenis: 'koreksi_ajukan', isi: { id: k2, transaksi_id: tr.isi.id, jenis: 'lainnya', nilai_baru: {}, keterangan: 'nomor nota keliru' } });
  sama(await galat(sebagai(web, `select api_v1.putuskan_koreksi($1, true, 'setujui sendiri')`, [k2])), 'tidak_boleh_diri_sendiri');
  // Pengaju boleh menarik selama menunggu.
  sama((await satu(rangkap.ktx, { jenis: 'koreksi_tarik', isi: { koreksi_id: k2 } })).hasil, 'diterima');
});
await uji('9e penerimaan gudang: timbang ulang, selisih >3% ditandai, tidak bisa diterima dua kali, stok bertambah', async () => {
  const [{ d }] = await sebagai(G.ktx, `select api_v1.tarik_data() d`);
  const t = d.transaksi.find((x) => x.id === petaniIds.trxOk);
  harus(t && t.petani === 'Yosef Latumahina' && t.berat_gram === 12000, 'gudang melihat transaksi wilayahnya (nilai terkoreksi)');
  harus(!('total' in t), 'gudang tidak perlu melihat nilai uang');
  const id = randomUUID();
  const r = await satu(G.ktx, { jenis: 'penerimaan', isi: { id, pengumpul_id: P.pengguna_id, komoditas: 'cengkeh', kelas: 'A',
                                                            transaksi_ids: [petaniIds.trxOk], berat_timbang_gram: 11500 } });
  harus(r.hasil === 'diterima', JSON.stringify(r));
  sama([r.hasil, r.data.perlu_periksa, Number(r.data.selisih_persen)], ['diterima', true, 4.17]);
  const lagi = await satu(G.ktx, { jenis: 'penerimaan', isi: { id: randomUUID(), pengumpul_id: P.pengguna_id, komoditas: 'cengkeh',
                                                               kelas: 'A', transaksi_ids: [petaniIds.trxOk], berat_timbang_gram: 11500 } });
  sama(lagi.galat, 'transaksi_sudah_diterima');
  const salahKelas = await satu(G.ktx, { jenis: 'penerimaan', isi: { id: randomUUID(), pengumpul_id: P.pengguna_id, komoditas: 'cengkeh',
                                                                     kelas: 'A', transaksi_ids: [petaniIds.trxBesar], berat_timbang_gram: 600000 } });
  sama(salahKelas.galat, 'input_tidak_valid:transaksi', 'kelas C tidak boleh masuk penerimaan kelas A:');
  const [{ g }] = await su(`select inti.stok_gram(1::smallint, 'cengkeh', 'A')::int g`);
  sama(g, 11500);
  sama((await satu(P.ktx, { jenis: 'penerimaan', isi: { id: randomUUID() } })).galat, 'izin_ditolak:stok.kelola');
});
await uji('9f stok keluar tidak boleh melebihi stok', async () => {
  sama((await satu(G.ktx, { jenis: 'mutasi_keluar', isi: { id: randomUUID(), komoditas: 'cengkeh', kelas: 'A', berat_gram: 20000, tujuan: 'Pembeli Surabaya' } })).galat,
       'stok_tidak_cukup');
  sama((await satu(G.ktx, { jenis: 'mutasi_keluar', isi: { id: randomUUID(), komoditas: 'cengkeh', kelas: 'A', berat_gram: 1500, tujuan: 'Pembeli Surabaya' } })).hasil,
       'diterima');
  sama((await su(`select inti.stok_gram(1::smallint, 'cengkeh', 'A')::int g`))[0].g, 10000);
});
await uji('9g opname: saldo awal sekali sebelum ada mutasi; ttd keuangan membukukan selisih; penanda tangan beda orang', async () => {
  sama((await satu(G.ktx, { jenis: 'opname', isi: { id: randomUUID(), mode: 'saldo_awal', baris: [{ komoditas: 'cengkeh', kelas: 'A', fisik_gram: 1 }] } })).galat,
       'saldo_awal_sudah_ada', 'gudang yang sudah punya mutasi:');
  const g2 = await buatPenggunaWilayah('gudang', 2);
  const sa = randomUUID();
  sama((await satu(g2.ktx, { jenis: 'opname', isi: { id: sa, mode: 'saldo_awal', baris: [
    { komoditas: 'cengkeh', kelas: 'A', fisik_gram: 250000 }, { komoditas: 'pala', kelas: 'B', fisik_gram: 40000 }] } })).hasil, 'diterima');
  sama(await galat(sebagai(G.ktx, `select api_v1.ttd_opname($1)`, [sa])), 'izin_ditolak:opname.ttd_keuangan');
  await sebagai(pengguna.keuangan.ktx, `select api_v1.ttd_opname($1)`, [sa]);
  sama((await su(`select inti.stok_gram(2::smallint, 'cengkeh', 'A')::int g`))[0].g, 250000);
  sama((await satu(g2.ktx, { jenis: 'opname', isi: { id: randomUUID(), mode: 'saldo_awal', baris: [{ komoditas: 'cengkeh', kelas: 'A', fisik_gram: 1 }] } })).galat,
       'saldo_awal_sudah_ada');
  const ob = randomUUID();
  const r = await satu(G.ktx, { jenis: 'opname', isi: { id: ob, mode: 'bulanan', baris: [{ komoditas: 'cengkeh', kelas: 'A', fisik_gram: 9800, alasan: 'susut kering' }] } });
  sama(r.data.baris[0].sistem_gram, 10000, 'stok sistem dihitung server:');
  await sebagai(pengguna.keuangan.ktx, `select api_v1.ttd_opname($1)`, [ob]);
  sama((await su(`select inti.stok_gram(1::smallint, 'cengkeh', 'A')::int g`))[0].g, 9800);
  const [m] = await su(`select jenis, berat_gram::int b, alasan from inti.mutasi_stok where rujukan = $1`, ['opname:' + ob]);
  sama([m.jenis, m.b, m.alasan], ['penyesuaian', -200, 'susut kering']);
  sama(await galat(sebagai(pengguna.keuangan.ktx, `select api_v1.ttd_opname($1)`, [ob])), 'input_tidak_valid:opname', 'terkunci:');
});
await uji('9h akun nonaktif: data yang dicatat sebelum dinonaktifkan tetap diterima, sesudahnya ditolak', async () => {
  const p = await buatPengguna('pengumpul');
  const pt = await daftarPetani(p.ktx, 'Petani Nonaktif');
  const sebelum = new Date(Date.now() - 3600e3).toISOString();
  await sebagai(admin, `select api_v1.ubah_status_pengguna($1, false, 'berhenti bertugas')`, [p.pengguna_id]);
  const h = await kirim(p.ktx, { ...itemTransaksi(pt.id, 1000), waktu: sebelum }, itemTransaksi(pt.id, 1000));
  sama(h.map((x) => x.galat ?? x.hasil), ['diterima', 'akun_nonaktif']);
});
await uji('9i impor petani lama + gabung data ganda: transaksi duplikat dihitung atas nama petani utama', async () => {
  const [{ r }] = await sebagai(admin, `select api_v1.impor_petani($1::jsonb, 1::smallint, $2, 'impor buku anggota 2026') r`, [
    JSON.stringify([{ nama: 'Yosef Latumahina', desa: 'Hila' }, { nama: 'Anton Pattinama', desa: 'Kaitetu', no_hp: '081233334444', komoditas: 'pala', luas_ha: '0.75' },
                    { nama: 'X', desa: 'Hila' }]), P.pengguna_id]);
  sama([r.masuk, r.kemungkinan_ganda, r.gagal.length, r.gagal[0].baris], [2, 1, 1, 3]);
  const ganda = await sebagai(admin, `select id, nama from api_v1.daftar_petani(null, true)`);
  harus(ganda.some((x) => x.id === petaniIds.yosefGanda), 'data ganda muncul untuk ditinjau');
  const trx = itemTransaksi(petaniIds.yosefGanda, 3000);
  await kirim(P.ktx, trx);
  await sebagai(admin, `select api_v1.gabung_petani($1, $2, 'orang yang sama, dicek KTP')`, [petaniIds.yosef, petaniIds.yosefGanda]);
  const [t] = await sebagai(admin, `select petani, petani_kode from api_v1.daftar_transaksi(null, null, null) where id = $1`, [trx.isi.id]);
  sama(t.petani, 'Yosef Latumahina');
  sama((await satu(P.ktx, itemTransaksi(petaniIds.yosefGanda, 1000))).galat, 'input_tidak_valid:petani', 'petani arsip:');
});
await uji('9j rekening: diajukan pengumpul, disetujui admin lain, hanya keuangan yang membaca (diaudit)', async () => {
  const aid = randomUUID();
  sama((await satu(P.ktx, { jenis: 'petani_ajukan', isi: { id: aid, petani_id: petaniIds.yosef, jenis: 'rekening',
         nilai_baru: { bank: 'BRI', nomor: '123401000123', atas_nama: 'Yosef Latumahina' } } })).hasil, 'diterima');
  await sebagai(admin, `select api_v1.putuskan_pengajuan_petani($1, true, 'buku tabungan dicek')`, [aid]);
  sama(await galat(sebagai(admin, `select * from api_v1.baca_rekening_petani($1)`, [petaniIds.yosef])), 'izin_ditolak:petani.baca_rekening');
  const [rk] = await sebagai(pengguna.keuangan.ktx, `select * from api_v1.baca_rekening_petani($1)`, [petaniIds.yosef]);
  sama(rk.nomor, '123401000123');
  const [a] = await su(`select aksi, sesudah from inti.audit where objek_id = $1 order by id desc limit 2`, [petaniIds.yosef]);
  sama(a.aksi, 'baca_rekening');
  const semuaAudit = JSON.stringify(await su(`select sebelum, sesudah from inti.audit`));
  harus(!semuaAudit.includes('123401000123'), 'nomor rekening tidak pernah masuk audit');
});
await uji('9k monitor sinkron: jumlah tertunda & kiriman ditolak per HP', async () => {
  await sebagai(P.ktx, `select api_v1.lapor_sinkron('0.2.0', now(), 4)`);
  const m = await sebagai(admin, `select * from api_v1.monitor_sinkron()`);
  const baris = m.find((x) => x.perangkat_id === P.perangkat_id);
  harus(baris && baris.tertunda === 4 && Number(baris.ditolak_7h) >= 2, JSON.stringify(baris));
  const d = await sebagai(admin, `select * from api_v1.kiriman_ditolak($1)`, [P.perangkat_id]);
  harus(d.some((x) => x.galat === 'input_tidak_valid:total'), 'alasan penolakan terlihat admin');
  sama(await galat(sebagai(admin, `select api_v1.kirim_antrean('[]'::jsonb)`)), 'izin_ditolak:perangkat.aktivasi_sendiri', 'akun web:');
});
await uji('9m foto bukti koreksi dikirim sebagai base64 satu baris (bisa dibaca web)', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Foto');
  const t = itemTransaksi(pt.id, 3000);
  sama((await satu(P.ktx, t)).hasil, 'diterima');
  const foto = Buffer.alloc(5000, 7);
  const kid = randomUUID();
  sama((await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: kid, transaksi_id: t.isi.id, jenis: 'berat', nilai_baru: { berat_gram: 2900 },
                                                         keterangan: 'timbangan bergeser', foto_base64: foto.toString('base64') } })).hasil, 'diterima');
  const [{ b }] = await sebagai(admin, `select api_v1.foto_bukti_koreksi($1) b`, [kid]);
  harus(!/\s/.test(b), 'tanpa baris baru / spasi');
  sama(Buffer.from(b, 'base64').equals(foto), true, 'isi foto utuh:');
});
await uji('9n audit per bidang: admin semua; keuangan transaksi/stok/harga/rekening; pengurus tata kelola; pendamping petani tanpa rekening', async () => {
  const semua = await sebagai(admin, `select objek, aksi from api_v1.baca_audit(500, null)`);
  const lihat = async (ktx) => sebagai(ktx, `select objek, aksi from api_v1.baca_audit(500, null)`);
  const objek = (rows) => new Set(rows.map((r) => r.objek));
  harus(objek(semua).has('pengguna') && objek(semua).has('petani') && objek(semua).has('transaksi'), 'admin melihat semua bidang');
  const k = await lihat(pengguna.keuangan.ktx);
  harus(k.length > 0 && k.length < semua.length, `keuangan dibatasi (${k.length}/${semua.length})`);
  harus(!objek(k).has('pengguna') && !objek(k).has('perangkat'), 'keuangan tidak melihat pengguna/perangkat');
  harus(k.every((r) => r.objek !== 'petani' || ['baca_rekening', 'setujui_ubah_petani', 'tolak_ubah_petani'].includes(r.aksi)), 'petani hanya rekening');
  harus(objek(k).has('transaksi') && objek(k).has('opname'), 'keuangan melihat transaksi & opname');
  const u = await lihat(pengguna.pengurus.ktx);
  harus(objek(u).has('pengguna') && !objek(u).has('petani') && !objek(u).has('transaksi'), `pengurus: ${[...objek(u)]}`);
  const d = await lihat(pengguna.pendamping.ktx);
  harus(d.length > 0 && [...objek(d)].every((o) => o === 'petani') && d.every((r) => r.aksi !== 'baca_rekening'), 'pendamping: petani saja');
  sama((await sebagai(pengguna.keuangan.ktx, `select api_v1.verifikasi_audit() v`))[0].v.utuh, true, 'semua boleh verifikasi rantai:');
});
await uji('9o riwayat mutasi: saldo awal/masuk/keluar/penyesuaian dengan keterangan; jumlahnya = stok', async () => {
  const [{ d }] = await sebagai(G.ktx, `select api_v1.tarik_data() d`);
  const jenis = new Set(d.mutasi.map((m) => m.jenis));
  harus(jenis.has('masuk') && jenis.has('keluar') && jenis.has('penyesuaian'), [...jenis].join(','));
  const keluar = d.mutasi.find((m) => m.jenis === 'keluar');
  harus(keluar.berat_gram < 0 && keluar.keterangan.startsWith('Ke Pembeli Surabaya'), JSON.stringify(keluar));
  harus(d.mutasi.find((m) => m.jenis === 'masuk').keterangan.startsWith('Dari Uji pengumpul'), 'masuk menyebut pengumpul asal');
  const ca = d.mutasi.filter((m) => m.komoditas === 'cengkeh' && m.kelas === 'A').reduce((a, m) => a + Number(m.berat_gram), 0);
  sama(ca, (await su(`select inti.stok_gram(1::smallint, 'cengkeh', 'A')::int g`))[0].g, 'jumlah mutasi = stok:');
  const [{ dp }] = await sebagai(P.ktx, `select api_v1.tarik_data() dp`);
  sama(dp.mutasi.length, 0, 'pengumpul tidak menerima mutasi:');
  const w = await sebagai(pengguna.keuangan.ktx, `select * from api_v1.daftar_mutasi(2::smallint, 50)`);
  harus(w.length > 0 && w.every((m) => m.wilayah_id === 2) && w.some((m) => m.jenis === 'saldo_awal'), 'web: filter wilayah & saldo awal');
  sama(await galat(sebagai(P.ktx, `select * from api_v1.daftar_mutasi(null, 10)`)), 'izin_ditolak:stok.baca');
});
await uji('10a harga per wilayah: draf → terbit, versi berlanjut, tumpang tindih per wilayah, papan harga, HP memakai harga wilayah', async () => {
  const sebelum = (await su(`select max(versi) v from inti.harga_acuan where komoditas = 'cengkeh'`))[0].v;
  const [{ r }] = await sebagai(admin, `select api_v1.simpan_harga('cengkeh', 1::smallint, 112000, 101000, 86000, current_date, current_date + 30, 'harga Maluku', true) r`);
  harus(r.id_draf, JSON.stringify(r));
  // Draf belum mengubah apa pun yang dipakai HP.
  const [{ d0 }] = await sebagai(P.ktx, `select api_v1.tarik_data() d0`);
  harus(d0.harga.every((h) => h.wilayah_id === null), 'draf tidak terkirim ke HP');
  const draf = await sebagai(admin, `select * from api_v1.daftar_draf_harga()`);
  harus(draf.some((x) => x.id === r.id_draf && x.wilayah_id === 1 && x.dibuat_oleh), 'draf terdaftar');
  sama(await galat(sebagai(P.ktx, `select * from api_v1.daftar_draf_harga()`)), 'izin_ditolak:harga.kelola');
  const [{ t }] = await sebagai(admin, `select api_v1.terbitkan_draf_harga(${r.id_draf}, 'disetujui rapat') t`);
  sama(t.versi, sebelum + 1, 'versi bernomor lanjut per komoditas:');
  sama(await galat(sebagai(admin, `select api_v1.terbitkan_draf_harga(${r.id_draf}, 'terbit lagi')`)), 'input_tidak_valid:draf');
  // Wilayah lain tidak terpengaruh tumpang tindih wilayah 1, tetapi wilayah 1 sendiri tidak boleh tumpang tindih.
  sama(await galat(sebagai(admin, `select api_v1.simpan_harga('cengkeh', 1::smallint, 112000, 101000, 86000, current_date + 5, current_date + 9, 'dobel')`)),
       'input_tidak_valid:periode_tumpang_tindih');
  sama(await galat(sebagai(admin, `select api_v1.simpan_harga('cengkeh', 9::smallint, 112000, 101000, 86000, current_date, current_date + 9, 'wilayah salah', true)`)),
       'input_tidak_valid:komoditas');
  // Lonjakan > 15% dibanding harga nasional yang berlaku perlu konfirmasi.
  sama(await galat(sebagai(admin, `select api_v1.simpan_harga('cengkeh', 2::smallint, 150000, 101000, 86000, current_date, current_date + 9, 'naik tajam')`, [], { simpan: false })),
       'perlu_konfirmasi_harga');
  const [{ h }] = await sebagai(P.ktx, `select api_v1.tarik_data() h`);
  harus(h.harga.some((x) => x.wilayah_id === 1 && Number(x.harga_a) === 112000), 'HP wilayah 1 menerima harga wilayah');
  const papan = await sebagai(P.ktx, `select * from api_v1.papan_harga(1::smallint)`);
  const c = papan.find((x) => x.komoditas === 'cengkeh');
  harus(c && Number(c.harga_a) === 112000 && c.berlaku_untuk === 'Wilayah ini', JSON.stringify(c));
  const papan2 = await sebagai(P.ktx, `select * from api_v1.papan_harga(2::smallint)`);
  harus(papan2.find((x) => x.komoditas === 'cengkeh').berlaku_untuk === 'Semua wilayah', 'wilayah 2 tetap harga nasional');
  // Batal draf tercatat & tidak bisa diterbitkan.
  const [{ r2 }] = await sebagai(admin, `select api_v1.simpan_harga('pala', 2::smallint, 90000, 80000, 70000, current_date + 40, current_date + 50, 'usulan', true) r2`);
  await sebagai(admin, `select api_v1.batalkan_draf_harga(${r2.id_draf}, 'tidak jadi')`);
  sama(await galat(sebagai(admin, `select api_v1.terbitkan_draf_harga(${r2.id_draf}, 'coba terbit')`)), 'input_tidak_valid:draf');
  const au = await su(`select aksi from inti.audit where aksi in ('simpan_draf_harga','batalkan_draf_harga') order by id`);
  harus(au.length >= 3, 'draf & pembatalan tercatat di audit');
  // Keuangan melihat audit harga (bidangnya).
  const k = await sebagai(pengguna.keuangan.ktx, `select aksi from api_v1.baca_audit(500, null)`);
  harus(k.some((x) => x.aksi === 'simpan_draf_harga'), 'keuangan melihat audit harga');
});
await uji('10b panduan foto mutu: hanya JPEG/PNG ≤ 300 KB, unduh bertahap, pengumpul baca saja', async () => {
  const jpeg = Buffer.concat([Buffer.from([0xff, 0xd8, 0xff, 0xe0]), Buffer.alloc(2000, 7)]).toString('base64');
  await sebagai(admin, `select api_v1.simpan_panduan_mutu('cengkeh', 'A', 'Kering merata, merah kecokelatan, utuh', $1, 'panduan awal')`, [jpeg]);
  sama(await galat(sebagai(admin, `select api_v1.simpan_panduan_mutu('cengkeh', 'B', 'Agak pucat', $1, 'bukan gambar')`, [Buffer.from('halo dunia').toString('base64')])),
       'input_tidak_valid:foto');
  const besar = Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47]), Buffer.alloc(300001)]).toString('base64');
  sama(await galat(sebagai(admin, `select api_v1.simpan_panduan_mutu('cengkeh', 'B', 'Agak pucat', $1, 'terlalu besar')`, [besar])), 'input_tidak_valid:foto');
  sama(await galat(sebagai(admin, `select api_v1.simpan_panduan_mutu('cengkeh', 'D', 'Kelas tak ada', null, 'kelas salah')`)), 'input_tidak_valid:komoditas');
  const semua = await sebagai(P.ktx, `select * from api_v1.panduan_mutu(null)`);
  const a = semua.find((x) => x.komoditas === 'cengkeh' && x.kelas === 'A');
  harus(a && !/\s/.test(a.foto) && Buffer.from(a.foto, 'base64').length === 2004, 'foto utuh tanpa spasi');
  const sejak = semua.map((x) => x.diubah_pada).sort().at(-1);
  sama((await sebagai(P.ktx, `select * from api_v1.panduan_mutu($1)`, [sejak])).length, 0, 'tidak ada yang baru:');
  // Ubah teks saja: foto lama dipertahankan dan baris itu muncul lagi sebagai "baru".
  await sebagai(admin, `select api_v1.simpan_panduan_mutu('cengkeh', 'A', 'Kering merata, utuh, tanpa tangkai', null, 'perjelas')`);
  const baru = await sebagai(P.ktx, `select * from api_v1.panduan_mutu($1)`, [sejak]);
  harus(baru.length === 1 && baru[0].foto && baru[0].ciri.includes('tanpa tangkai'), 'perubahan terunduh, foto tetap');
  sama(await galat(sebagai(P.ktx, `select api_v1.simpan_panduan_mutu('cengkeh', 'A', 'ubah sendiri', null, 'coba ubah')`)), 'izin_ditolak:harga.kelola');
});
const K = pengguna.keuangan;
// Cermin feeTransaksi() di packages/nr_core (BigInt supaya pembulatan identik).
const feeTransaksiJs = (total, tercatat, timbang, bp) => {
  const d = BigInt(Math.min(tercatat, timbang)), c = BigInt(tercatat);
  const pembilang = BigInt(total) * BigInt(bp) * d, penyebut = c * 10000n;
  return Number((pembilang * 2n + penyebut) / (penyebut * 2n));
};
const statusBayar = async (id) => (await su(`select inti.label_bayar(total, terbayar, dijadwalkan) l, total::int, terbayar::int
                                              from inti.status_bayar where transaksi_id = $1`, [id]))[0];
await uji('11a bayar transfer: jadwal per petani, ekspor (rekening lengkap, diaudit), impor mutasi cocok/tidak cocok', async () => {
  // Yosef punya rekening (9j). Dua transaksi baru Yosef -> satu pembayaran.
  const t1 = itemTransaksi(petaniIds.yosef, 10000), t2 = itemTransaksi(petaniIds.yosef, 5000, 'B');
  sama((await kirim(P.ktx, t1, t2)).map((x) => x.hasil), ['diterima', 'diterima']);
  const tagihan = await sebagai(K.ktx, `select * from api_v1.daftar_tagihan(null)`);
  const a = tagihan.find((x) => x.transaksi_id === t1.isi.id);
  harus(a && a.rekening_ada && Number(a.sisa) === t1.isi.total, JSON.stringify(a));
  sama((await statusBayar(t1.isi.id)).l, 'belum');
  // Petani tanpa rekening tidak bisa ditransfer.
  const pt = await daftarPetani(P.ktx, 'Tanpa Rekening');
  const t3 = itemTransaksi(pt.id, 2000);
  await satu(P.ktx, t3);
  sama(await galat(sebagai(K.ktx, `select api_v1.jadwalkan_bayar($1::uuid[], 'transfer')`, [[t3.isi.id]])), 'rekening_kosong');
  const [{ j }] = await sebagai(K.ktx, `select api_v1.jadwalkan_bayar($1::uuid[], 'transfer', current_date, 'bayar mingguan') j`, [[t1.isi.id, t2.isi.id]]);
  sama(j.length, 1, 'satu pembayaran per petani:');
  sama(Number(j[0].jumlah), t1.isi.total + t2.isi.total);
  harus(/^NR[A-Z2-9]{6}$/.test(j[0].kode), j[0].kode);
  sama((await statusBayar(t1.isi.id)).l, 'dijadwalkan');
  sama(await galat(sebagai(K.ktx, `select api_v1.jadwalkan_bayar($1::uuid[], 'transfer')`, [[t1.isi.id]])), 'input_tidak_valid:tagihan', 'tidak dobel:');
  harus(!(await sebagai(K.ktx, `select * from api_v1.daftar_tagihan(null)`)).some((x) => x.transaksi_id === t1.isi.id), 'hilang dari tagihan');
  // Koreksi saat sudah terjadwal: batalkan jadwal dulu.
  const kid = randomUUID();
  await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: kid, transaksi_id: t1.isi.id, jenis: 'kelas', nilai_baru: { kelas: 'B' },
                                                     keterangan: 'kelas salah pilih' } });
  sama(await galat(sebagai(admin, `select api_v1.putuskan_koreksi($1, true, 'sesuai bukti')`, [kid])), 'bayar_terjadwal');
  await sebagai(admin, `select api_v1.putuskan_koreksi($1, false, 'nanti saja')`, [kid]);

  // Ekspor: hanya keuangan, nomor rekening lengkap, tercatat di audit.
  const ek = await sebagai(K.ktx, `select * from api_v1.ekspor_daftar_bayar()`);
  const baris = ek.find((x) => x.kode === j[0].kode);
  harus(baris && baris.nomor_rekening === '123401000123' && baris.bank, JSON.stringify(baris));
  harus((await su(`select 1 from inti.audit where aksi = 'ekspor_daftar_bayar'`)).length === 1, 'ekspor diaudit');
  // Jadwal kedua (dibatalkan) & ketiga untuk uji jumlah beda.
  const t4 = itemTransaksi(petaniIds.yosef, 3000);
  await satu(P.ktx, t4);
  const [{ j2 }] = await sebagai(K.ktx, `select api_v1.jadwalkan_bayar($1::uuid[], 'transfer') j2`, [[t4.isi.id]]);
  const mutasi = [
    { tanggal: '2026-12-16', jumlah: -(t1.isi.total + t2.isi.total), keterangan: `TRSF ${j[0].kode.toLowerCase()} YOSEF`, rujukan: 'BCA001' },
    { tanggal: '2026-12-16', jumlah: 999, keterangan: `TRSF ${j2[0].kode}`, rujukan: 'BCA002' },
    { tanggal: '2026-12-16', jumlah: 5000, keterangan: 'BIAYA ADM', rujukan: '' },
    { tanggal: 'kemarin', jumlah: 1 },
  ];
  const [{ h }] = await sebagai(K.ktx, `select api_v1.impor_mutasi_bank($1::jsonb) h`, [JSON.stringify(mutasi)]);
  sama(h.map((x) => x.hasil), ['cocok', 'jumlah_beda', 'kode_tidak_ditemukan', 'baris_tidak_valid']);
  sama((await statusBayar(t1.isi.id)).l, 'dibayar');
  sama((await statusBayar(t4.isi.id)).l, 'dijadwalkan', 'jumlah beda tidak melunasi:');
  const [{ h2 }] = await sebagai(K.ktx, `select api_v1.impor_mutasi_bank($1::jsonb) h2`, [JSON.stringify(mutasi.slice(0, 1))]);
  sama(h2[0].hasil, 'sudah_diimpor', 'impor ulang berkas sama:');
  await sebagai(K.ktx, `select api_v1.batalkan_bayar($1, 'jumlah salah ketik')`, [j2[0].id]);
  sama((await statusBayar(t4.isi.id)).l, 'belum', 'batal -> kembali jadi tagihan:');
  sama(await galat(sebagai(P.ktx, `select * from api_v1.daftar_tagihan(null)`)), 'izin_ditolak:bayar.kelola');
  sama(await galat(sebagai(admin, `select * from api_v1.ekspor_daftar_bayar()`)), 'izin_ditolak:bayar.kelola', 'admin tidak ekspor rekening:');

  // Pengumpul melihat status bayar transaksinya.
  const [{ d }] = await sebagai(P.ktx, `select api_v1.tarik_data() d`);
  sama(d.status_bayar.find((x) => x.transaksi_id === t1.isi.id).status, 'dibayar');
  sama(d.status_bayar.find((x) => x.transaksi_id === t4.isi.id).status, 'belum');
  const [{ r }] = await sebagai(K.ktx, `select api_v1.ringkasan_bayar(30) r`);
  harus(r.rata_hari_bayar !== null && Number(r.dibayar_jumlah) >= t1.isi.total, JSON.stringify(r));
  petaniIds.trxDibayar = t1.isi.id;
});
await uji('11b koreksi transaksi yang sudah dibayar: admin lalu keuangan; selisih jadi tagihan', async () => {
  const id = petaniIds.trxDibayar;
  const awal = await statusBayar(id);
  const kid = randomUUID();
  sama((await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: kid, transaksi_id: id, jenis: 'berat', nilai_baru: { berat_gram: 11000 },
                                                           keterangan: 'timbangan kurang', foto_base64: Buffer.from([0xff, 0xd8, 0xff, 1]).toString('base64') } })).hasil,
       'diterima');
  await sebagai(admin, `select api_v1.putuskan_koreksi($1, true, 'sesuai foto')`, [kid]);
  sama((await su(`select status from inti.koreksi where id = $1`, [kid]))[0].status, 'menunggu_keuangan');
  sama((await statusBayar(id)).total, awal.total, 'belum berlaku sebelum keuangan setuju:');
  const daftar = await sebagai(K.ktx, `select * from api_v1.daftar_koreksi_dibayar()`);
  harus(daftar.some((x) => x.id === kid && Number(x.terbayar) === awal.terbayar), 'keuangan melihat koreksi yang menunggu');
  const [{ f }] = await sebagai(K.ktx, `select api_v1.foto_bukti_koreksi_dibayar($1) f`, [kid]);
  harus(f && !/\s/.test(f), 'keuangan bisa melihat foto bukti');
  sama(await galat(sebagai(admin, `select api_v1.putuskan_koreksi_dibayar($1, true, 'sesuai foto')`, [kid])), 'izin_ditolak:koreksi.setujui_dibayar');
  await sebagai(K.ktx, `select api_v1.putuskan_koreksi_dibayar($1, true, 'selisih dibayar minggu depan')`, [kid]);
  const akhir = await statusBayar(id);
  sama(akhir.l, 'sebagian');
  harus(akhir.total > awal.total, 'nilai berlaku naik');
  const tg = (await sebagai(K.ktx, `select * from api_v1.daftar_tagihan(null)`)).find((x) => x.transaksi_id === id);
  sama(Number(tg.sisa), akhir.total - akhir.terbayar, 'sisa ditagihkan:');
  // Koreksi turun setelah lunas -> lebih bayar tampil di rekonsiliasi.
  const [{ j }] = await sebagai(K.ktx, `select api_v1.jadwalkan_bayar($1::uuid[], 'transfer') j`, [[id]]);
  await sebagai(K.ktx, `select api_v1.tandai_dibayar($1, 'BCA-778', 'transfer manual')`, [j[0].id]);
  sama((await statusBayar(id)).l, 'dibayar');
  const k2 = randomUUID();
  await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: k2, transaksi_id: id, jenis: 'kelas', nilai_baru: { kelas: 'C' }, keterangan: 'ternyata basah' } });
  await sebagai(admin, `select api_v1.putuskan_koreksi($1, true, 'cek ulang')`, [k2]);
  await sebagai(K.ktx, `select api_v1.putuskan_koreksi_dibayar($1, true, 'potong di bayaran berikutnya')`, [k2]);
  sama((await statusBayar(id)).l, 'lebih_bayar');
  const [{ r }] = await sebagai(K.ktx, `select api_v1.ringkasan_bayar(30) r`);
  harus(r.lebih_bayar.some((x) => x.transaksi_id === id && Number(x.selisih) > 0), 'lebih bayar terlihat');
});
await uji('11c bayar tunai lewat pengumpul: konfirmasi serah terima dari HP (antrean, idempoten)', async () => {
  const t = itemTransaksi(petaniIds.yosef, 4000);
  await satu(P.ktx, t);
  const [{ j }] = await sebagai(K.ktx, `select api_v1.jadwalkan_bayar($1::uuid[], 'tunai') j`, [[t.isi.id]]);
  sama(await galat(sebagai(K.ktx, `select api_v1.tandai_dibayar($1, 'TUNAI', 'diserahkan')`, [j[0].id])), 'input_tidak_valid:cara',
       'tunai hanya dilunasi pengumpul:');
  const [{ d }] = await sebagai(P.ktx, `select api_v1.tarik_data() d`);
  const tun = d.bayar_tunai.find((x) => x.id === j[0].id);
  harus(tun && tun.status === 'dijadwalkan' && tun.struk.includes(t.isi.kode_struk), JSON.stringify(tun));
  const p2 = await buatPenggunaWilayah('pengumpul', 2);
  sama((await satu(p2.ktx, { jenis: 'serah_tunai', isi: { bayar_id: j[0].id } })).galat, 'input_tidak_valid:bayar', 'pengumpul lain:');
  sama((await satu(G.ktx, { jenis: 'serah_tunai', isi: { bayar_id: j[0].id } })).galat, 'izin_ditolak:bayar.serah_tunai');
  const idk = randomUUID();
  sama((await satu(P.ktx, { id_klien: idk, jenis: 'serah_tunai', isi: { bayar_id: j[0].id } })).hasil, 'diterima');
  const ulang = await satu(P.ktx, { id_klien: idk, jenis: 'serah_tunai', isi: { bayar_id: j[0].id } });
  harus(ulang.hasil === 'diterima' && ulang.ulang, 'kirim ulang = hasil lama');
  sama((await statusBayar(t.isi.id)).l, 'dibayar');
  sama((await su(`select sumber_lunas from inti.bayar where id = $1`, [j[0].id]))[0].sumber_lunas, 'hp');
});
await uji('11d fee pengumpul: dari berat diterima gudang; ditahan bila selisih > ambang; menyusul; dibayar sekali', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Fee');
  const a = itemTransaksi(pt.id, 10000), b = itemTransaksi(pt.id, 8000), c = itemTransaksi(pt.id, 6000);
  await kirim(P.ktx, a, b, c);
  // a diterima pas; b selisih 5% (ditahan); c belum sampai gudang.
  const ra = await satu(G.ktx, { jenis: 'penerimaan', isi: { id: randomUUID(), pengumpul_id: P.pengguna_id, komoditas: 'cengkeh', kelas: 'A',
                                                             transaksi_ids: [a.isi.id], berat_timbang_gram: 9900 } });
  const idB = randomUUID();
  await satu(G.ktx, { jenis: 'penerimaan', isi: { id: idB, pengumpul_id: P.pengguna_id, komoditas: 'cengkeh', kelas: 'A',
                                                  transaksi_ids: [b.isi.id], berat_timbang_gram: 7600 } });
  harus(ra.hasil === 'diterima', JSON.stringify(ra));
  const rinci = await sebagai(K.ktx, `select * from api_v1.rinci_fee($1)`, [P.pengguna_id]);
  const fa = rinci.find((x) => x.transaksi_id === a.isi.id), fb = rinci.find((x) => x.transaksi_id === b.isi.id);
  const fc = rinci.find((x) => x.transaksi_id === c.isi.id);
  sama([fa.status, fb.status, fc.status], ['siap', 'ditahan', 'menyusul']);
  // 0,5% × total × 9,9/10 (dibulatkan ke rupiah terdekat).
  const [{ bp }] = await su(`select nilai::int bp from inti.parameter where kunci = 'fee_basis_poin'`);
  sama(Number(fa.fee), Math.round(a.isi.total * bp * 9900 / (10000 * 10000)), 'rumus fee:');
  sama(Number(fa.fee), feeTransaksiJs(a.isi.total, 10000, 9900, bp), 'sama dengan rumus Dart (pembulatan):');
  const [{ x }] = await sebagai(K.ktx, `select api_v1.bayar_fee($1, 'TRF-FEE-1', 'fee minggu 51') x`, [P.pengguna_id]);
  harus(Number(x.jumlah) >= Number(fa.fee), JSON.stringify(x));
  sama(await galat(sebagai(K.ktx, `select api_v1.bayar_fee($1, 'TRF-FEE-2', 'dobel')`, [P.pengguna_id])), 'input_tidak_valid:fee_kosong');
  await sebagai(K.ktx, `select api_v1.lepas_tahan_fee($1, 'sudah dicek: karung bocor')`, [idB]);
  sama((await sebagai(K.ktx, `select * from api_v1.rinci_fee($1)`, [P.pengguna_id])).find((x) => x.transaksi_id === b.isi.id).status, 'siap');
  const [{ d }] = await sebagai(P.ktx, `select api_v1.tarik_data() d`);
  sama(d.fee.rinci.find((x) => x.transaksi_id === a.isi.id).status, 'dibayar');
  harus(d.fee.dibayar.length >= 1 && d.fee.basis_poin === bp && Number(d.fee.menyusul_perkiraan) > 0, JSON.stringify(d.fee).slice(0, 200));
  sama(await galat(sebagai(P.ktx, `select * from api_v1.daftar_fee()`)), 'izin_ditolak:fee.kelola');
  const [{ dg }] = await sebagai(G.ktx, `select api_v1.tarik_data() dg`);
  harus(!('fee' in dg) && dg.bayar_tunai.length === 0, 'gudang tidak menerima fee');
  const k = await sebagai(K.ktx, `select aksi from api_v1.baca_audit(500, null)`);
  harus(k.some((r) => r.aksi === 'bayar_fee') && k.some((r) => r.aksi === 'impor_mutasi_bank'), 'keuangan melihat audit bayar & fee');
});
await uji('12a slip WhatsApp tercatat (F10): kirim ulang dihitung sekali, koreksi, milik pengumpul lain ditolak; ukuran ≥95%', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Slip', 'Hila', { no_hp: '+6281299990001' });
  harus(pt.r.hasil === 'diterima', JSON.stringify(pt.r));
  const [{ r0 }] = await sebagai(admin, `select api_v1.ringkasan_slip(30) r0`);
  const a = itemTransaksi(pt.id, 5000), b = itemTransaksi(pt.id, 4000);
  const ka = await kirim(P.ktx, a, b);
  harus(ka.every((x) => x.hasil === 'diterima'), JSON.stringify(ka));
  const s1 = await satu(P.ktx, { jenis: 'slip', isi: { jenis: 'transaksi', transaksi_id: a.isi.id } });
  sama(s1.hasil, 'diterima', JSON.stringify(s1));
  await satu(P.ktx, { jenis: 'slip', isi: { jenis: 'transaksi', transaksi_id: a.isi.id } }); // kirim ulang
  const [{ r1 }] = await sebagai(admin, `select api_v1.ringkasan_slip(30) r1`);
  sama(Number(r1.transaksi) - Number(r0.transaksi), 2, 'transaksi baru:');
  sama(Number(r1.terkirim) - Number(r0.terkirim), 1, 'kirim ulang tidak dihitung dua kali:');
  harus(r1.per_pengumpul.some((x) => Number(x.terkirim) >= 1), JSON.stringify(r1.per_pengumpul));
  // Pengumpul lain tidak bisa mencatat slip transaksi orang lain; gudang tidak berizin.
  const p2 = await buatPenggunaWilayah('pengumpul', 1);
  sama((await satu(p2.ktx, { jenis: 'slip', isi: { jenis: 'transaksi', transaksi_id: b.isi.id } })).galat, 'input_tidak_valid:slip');
  sama((await satu(G.ktx, { jenis: 'slip', isi: { jenis: 'transaksi', transaksi_id: b.isi.id } })).galat, 'izin_ditolak:transaksi.catat');
  sama((await satu(P.ktx, { jenis: 'slip', isi: { jenis: 'apa' } })).galat, 'input_tidak_valid:jenis_slip');
  // Slip koreksi hanya untuk koreksi yang sudah disetujui.
  const kid = randomUUID();
  await satu(P.ktx, { jenis: 'koreksi_ajukan', isi: { id: kid, transaksi_id: b.isi.id, jenis: 'kelas', nilai_baru: { kelas: 'B', alasan_mutu: ['kadar_air'] },
                                                      keterangan: 'salah pilih kelas mutu' } });
  sama((await satu(P.ktx, { jenis: 'slip', isi: { jenis: 'koreksi', koreksi_id: kid } })).galat, 'input_tidak_valid:slip');
  await sebagai(admin, `select api_v1.putuskan_koreksi($1, true, 'sesuai foto karung')`, [kid]);
  sama((await satu(P.ktx, { jenis: 'slip', isi: { jenis: 'koreksi', koreksi_id: kid } })).hasil, 'diterima');
  const [{ d }] = await sebagai(P.ktx, `select api_v1.tarik_data() d`);
  harus(d.slip.some((x) => x.jenis === 'transaksi' && x.transaksi_id === a.isi.id && Number(x.kali) === 2), JSON.stringify(d.slip).slice(0, 300));
  harus(d.slip.some((x) => x.jenis === 'koreksi' && x.koreksi_id === kid), 'slip koreksi tercatat');
  const [{ dg }] = await sebagai(G.ktx, `select api_v1.tarik_data() dg`);
  sama(dg.slip.length + dg.ringkasan_bulanan.length, 0, 'gudang tanpa slip:');
  harus(await galat(su(`update inti.slip set saluran = 'sms'`)), 'slip append-only');
});
await uji('12b ringkasan bulanan (P12): petani binaan dengan transaksi bulan lalu; hanya bulan yang sudah lewat', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Bulanan', 'Hila', { no_hp: '+6281299990002' });
  const a = itemTransaksi(pt.id, 10000), b = itemTransaksi(pt.id, 2000, 'B');
  await kirim(P.ktx, a, b);
  // Geser ke bulan lalu (WIT) langsung di basis data uji.
  await su(`set session_replication_role = replica`);
  await su(`update inti.transaksi set waktu_perangkat = date_trunc('month', now() at time zone 'Asia/Jayapura') at time zone 'Asia/Jayapura' - interval '5 days'
             where id in ('${a.isi.id}', '${b.isi.id}')`);
  await su(`set session_replication_role = origin`);
  const [{ d }] = await sebagai(P.ktx, `select api_v1.tarik_data() d`);
  const r = d.ringkasan_bulanan.find((x) => x.petani_id === pt.id);
  harus(r, JSON.stringify(d.ringkasan_bulanan).slice(0, 300));
  sama([Number(r.transaksi), Number(r.berat_gram), Number(r.total), Number(r.terbayar)], [2, 12000, a.isi.total + b.isi.total, 0]);
  sama(r.no_hp, '+6281299990002');
  const [{ bl }] = await su(`select (date_trunc('month', now() at time zone 'Asia/Jayapura') - interval '1 month')::date::text bl`);
  sama(r.bulan, bl);
  sama((await satu(P.ktx, { jenis: 'slip', isi: { jenis: 'ringkasan', petani_id: pt.id, bulan: bl } })).hasil, 'diterima');
  const [{ ini }] = await su(`select date_trunc('month', now() at time zone 'Asia/Jayapura')::date::text ini`);
  sama((await satu(P.ktx, { jenis: 'slip', isi: { jenis: 'ringkasan', petani_id: pt.id, bulan: ini } })).galat, 'input_tidak_valid:bulan');
  const p2 = await buatPenggunaWilayah('pengumpul', 1);
  sama((await satu(p2.ktx, { jenis: 'slip', isi: { jenis: 'ringkasan', petani_id: pt.id, bulan: bl } })).galat, 'input_tidak_valid:slip');
  const [{ x }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.ringkasan_slip(30) x`);
  harus(Number(x.ringkasan_petani) >= 1 && Number(x.ringkasan_terkirim) >= 1, JSON.stringify(x).slice(0, 300));
  sama(await galat(sebagai(P.ktx, `select api_v1.ringkasan_slip(30)`)), 'izin_ditolak:dasbor.baca');
});
const FOTO = Buffer.from('foto nota kertas uji').toString('base64');
function itemNota(pengumpul, petani, berat, extra = {}) {
  return { jenis: 'nota_kertas', isi: { id: randomUUID(), kode_struk: kodeStruk(), pengumpul_id: pengumpul, petani_id: petani,
           komoditas: 'cengkeh', kelas: 'B', berat_gram: berat, no_nota: `N-${Math.floor(Math.random() * 1e6)}`,
           tanggal_nota: null, foto_base64: FOTO, ...extra } };
}
await uji('14a nota kertas (P11): gudang input, harga tanggal nota, sumber kertas, nota ganda ditolak, foto wajib, batas tanggal akhir', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Nota', 'Hila');
  const [{ tgl }] = await su(`select (inti.tanggal_lokal(now(), 1::smallint) - 5)::text tgl`);
  const [{ hk }] = await su(`select (inti.harga_pada('cengkeh', 1::smallint, $1::date)).harga_b::int hk`, [tgl]);
  const n1 = itemNota(P.pengguna_id, pt.id, 20000, { tanggal_nota: tgl, no_nota: 'a-0012' });
  const r1 = await satu(G.ktx, n1);
  sama(r1.hasil, 'diterima', JSON.stringify(r1));
  sama([r1.data.harga_per_kg, r1.data.total], [hk, totalDari(20000, hk)]);
  const [t] = await su(`select sumber, no_nota, tanda, (waktu_perangkat at time zone 'Asia/Jayapura')::date::text d, pengumpul_id
                          from inti.transaksi where id = $1`, [n1.isi.id]);
  sama([t.sumber, t.no_nota, t.tanda, t.d, t.pengumpul_id], ['kertas', 'A-0012', ['nota_kertas'], tgl, P.pengguna_id]);
  // Nomor nota sama per pengumpul (huruf kecil/besar sama) ditolak; pengumpul lain boleh nomor sama.
  sama((await satu(G.ktx, itemNota(P.pengguna_id, pt.id, 1000, { tanggal_nota: tgl, no_nota: 'A-0012' }))).galat, 'nota_ganda');
  const p2 = await buatPengguna('pengumpul');
  sama((await satu(G.ktx, itemNota(p2.pengguna_id, pt.id, 1000, { tanggal_nota: tgl, no_nota: 'A-0012' }))).hasil, 'diterima');
  // Nota yang sudah tercatat lewat aplikasi (uji paralel) tidak bisa diinput ulang sebagai kertas.
  const app = itemTransaksi(pt.id, 3000, 'A', { no_nota: 'B-77' });
  sama((await satu(P.ktx, app)).hasil, 'diterima');
  sama((await satu(G.ktx, itemNota(P.pengguna_id, pt.id, 3000, { tanggal_nota: tgl, no_nota: 'b-77' }))).galat, 'nota_ganda');
  // Validasi: foto wajib, tanggal tidak di masa depan / > 90 hari, pengumpul harus pengumpul wilayah ini.
  sama((await satu(G.ktx, itemNota(P.pengguna_id, pt.id, 1000, { tanggal_nota: tgl, foto_base64: '' }))).galat, 'input_tidak_valid:foto');
  const [{ besok, lama }] = await su(`select (current_date + 2)::text besok, (current_date - 120)::text lama`);
  sama((await satu(G.ktx, itemNota(P.pengguna_id, pt.id, 1000, { tanggal_nota: besok }))).galat, 'input_tidak_valid:tanggal_nota');
  sama((await satu(G.ktx, itemNota(P.pengguna_id, pt.id, 1000, { tanggal_nota: lama }))).galat, 'input_tidak_valid:tanggal_nota');
  sama((await satu(G.ktx, itemNota(G.pengguna_id, pt.id, 1000, { tanggal_nota: tgl }))).galat, 'input_tidak_valid:pengumpul');
  const pw2 = await buatPenggunaWilayah('pengumpul', 2);
  sama((await satu(G.ktx, itemNota(pw2.pengguna_id, pt.id, 1000, { tanggal_nota: tgl }))).galat, 'input_tidak_valid:pengumpul');
  // Pengumpul tidak berhak menginput nota kertas.
  sama((await satu(P.ktx, itemNota(P.pengguna_id, pt.id, 1000, { tanggal_nota: tgl }))).galat, 'izin_ditolak:nota_kertas.input');
  // Lewat tanggal akhir: wajib nomor pengecualian.
  await su(`update inti.parameter set nilai = (current_date - 1)::text where kunci = 'akhir_nota_kertas'`);
  sama((await satu(G.ktx, itemNota(P.pengguna_id, pt.id, 1000, { tanggal_nota: tgl }))).galat, 'nota_kertas_ditutup');
  const nk = itemNota(P.pengguna_id, pt.id, 1000, { tanggal_nota: tgl, pengecualian: 'PK-03/2027' });
  sama((await satu(G.ktx, nk)).hasil, 'diterima');
  sama((await su(`select tanda from inti.transaksi where id = $1`, [nk.isi.id]))[0].tanda, ['nota_kertas', 'pengecualian']);
  await su(`update inti.parameter set nilai = '2027-11-17' where kunci = 'akhir_nota_kertas'`);
  // HP gudang menerima daftar pengumpul, nota, dan nomor yang sudah dipakai; foto dilihat web.
  const [{ d }] = await sebagai(G.ktx, `select api_v1.tarik_data() d`);
  harus(d.pengumpul_wilayah.some((x) => x.id === P.pengguna_id) && !d.pengumpul_wilayah.some((x) => x.id === pw2.pengguna_id), 'pengumpul wilayah');
  harus(d.nota_kertas.some((x) => x.id === n1.isi.id && x.no_nota === 'A-0012' && x.tanggal_nota === tgl), 'nota terbaru');
  harus(d.nota_dipakai.some((x) => x[0] === P.pengguna_id && x[1] === 'B-77'), 'nomor terpakai');
  harus(d.transaksi.some((x) => x.id === n1.isi.id), 'nota kertas ikut antrean timbang ulang gudang');
  const [{ f }] = await sebagai(admin, `select api_v1.foto_nota($1) f`, [n1.isi.id]);
  sama(f, FOTO);
  const [{ pp }] = await sebagai(P.ktx, `select api_v1.tarik_data() pp`);
  sama([pp.pengumpul_wilayah, pp.perlu_cocok], [[], []], 'pengumpul tidak menerima data nota gudang:');
  harus(pp.transaksi.some((x) => x.id === n1.isi.id), 'pengumpul melihat transaksi kertas atas namanya');
  harus((await galat(su(`delete from inti.nota_kertas where transaksi_id = $1`, [n1.isi.id])))?.includes('append-only'), 'append-only');
  const au = await sebagai(K.ktx, `select aksi from api_v1.baca_audit(100, null)`);
  harus(au.some((x) => x.aksi === 'input_nota_kertas'), 'keuangan melihat audit input nota');
});
await uji('14b uji paralel: gudang mencocokkan transaksi aplikasi bernomor nota; dasbor memisahkan aplikasi vs kertas', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Paralel', 'Hila');
  const a = itemTransaksi(pt.id, 4000, 'A', { no_nota: 'C-1' }), b = itemTransaksi(pt.id, 5000, 'A', { no_nota: 'C-2' });
  await kirim(P.ktx, a, b);
  const [{ d }] = await sebagai(G.ktx, `select api_v1.tarik_data() d`);
  harus(d.perlu_cocok.some((x) => x.id === a.isi.id && x.no_nota === 'C-1'), 'perlu dicocokkan');
  const h = await kirim(G.ktx, { jenis: 'cocok_nota', isi: { transaksi_id: a.isi.id, cocok: true } },
                        { jenis: 'cocok_nota', isi: { transaksi_id: b.isi.id, cocok: false } },
                        { jenis: 'cocok_nota', isi: { transaksi_id: b.isi.id, cocok: false, catatan: 'nota 5,5 kg' } });
  sama(h.map((x) => x.galat ?? x.hasil), ['diterima', 'input_tidak_valid:catatan', 'diterima']);
  const [{ d2 }] = await sebagai(G.ktx, `select api_v1.tarik_data() d2`);
  harus(!d2.perlu_cocok.some((x) => x.id === a.isi.id || x.id === b.isi.id), 'sudah dicocokkan hilang dari daftar');
  const [{ r }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.ringkasan_nota(30) r`);
  const kertas = r.per_sumber.find((x) => x.sumber === 'kertas'), apl = r.per_sumber.find((x) => x.sumber === 'aplikasi');
  harus(kertas && kertas.transaksi >= 3 && apl && apl.transaksi > kertas.transaksi, JSON.stringify(r.per_sumber));
  sama([r.dicocokkan, r.cocok, Number(r.persen_cocok), r.akhir_nota_kertas, r.pengecualian], [2, 1, 50, '2027-11-17', 1]);
  harus(r.tidak_cocok.some((x) => x.no_nota === 'C-2' && x.catatan === 'nota 5,5 kg'), 'daftar tidak cocok');
  // Slip & ringkasan bulanan tetap hanya menghitung transaksi aplikasi.
  sama((await su(`select count(*)::int n from inti.transaksi where sumber = 'kertas'`))[0].n >= 3, true);
});
await uji('14c parameter tanggal: akhir_nota_kertas hanya menerima tanggal sah', async () => {
  sama(await galat(sebagai(admin, `select api_v1.ubah_parameter('akhir_nota_kertas', '2027-02-30', 'tanggal salah')`)), 'input_tidak_valid:nilai');
  await sebagai(admin, `select api_v1.ubah_parameter('akhir_nota_kertas', '2027-12-01', 'diundur board')`);
  sama((await su(`select nilai from inti.parameter where kunci = 'akhir_nota_kertas'`))[0].nilai, '2027-12-01');
  await sebagai(admin, `select api_v1.ubah_parameter('akhir_nota_kertas', '2027-11-17', 'kembali usulan')`);
});
await uji('15 ekspor CSV (P17): hanya peran berhak per daftar, setiap unduhan tercatat di audit bidangnya', async () => {
  const K = pengguna.keuangan.ktx, PD = pengguna.pendamping.ktx, PU = pengguna.pengurus.ktx;
  // Keuangan: transaksi, pembayaran, fee, aduan (jenis bayar) boleh; petani lengkap & pengguna tidak.
  for (const d of ['transaksi', 'tagihan', 'pembayaran', 'fee', 'aduan', 'stok', 'audit']) await sebagai(K, `select api_v1.catat_ekspor($1, 7)`, [d]);
  sama(await galat(sebagai(K, `select api_v1.catat_ekspor('petani', 1)`)), 'izin_ditolak:petani.baca_semua');
  sama(await galat(sebagai(K, `select api_v1.catat_ekspor('pengguna', 1)`)), 'izin_ditolak:pengguna.kelola');
  // Pendamping: aduan boleh (aduan.kelola), transaksi tidak.
  await sebagai(PD, `select api_v1.catat_ekspor('aduan', 3)`);
  sama(await galat(sebagai(PD, `select api_v1.catat_ekspor('transaksi', 3)`)), 'izin_ditolak:transaksi.baca_semua');
  sama(await galat(sebagai(PU, `select api_v1.catat_ekspor('pembayaran', 3)`)), 'izin_ditolak:bayar.kelola');
  await sebagai(admin, `select api_v1.catat_ekspor('petani', 12)`);
  await sebagai(admin, `select api_v1.catat_ekspor('monitor_sinkron', 4)`);
  // Pengumpul tidak berhak atas daftar transaksi semua.
  sama(await galat(sebagai(P.ktx, `select api_v1.catat_ekspor('transaksi', 1)`)), 'izin_ditolak:transaksi.baca_semua');
  sama(await galat(sebagai(admin, `select api_v1.catat_ekspor('rahasia', 1)`)), 'input_tidak_valid:daftar');
  sama(await galat(sebagai(admin, `select api_v1.catat_ekspor('petani', -1)`)), 'input_tidak_valid:baris');
  // Tercatat: pelaku, izin yang dipakai, objek bidang, jumlah baris.
  const r = await su(`select a.objek, a.objek_id, a.izin, a.sesudah from inti.audit a join inti.pengguna g on g.id = a.pelaku
                       where a.aksi = 'ekspor_csv' and g.id = $1 order by a.id`, [pengguna.keuangan.pengguna_id]);
  sama(r.map((x) => `${x.objek}/${x.objek_id}/${x.izin}/${x.sesudah.baris}`), [
    'transaksi/transaksi/transaksi.baca_semua/7', 'pembayaran/tagihan/bayar.kelola/7', 'pembayaran/pembayaran/bayar.kelola/7',
    'fee/fee/fee.kelola/7', 'aduan/aduan/aduan.baca_bayar/7', 'mutasi_stok/stok/stok.baca/7', 'audit/audit/audit.baca/7']);
  sama((await su(`select a.izin from inti.audit a where a.aksi = 'ekspor_csv' and a.pelaku = $1`, [pengguna.pendamping.pengguna_id]))[0].izin, 'aduan.kelola');
  // Audit per bidang: keuangan melihat ekspor transaksi, tidak melihat ekspor petani admin; pengurus melihat ekspor perangkat.
  const k = await sebagai(K, `select objek, objek_id from api_v1.baca_audit(500, null) where aksi = 'ekspor_csv'`);
  harus(k.some((x) => x.objek === 'transaksi') && !k.some((x) => x.objek === 'petani'), JSON.stringify(k));
  const pu = await sebagai(PU, `select objek, objek_id from api_v1.baca_audit(500, null) where aksi = 'ekspor_csv'`);
  harus(pu.some((x) => x.objek_id === 'monitor_sinkron') && !pu.some((x) => x.objek === 'transaksi'), JSON.stringify(pu));
});
await uji('16a tarik persetujuan (N9): pendamping per wilayah, kontak & rekening hilang, arsip, audit tanpa salinan data', async () => {
  const PD = pengguna.pendamping.ktx;
  const pt = await daftarPetani(P.ktx, 'Petani Tarik', 'Hila', { no_hp: '+6281299997777' });
  await kirim(P.ktx, itemTransaksi(pt.id, 4000));
  const [{ kode }] = await su(`select kode from inti.petani where id = $1`, [pt.id]);
  await su(`update inti.petani set rekening_bank = 'BRI', rekening_no = '0123456789', rekening_nama = 'Petani Tarik' where id = $1`, [pt.id]);
  const c = await sebagai(PD, `select * from api_v1.cari_petani_persetujuan($1)`, [kode.toLowerCase()]);
  sama([c.length, c[0]?.nama, c[0]?.ditarik_pada], [1, 'Petani Tarik', null]);
  harus(!JSON.stringify(c).includes('62812'), 'tanpa HP');
  // Pendamping wilayah lain tidak melihat / tidak bisa menarik.
  nomor++;
  const [{ r: pr }] = await sebagai(admin, `select api_v1.buat_pengguna($1, $2, $3, 2::smallint) r`, [`Pendamping w2 ${nomor}`, `0812000${String(nomor).padStart(5, '0')}`, ['pendamping']]);
  const kw = await terbitkan(pr.pengguna_id, 'web');
  const pdLain = ktxDari(await aktivasi(kw.kode_aktivasi, null));
  sama((await sebagai(pdLain, `select * from api_v1.cari_petani_persetujuan($1)`, [kode])).length, 0);
  sama(await galat(sebagai(pdLain, `select api_v1.tarik_persetujuan_petani($1, 'bukan wilayahnya')`, [pt.id])), 'input_tidak_valid:petani');
  sama(await galat(sebagai(PD, `select api_v1.tarik_persetujuan_petani($1, '')`, [pt.id])), 'alasan_wajib');
  await sebagai(PD, `select api_v1.tarik_persetujuan_petani($1, 'petani minta lewat pendamping')`, [pt.id]);
  const [p] = await su(`select status, no_hp, rekening_no, rekening_bank, ditarik_pada is not null d from inti.petani where id = $1`, [pt.id]);
  sama([p.status, p.no_hp, p.rekening_no, p.rekening_bank, p.d], ['arsip', null, null, null, true]);
  sama(await galat(sebagai(PD, `select api_v1.tarik_persetujuan_petani($1, 'tarik lagi')`, [pt.id])), 'persetujuan_sudah_ditarik');
  // Riwayat transaksi tetap.
  sama((await su(`select count(*)::int n from inti.transaksi where petani_id = $1`, [pt.id]))[0].n, 1);
  const [a] = await su(`select sebelum, sesudah, izin from inti.audit where aksi = 'tarik_persetujuan' and objek_id = $1`, [pt.id]);
  harus(!JSON.stringify(a).includes('0123456789') && !JSON.stringify(a).includes('6281299997777'), 'audit tanpa data pribadi');
  sama([a.sebelum.ada_hp, a.sebelum.ada_rekening, a.izin], [true, true, 'petani.tarik_persetujuan']);
  // Tidak bisa dibuka arsip oleh admin; pengumpul tidak bisa bertransaksi.
  sama(await galat(sebagai(admin, `select api_v1.buka_arsip_petani($1, 'coba buka')`, [pt.id])), 'persetujuan_ditarik');
  harus((await satu(P.ktx, itemTransaksi(pt.id, 1000))).hasil !== 'diterima', 'transaksi ke petani arsip ditolak');
  // Pendamping melihat jejaknya di audit.
  const ad = await sebagai(PD, `select aksi from api_v1.baca_audit(200, null) where aksi = 'tarik_persetujuan'`);
  harus(ad.length >= 1, 'pendamping melihat audit tarik persetujuan');
});
await uji('16b arsip, buka arsip, pulihkan gabung ≤ 30 hari; HP tersamar di daftar petani', async () => {
  const a1 = await daftarPetani(P.ktx, 'Petani Arsip', 'Hila', { no_hp: '+6281299991111' });
  await sebagai(admin, `select api_v1.arsipkan_petani($1, 'pindah ke luar pilot')`, [a1.id]);
  sama(await galat(sebagai(admin, `select api_v1.arsipkan_petani($1, 'arsip lagi')`, [a1.id])), 'input_tidak_valid:petani');
  await sebagai(admin, `select api_v1.buka_arsip_petani($1, 'kembali menjual')`, [a1.id]);
  sama((await su(`select status from inti.petani where id = $1`, [a1.id]))[0].status, 'aktif');
  const d = await sebagai(admin, `select no_hp from api_v1.daftar_petani('Petani Arsip', false)`);
  sama(d[0].no_hp, '+62812*****111');
  // Gabung lalu pulihkan.
  const u1 = await daftarPetani(P.ktx, 'Petani Utama G', 'Hila'), d1 = await daftarPetani(P.ktx, 'Petani Dup G', 'Hila');
  await sebagai(admin, `select api_v1.gabung_petani($1, $2, 'ganda')`, [u1.id, d1.id]);
  sama(await galat(sebagai(admin, `select api_v1.buka_arsip_petani($1, 'salah jalur')`, [d1.id])), 'pakai_pulihkan_gabung');
  const [{ s }] = await sebagai(admin, `select api_v1.status_petani($1) s`, [d1.id]);
  harus(s.digabung_pada && s.bisa_pulih_sampai && s.status === 'arsip', JSON.stringify(s));
  await sebagai(admin, `select api_v1.pulihkan_gabung_petani($1, 'ternyata orang berbeda')`, [d1.id]);
  sama((await su(`select status, digabung_ke from inti.petani where id = $1`, [d1.id]))[0], { status: 'aktif', digabung_ke: null });
  // Lewat 30 hari: ditolak.
  const u2 = await daftarPetani(P.ktx, 'Petani Utama H', 'Hila'), d2 = await daftarPetani(P.ktx, 'Petani Dup H', 'Hila');
  await sebagai(admin, `select api_v1.gabung_petani($1, $2, 'ganda')`, [u2.id, d2.id]);
  await su(`update inti.petani set digabung_pada = now() - interval '31 days' where id = $1`, [d2.id]);
  sama(await galat(sebagai(admin, `select api_v1.pulihkan_gabung_petani($1, 'terlambat')`, [d2.id])), 'lewat_30_hari');
});
await uji('16c retensi: kontak & rekening petani tanpa transaksi ≥ retensi_kontak_bulan disamarkan, beralasan, tercatat', async () => {
  const lama = await daftarPetani(P.ktx, 'Petani Lama Sekali', 'Hila', { no_hp: '+6281299992222' });
  const baru = await daftarPetani(P.ktx, 'Petani Baru Aktif', 'Hila', { no_hp: '+6281299993333' });
  await su(`update inti.petani set dibuat_pada = now() - interval '25 months' where id = $1`, [lama.id]);
  const [{ r }] = await sebagai(admin, `select api_v1.pratinjau_retensi() r`);
  harus(r.jumlah >= 1 && r.bulan === 24, JSON.stringify(r));
  sama(await galat(sebagai(admin, `select api_v1.jalankan_retensi('')`)), 'alasan_wajib');
  const [{ n }] = await sebagai(admin, `select api_v1.jalankan_retensi('retensi berkala') n`);
  harus(n >= 1, `n=${n}`);
  const rows = await su(`select id, no_hp, disamarkan_pada is not null s from inti.petani where id in ($1, $2) order by nama`, [lama.id, baru.id]);
  sama(rows.map((x) => [x.id === lama.id, x.no_hp, x.s]), [[false, '+6281299993333', false], [true, null, true]]);
  sama((await sebagai(admin, `select api_v1.pratinjau_retensi() r`))[0].r.jumlah, 0);
  harus((await su(`select 1 from inti.audit where aksi = 'retensi_kontak'`)).length === 1, 'tercatat');
});
await uji('16d perangkat cadangan 10%: inventaris, target dari HP aktif, label unik, tercatat (pengurus melihat)', async () => {
  const [{ v }] = await sebagai(admin, `select api_v1.simpan_perangkat_cadangan(null, 'CAD-01', 'Redmi 9A', 1::smallint, 'siap', null, 'pengadaan') v`);
  await sebagai(admin, `select api_v1.simpan_perangkat_cadangan(null, 'CAD-02', 'Redmi 9A', 2::smallint, 'rusak', 'layar retak', 'pengadaan')`);
  sama(await galat(sebagai(admin, `select api_v1.simpan_perangkat_cadangan(null, 'CAD-01', null, null, 'siap', null, 'ganda')`)), 'input_tidak_valid:label_ganda');
  sama(await galat(sebagai(admin, `select api_v1.simpan_perangkat_cadangan(null, 'CAD-03', null, null, 'entah', null, 'x status')`)), 'input_tidak_valid:status');
  await sebagai(admin, `select api_v1.simpan_perangkat_cadangan($1, 'CAD-01', 'Redmi 9A', 1::smallint, 'dipakai', 'ganti HP pengumpul', 'HP agen rusak')`, [v]);
  const [{ d }] = await sebagai(admin, `select api_v1.daftar_perangkat_cadangan() d`);
  const [{ aktif }] = await su(`select count(*)::int aktif from inti.perangkat where status = 'aktif'`);
  sama([d.perangkat_aktif, d.target, d.siap, d.daftar.length], [aktif, Math.ceil(aktif * 0.1), 0, 2]);
  const pu = await sebagai(pengguna.pengurus.ktx, `select aksi from api_v1.baca_audit(500, null) where aksi = 'simpan_perangkat_cadangan'`);
  sama(pu.length, 3);
});
await uji('16e cek grading (F7): mutu cek ulang kelas lewat antrean, kelas berlaku setelah koreksi, alasan wajib bila beda, ringkasan per pengumpul', async () => {
  const M = pengguna.mutu.ktx;
  const pt = await daftarPetani(P.ktx, 'Petani Grading', 'Hila');
  const t = [itemTransaksi(pt.id, 3000, 'A'), itemTransaksi(pt.id, 3000, 'B'), itemTransaksi(pt.id, 3000, 'A')];
  await kirim(P.ktx, ...t);
  const cek = (tr, kelas, alasan = []) => ({ jenis: 'cek_grading', isi: { id: randomUUID(), kode_struk: `NRS1:${tr.isi.kode_struk.toLowerCase()}`, kelas, alasan } });
  sama((await satu(M, cek(t[0], 'A'))).hasil, 'diterima');
  sama((await satu(M, cek(t[2], 'A', ['ukuran']))).galat, 'input_tidak_valid:alasan_mutu');
  sama((await satu(M, cek(t[1], 'C'))).galat, 'input_tidak_valid:alasan_mutu');
  sama((await satu(M, cek(t[1], 'C', ['kadar_air']))).hasil, 'diterima');
  sama((await satu(M, cek(t[0], 'A'))).galat, 'sudah_dicek');
  sama((await satu(M, { jenis: 'cek_grading', isi: { id: randomUUID(), kode_struk: 'ZZZZZZZZZZ', kelas: 'A' } })).galat, 'input_tidak_valid:kode_struk');
  // Pengumpul & gudang tidak berhak.
  sama((await satu(P.ktx, cek(t[2], 'A'))).galat, 'izin_ditolak:grading.cek');
  sama((await satu(G.ktx, cek(t[2], 'A'))).galat, 'izin_ditolak:grading.cek');
  const [{ d }] = await sebagai(M, `select api_v1.tarik_data() d`);
  sama(d.cek_grading.map((x) => [x.kelas_awal, x.kelas_cek, x.cocok]).sort(), [['A', 'A', true], ['B', 'C', false]]);
  const [{ dp }] = await sebagai(P.ktx, `select api_v1.tarik_data() dp`);
  sama(dp.cek_grading, []);
  const [{ r }] = await sebagai(pengguna.keuangan.ktx, `select api_v1.ringkasan_grading(30) r`);
  const [{ nm }] = await su(`select nama nm from inti.pengguna where id = $1`, [P.pengguna_id]);
  const pp = r.per_pengumpul.find((x) => x.pengumpul === nm);
  harus(pp && pp.dicek >= 2 && pp.perlu_pelatihan === (Number(pp.persen) < 90), JSON.stringify(r));
  // Append-only.
  harus((await galat(su(`delete from inti.cek_grading`))) !== null, 'tidak bisa dihapus');
});
await uji('17a batch (F11): hanya transaksi yang sudah diterima gudang, satu komoditas+kelas, tidak dobel, draf bisa diubah/batal', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Batch', 'Hila');
  const t = [itemTransaksi(pt.id, 4000, 'B'), itemTransaksi(pt.id, 6000, 'B'), itemTransaksi(pt.id, 5000, 'B'), itemTransaksi(pt.id, 3000, 'A')];
  await kirim(P.ktx, ...t);
  const ids = t.map((x) => x.isi.id);
  // Diterima gudang: tiga transaksi B, satu A; satu B belum diterima.
  sama((await satu(G.ktx, { jenis: 'penerimaan', isi: { id: randomUUID(), pengumpul_id: P.pengguna_id, komoditas: 'cengkeh', kelas: 'B',
                                                         transaksi_ids: [ids[0], ids[1]], berat_timbang_gram: 10000 } })).hasil, 'diterima');
  sama((await satu(G.ktx, { jenis: 'penerimaan', isi: { id: randomUUID(), pengumpul_id: P.pengguna_id, komoditas: 'cengkeh', kelas: 'A',
                                                         transaksi_ids: [ids[3]], berat_timbang_gram: 3000 } })).hasil, 'diterima');
  const [{ d }] = await sebagai(G.ktx, `select api_v1.tarik_data() d`);
  const siap = d.siap_batch.map((x) => x.id);
  harus(siap.includes(ids[0]) && siap.includes(ids[1]) && siap.includes(ids[3]) && !siap.includes(ids[2]), 'siap batch = sudah diterima');
  const kode = kodeStruk(), id = randomUUID();
  const simpan = (isi) => satu(G.ktx, { jenis: 'batch_simpan', isi: { id, kode, komoditas: 'cengkeh', kelas: 'B', ...isi } });
  sama((await simpan({ transaksi_ids: [ids[0], ids[2]] })).galat, 'input_tidak_valid:transaksi', 'belum diterima gudang');
  sama((await simpan({ transaksi_ids: [ids[0], ids[3]] })).galat, 'input_tidak_valid:transaksi', 'kelas campur');
  sama((await simpan({ transaksi_ids: [] })).galat, 'input_tidak_valid:transaksi');
  sama((await simpan({ kode: 'abc', transaksi_ids: [ids[0]] })).galat, 'input_tidak_valid:kode');
  const r = await simpan({ transaksi_ids: [ids[0]], catatan: 'karung 1' });
  sama([r.hasil, Number(r.data.berat_tercatat_gram)], ['diterima', 4000]);
  // Ubah isi draf (kode tetap).
  sama((await simpan({ transaksi_ids: [ids[0], ids[1]] })).hasil, 'diterima');
  sama((await su(`select berat_tercatat_gram::int b, (select count(*)::int from inti.batch_transaksi where batch_id = $1) n from inti.batch where id = $1`, [id]))[0], { b: 10000, n: 2 });
  sama((await satu(G.ktx, { jenis: 'batch_simpan', isi: { id, kode: kodeStruk(), komoditas: 'cengkeh', kelas: 'B', transaksi_ids: [ids[0]] } })).galat, 'input_tidak_valid:batch');
  // Batch lain tidak boleh memakai transaksi yang sama.
  const id2 = randomUUID(), kode2 = kodeStruk();
  sama((await satu(G.ktx, { jenis: 'batch_simpan', isi: { id: id2, kode: kode2, komoditas: 'cengkeh', kelas: 'B', transaksi_ids: [ids[1]] } })).galat, 'transaksi_sudah_di_batch');
  // Pengumpul & mutu tidak berhak.
  sama((await satu(P.ktx, { jenis: 'batch_simpan', isi: { id: id2, kode: kode2, komoditas: 'cengkeh', kelas: 'B', transaksi_ids: [ids[1]] } })).galat, 'izin_ditolak:batch.kelola');
  sama((await satu(pengguna.mutu.ktx, { jenis: 'batch_batal', isi: { batch_id: id, alasan: 'coba' } })).galat, 'izin_ditolak:batch.kelola');
  // Batal draf → transaksinya bebas lagi.
  sama((await satu(G.ktx, { jenis: 'batch_batal', isi: { batch_id: id, alasan: '' } })).galat, 'alasan_wajib');
  sama((await satu(G.ktx, { jenis: 'batch_batal', isi: { batch_id: id, alasan: 'salah susun karung' } })).hasil, 'diterima');
  sama((await satu(G.ktx, { jenis: 'batch_simpan', isi: { id: id2, kode: kode2, komoditas: 'cengkeh', kelas: 'B', transaksi_ids: [ids[0], ids[1]] } })).hasil, 'diterima');
  // Mutu (batch.baca) melihat batch, tanpa daftar siap batch.
  const [{ dm }] = await sebagai(pengguna.mutu.ktx, `select api_v1.tarik_data() dm`);
  harus(dm.batch.some((b) => b.kode === kode2) && !dm.batch.some((b) => b.kode === kode), 'mutu melihat batch aktif, bukan yang batal');
  sama(dm.siap_batch, []);
  globalThis.batchUji = { id: id2, kode: kode2, ids };
});
await uji('17b kirim batch (F12): terkunci, stok keluar otomatis, stok harus cukup, selisih timbang dicatat; web daftar & rinci tersamar', async () => {
  const { id, kode, ids } = globalThis.batchUji;
  const [{ hari }] = await su(`select inti.tanggal_lokal(now(), 1::smallint)::text hari`);
  const kirimB = (isi) => satu(G.ktx, { jenis: 'batch_kirim', isi: { batch_id: id, tujuan: 'PT Rempah Ekspor Ambon', angkutan: 'Truk DE 1234 AB',
                                                                       tanggal_kirim: hari, ...isi } });
  sama((await kirimB({ berat_kirim_gram: 0 })).galat, 'input_tidak_valid:berat');
  sama((await kirimB({ berat_kirim_gram: 9800, tujuan: 'x' })).galat, 'input_tidak_valid:tujuan');
  sama((await kirimB({ berat_kirim_gram: 9800, tanggal_kirim: '2020-01-01' })).galat, 'input_tidak_valid:tanggal_kirim');
  const stok = Number((await su(`select inti.stok_gram(1::smallint, 'cengkeh', 'B') s`))[0].s);
  sama((await kirimB({ berat_kirim_gram: stok + 1 })).galat, 'stok_tidak_cukup');
  const r = await kirimB({ berat_kirim_gram: 9500 });
  sama([r.hasil, Number(r.data.selisih_persen), r.data.perlu_periksa], ['diterima', 5, true]);
  sama(Number((await su(`select inti.stok_gram(1::smallint, 'cengkeh', 'B') s`))[0].s), stok - 9500);
  const [m] = await su(`select jenis, berat_gram::int b, rujukan from inti.mutasi_stok where id = $1`, [id]);
  sama([m.jenis, m.b, m.rujukan], ['keluar', -9500, `batch:${kode}`]);
  // Terkunci.
  sama((await kirimB({ berat_kirim_gram: 9500 })).galat, 'batch_terkunci');
  sama((await satu(G.ktx, { jenis: 'batch_batal', isi: { batch_id: id, alasan: 'terlambat batal' } })).galat, 'batch_terkunci');
  sama((await satu(G.ktx, { jenis: 'batch_simpan', isi: { id, kode, komoditas: 'cengkeh', kelas: 'B', transaksi_ids: [ids[0]] } })).galat, 'batch_terkunci');
  harus((await galat(su(`update inti.batch set tujuan = 'lain' where id = $1`, [id]))) === 'batch_terkunci', 'kunci di tingkat tabel');
  harus((await galat(su(`delete from inti.batch_transaksi where batch_id = $1`, [id]))) === 'batch_terkunci', 'isi terkunci');
  // Web: keuangan melihat, pengurus tidak.
  const l = await sebagai(pengguna.keuangan.ktx, `select * from api_v1.daftar_batch('dikirim')`);
  const b = l.find((x) => x.kode === kode);
  sama([b.status, Number(b.jumlah_transaksi), Number(b.berat_kirim_gram), b.tujuan], ['dikirim', 2, 9500, 'PT Rempah Ekspor Ambon']);
  sama(await galat(sebagai(admin, `select * from api_v1.daftar_batch('entah')`)), 'input_tidak_valid:status');
  const [{ rr }] = await sebagai(admin, `select api_v1.rinci_batch($1) rr`, [id]);
  sama(rr.length, 2);
  harus(rr.every((x) => x.petani !== 'Petani Batch' && x.diterima_pada), JSON.stringify(rr));
  harus((await galat(sebagai(pengguna.pengurus.ktx, `select * from api_v1.daftar_batch(null)`)))?.startsWith('izin_ditolak'), 'pengurus tidak');
  // Tercatat di audit.
  const aksi = (await su(`select aksi from inti.audit where objek = 'batch' order by id`)).map((x) => x.aksi);
  harus(['buat_batch', 'ubah_batch', 'batal_batch', 'kirim_batch'].every((x) => aksi.includes(x)), aksi.join(','));
  harus((await sebagai(pengguna.keuangan.ktx, `select 1 from api_v1.baca_audit(500, null) where objek = 'batch'`)).length >= 4, 'keuangan melihat audit batch');
  sama((await sebagai(pengguna.pengurus.ktx, `select 1 from api_v1.baca_audit(500, null) where objek = 'batch'`)).length, 0);
});
await uji('17c penerimaan pembeli (F8): mutu mencatat per batch terkirim, alasan menjumlah, koreksi = entri baru, ringkasan Pareto', async () => {
  const { id, kode } = globalThis.batchUji;
  const M = pengguna.mutu.ktx;
  const catat = (isi) => satu(M, { jenis: 'penerimaan_pembeli', isi: { id: randomUUID(), batch_id: id, ...isi } });
  // Batch harus sudah dikirim; berat wajar; alasan baku & menjumlah ke turun + tolak.
  const draf = randomUUID();
  sama((await satu(M, { jenis: 'penerimaan_pembeli', isi: { id: randomUUID(), batch_id: draf, diterima_gram: 1000 } })).galat, 'input_tidak_valid:batch');
  sama((await catat({ diterima_gram: 0 })).galat, 'input_tidak_valid:berat');
  sama((await catat({ diterima_gram: 9500000 })).galat, 'input_tidak_valid:jumlah_berat', 'salah ketik gram/kg');
  sama((await catat({ diterima_gram: 8500, turun_kelas_gram: 700, ditolak_gram: 300, alasan: { kadar_air: 700 } })).galat, 'input_tidak_valid:alasan_mutu');
  sama((await catat({ diterima_gram: 8500, turun_kelas_gram: 700, ditolak_gram: 300, alasan: { jamur: 1000 } })).galat, 'input_tidak_valid:alasan_mutu');
  // Pengumpul & gudang tidak berhak.
  sama((await satu(G.ktx, { jenis: 'penerimaan_pembeli', isi: { id: randomUUID(), batch_id: id, diterima_gram: 9500 } })).galat, 'izin_ditolak:penerimaan.catat');
  const r = await catat({ diterima_gram: 8500, turun_kelas_gram: 700, ditolak_gram: 300, alasan: { kadar_air: 800, benda_asing: 200 }, catatan: 'cek lab pembeli' });
  sama([r.hasil, Number(r.data.penolakan_persen)], ['diterima', 10.53]);
  const [pertama] = await su(`select id from inti.penerimaan_pembeli where batch_id = $1`, [id]);
  // Entri kedua tanpa menyebut yang digantikan ditolak; koreksi wajib alasan.
  sama((await catat({ diterima_gram: 9500 })).galat, 'penerimaan_sudah_ada');
  sama((await catat({ diterima_gram: 9000, ditolak_gram: 500, alasan: { kadar_air: 500 }, menggantikan: pertama.id })).galat, 'alasan_wajib');
  sama((await catat({ diterima_gram: 9000, ditolak_gram: 500, alasan: { kadar_air: 500 }, menggantikan: pertama.id,
                      alasan_koreksi: 'surat pembeli revisi' })).hasil, 'diterima');
  sama((await su(`select count(*)::int n from inti.penerimaan_pembeli where batch_id = $1`, [id]))[0].n, 2, 'riwayat tetap:');
  harus((await galat(su(`delete from inti.penerimaan_pembeli`))) !== null, 'append-only');
  // Web: daftar batch membawa hasil yang berlaku; ringkasan Pareto.
  const b = (await sebagai(pengguna.keuangan.ktx, `select * from api_v1.daftar_batch('dikirim')`)).find((x) => x.kode === kode);
  sama([Number(b.diterima_gram), Number(b.ditolak_gram), Number(b.penolakan_persen), b.dikoreksi, b.alasan_mutu], [9000, 500, 5.3, true, { kadar_air: 500 }]);
  const [{ rp }] = await sebagai(admin, `select api_v1.ringkasan_penolakan(90) rp`);
  sama([rp.batch_dinilai, Number(rp.ditolak_gram), Number(rp.persen), rp.pareto[0].kategori], [1, 500, 5.3, 'kadar_air']);
  harus((await galat(sebagai(pengguna.pengurus.ktx, `select api_v1.ringkasan_penolakan(90)`)))?.startsWith('izin_ditolak'), 'pengurus tidak');
  // HP mutu menarik hasil yang berlaku saja.
  const [{ d }] = await sebagai(M, `select api_v1.tarik_data() d`);
  sama(d.penerimaan_pembeli.filter((x) => x.batch_id === id).map((x) => [Number(x.diterima_gram), x.dikoreksi]), [[9000, true]]);
  const aksi = (await su(`select aksi from inti.audit where objek = 'batch' and objek_id = $1 order by id`, [id])).map((x) => x.aksi);
  harus(aksi.includes('penerimaan_pembeli') && aksi.includes('koreksi_penerimaan_pembeli'), aksi.join(','));
});
await uji('18a data bulanan (P15): biaya & transaksi luar sistem, survei per kecamatan, cakupan & indeks biaya, kunci + koreksi beralasan', async () => {
  const [{ bi }] = await su(`select inti.bulan_ini()::text bi`);
  const [{ lalu }] = await su(`select (inti.bulan_ini() - interval '1 month')::date::text lalu`);
  // Transaksi bulan lalu: dua dari aplikasi.
  const pt = await daftarPetani(P.ktx, 'Petani Bulanan', 'Hila');
  const t = [itemTransaksi(pt.id, 1000), itemTransaksi(pt.id, 1000)];
  await kirim(P.ktx, ...t);
  await su(`set session_replication_role = replica`);
  await su(`update inti.transaksi set waktu_perangkat = $2::date + interval '10 days' where id = any($1)`, [t.map((x) => x.isi.id), lalu]);
  await su(`set session_replication_role = origin`);
  const K = pengguna.keuangan.ktx, D = pengguna.pendamping.ktx;
  sama(await galat(sebagai(K, `select api_v1.simpan_data_bulanan($1, '{"listrik": 5}'::jsonb, 0, null)`, [lalu])), 'input_tidak_valid:biaya');
  sama(await galat(sebagai(K, `select api_v1.simpan_data_bulanan('2020-01-01', '{}'::jsonb, 0, null)`)), 'input_tidak_valid:periode');
  sama(await galat(sebagai(K, `select api_v1.simpan_data_bulanan(($1::date + 1), '{}'::jsonb, 0, null)`, [lalu])), 'input_tidak_valid:periode');
  await sebagai(K, `select api_v1.simpan_data_bulanan($1, '{"cloud": 4000000, "sms": 150000, "kuota": 0}'::jsonb, 2, 'tagihan Supabase')`, [lalu]);
  // Survei: pendamping hanya wilayahnya; paham ≤ sampel; pelaksana wajib.
  sama(await galat(sebagai(D, `select api_v1.simpan_survei($1, 1::smallint, 10, 11, 'Pemda')`, [lalu])), 'input_tidak_valid:sampel');
  sama(await galat(sebagai(D, `select api_v1.simpan_survei($1, 1::smallint, 10, 5, '')`, [lalu])), 'input_tidak_valid:pelaksana');
  sama(await galat(sebagai(D, `select api_v1.simpan_survei($1, 2::smallint, 10, 5, 'Pemda Sulut')`, [lalu])), 'input_tidak_valid:wilayah');
  await sebagai(D, `select api_v1.simpan_survei($1, 1::smallint, 40, 30, 'Pendamping Pemda Malteng')`, [lalu]);
  await sebagai(admin, `select api_v1.simpan_survei($1, 2::smallint, 10, 6, 'Dinas Pertanian Sulut')`, [lalu]);
  sama(await galat(sebagai(K, `select api_v1.simpan_survei($1, 1::smallint, 10, 5, 'Pemda')`, [lalu])), 'izin_ditolak:survei.isi');
  // Angka awal biaya per transaksi: Rp1.000.000 → indeks.
  sama(await galat(sebagai(admin, `select api_v1.simpan_mov_dasar('biaya_per_transaksi_rp', 1000000, 'Laporan keuangan 2026', 'x')`)), 'alasan_wajib');
  sama(await galat(sebagai(admin, `select api_v1.simpan_mov_dasar('penolakan_persen', 150, 'Data kasus', 'salah input')`)), 'input_tidak_valid:nilai');
  await sebagai(admin, `select api_v1.simpan_mov_dasar('biaya_per_transaksi_rp', 1000000, 'Laporan keuangan 2026', 'angka awal disepakati')`);
  sama(await galat(sebagai(K, `select api_v1.simpan_mov_dasar('hari_bayar', 10, 'x data', 'coba ubah')`)), 'izin_ditolak:data_bulanan.kunci');
  const [{ d }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.data_bulanan($1) d`, [lalu]);
  harus(Number(d.transaksi_aplikasi) >= 2, JSON.stringify(d));
  const n = Number(d.transaksi_aplikasi) + Number(d.transaksi_kertas);
  sama([Number(d.biaya_total), d.biaya.kuota, Number(d.transaksi_luar_sistem), d.survei_sampel, d.survei_paham, Number(d.paham_persen)],
       [4150000, undefined, 2, 50, 36, 72]);
  sama(Number(d.cakupan_persen), Math.round(Number(d.transaksi_aplikasi) * 1000 / (n + 2)) / 10);
  sama(Number(d.indeks_biaya), Math.round(4150000 / n / 1000000 * 1000) / 10);
  sama([d.boleh.isi, d.boleh.kunci], [false, false]);
  const sv = d.survei.find((x) => x.wilayah_id === 1);
  sama([sv.sampel, sv.pelaksana, sv.boleh_isi], [40, 'Pendamping Pemda Malteng', false]);
  const [{ dd }] = await sebagai(D, `select api_v1.data_bulanan($1) dd`, [lalu]);
  sama(dd.survei.map((x) => x.boleh_isi), dd.survei.map((x) => x.wilayah_id === 1), 'pendamping isi wilayahnya saja:');
  const [{ l }] = await sebagai(K, `select api_v1.daftar_data_bulanan() l`);
  sama([l.length, l[0].periode, l[1].periode], [12, bi, lalu]);
  // Kunci: hanya admin, bulan berjalan belum boleh, alasan wajib.
  sama(await galat(sebagai(admin, `select api_v1.kunci_data_bulanan($1, 'tutup buku')`, [bi])), 'periode_belum_selesai');
  sama(await galat(sebagai(K, `select api_v1.kunci_data_bulanan($1, 'tutup buku')`, [lalu])), 'izin_ditolak:data_bulanan.kunci');
  sama(await galat(sebagai(admin, `select api_v1.kunci_data_bulanan($1, '')`, [lalu])), 'alasan_wajib');
  await sebagai(admin, `select api_v1.kunci_data_bulanan($1, 'tutup buku bulanan')`, [lalu]);
  sama(await galat(sebagai(K, `select api_v1.simpan_data_bulanan($1, '{}'::jsonb, 0, null)`, [lalu])), 'periode_terkunci');
  sama(await galat(sebagai(D, `select api_v1.simpan_survei($1, 1::smallint, 40, 31, 'Pemda')`, [lalu])), 'periode_terkunci');
  sama(await galat(sebagai(admin, `select api_v1.kunci_data_bulanan($1, 'tutup buku lagi')`, [lalu])), 'periode_terkunci');
  harus((await galat(su(`update inti.data_bulanan set catatan = 'x' where periode = $1`, [lalu]))) === 'periode_terkunci', 'kunci di tabel');
  harus((await galat(su(`delete from inti.survei_transparansi where periode = $1`, [lalu]))) === 'periode_terkunci', 'survei terkunci');
  // Koreksi beralasan: sebelum/sesudah tercatat; tetap terkunci.
  sama(await galat(sebagai(admin, `select api_v1.koreksi_data_bulanan($1, '{}'::jsonb, 0, 'salah')`, [bi])), 'periode_belum_terkunci');
  await sebagai(admin, `select api_v1.koreksi_data_bulanan($1, '{"cloud": 3500000, "sms": 150000}'::jsonb, 3, 'tagihan cloud direvisi')`, [lalu]);
  const [{ k }] = await sebagai(K, `select api_v1.data_bulanan($1) k`, [lalu]);
  sama([Number(k.biaya_total), Number(k.transaksi_luar_sistem), k.terkunci], [3650000, 3, true]);
  const [au] = await su(`select sebelum, sesudah, alasan from inti.audit where aksi = 'koreksi_data_bulanan'`);
  sama([au.sebelum.transaksi_luar_sistem, au.sesudah.transaksi_luar_sistem, au.alasan], [2, 3, 'tagihan cloud direvisi']);
  harus((await sebagai(pengguna.pengurus.ktx, `select 1 from api_v1.baca_audit(500, null) where objek = 'data_bulanan'`)).length >= 5, 'pengurus melihat');
  harus((await sebagai(D, `select aksi from api_v1.baca_audit(500, null) where objek = 'data_bulanan'`)).every((x) => x.aksi === 'simpan_survei'), 'pendamping: survei saja');
});
await uji('18b uji telusur (P15): sistem pilih acak ≤30 batch terkirim per bulan, mutu catat dari HP, alasan bila gagal, terkunci bersama periode', async () => {
  const [{ bi }] = await su(`select inti.bulan_ini()::text bi`);
  const [{ lalu }] = await su(`select (inti.bulan_ini() - interval '2 month')::date::text lalu`);
  const M = pengguna.mutu.ktx;
  // 32 batch terkirim di periode uji (dibuat langsung di basis data untuk kecepatan).
  const [{ g }] = await su(`select id g from inti.pengguna where id = $1`, [G.pengguna_id]);
  sama(await galat(sebagai(admin, `select api_v1.ambil_sampel_telusur($1)`, [lalu])), 'tidak_ada_batch');
  for (let i = 0; i < 32; i++) {
    await su(`insert into inti.batch (id, kode, wilayah_id, komoditas, kelas, status, tujuan, angkutan, tanggal_kirim, berat_kirim_gram,
                                      berat_tercatat_gram, dibuat_oleh, waktu_perangkat, dikirim_pada)
              values (gen_random_uuid(), $1, 1, 'cengkeh', 'A', 'dikirim', 'PT Uji', 'Truk', $2::date + 3, 1000, 1000, $3, now(), now())`,
             [kodeStruk(), lalu, g]);
  }
  sama(Number((await sebagai(admin, `select api_v1.ambil_sampel_telusur($1) n`, [lalu]))[0].n), 30);
  sama(await galat(sebagai(admin, `select api_v1.ambil_sampel_telusur($1)`, [lalu])), 'sampel_sudah_ada');
  const [{ d }] = await sebagai(admin, `select api_v1.data_bulanan($1) d`, [lalu]);
  sama([d.telusur.length, d.telusur_sampel, d.telusur_dicek, d.batch_dikirim], [30, 30, 0, 32]);
  harus(d.telusur.every((x) => x.terlacak_sistem === false), 'batch tanpa transaksi tidak terlacak sistem');
  // Batch nyata dari uji 17 (ada transaksi + lahan) ikut sampel bulan berjalan.
  const { id: bNyata } = globalThis.batchUji;
  await su(`update inti.batch set tanggal_kirim = $2::date + 1 where id = $1`, [bNyata, bi]).catch(() => null);
  const [{ tb }] = await su(`select tanggal_kirim::text tb from inti.batch where id = $1`, [bNyata]);
  harus(tb.startsWith(bi.slice(0, 7)), `batch 17 dikirim bulan ini: ${tb}`);
  await sebagai(admin, `select api_v1.ambil_sampel_telusur($1)`, [bi]);
  // HP mutu menerima sampel + rantai petani & lahan.
  const [{ t }] = await sebagai(M, `select api_v1.tarik_data() t`);
  const nyata = t.uji_telusur.find((x) => x.batch_id === bNyata);
  harus(nyata && nyata.transaksi.length === 2 && nyata.transaksi.every((x) => x.desa && x.petani_kode && x.petani !== 'Petani Batch'),
        JSON.stringify(nyata));
  harus(t.uji_telusur.length >= 1 && !t.uji_telusur.some((x) => x.periode === lalu), 'HP hanya bulan ini & bulan lalu');
  const ut = (isi) => satu(M, { jenis: 'uji_telusur', isi: { periode: bi, batch_id: bNyata, ...isi } });
  sama((await ut({ tertelusur: false })).galat, 'input_tidak_valid:catatan');
  sama((await ut({ tertelusur: true, batch_id: randomUUID() })).galat, 'input_tidak_valid:batch');
  sama((await satu(G.ktx, { jenis: 'uji_telusur', isi: { periode: bi, batch_id: bNyata, tertelusur: true } })).galat, 'izin_ditolak:telusur.uji');
  sama((await ut({ tertelusur: false, catatan: 'struk tidak cocok karung' })).hasil, 'diterima');
  sama((await ut({ tertelusur: true, catatan: 'dicek ulang, cocok' })).hasil, 'diterima');
  const s0 = d.telusur[0].batch_id, s1 = d.telusur[1].batch_id;
  sama((await satu(M, { jenis: 'uji_telusur', isi: { periode: lalu, batch_id: s0, tertelusur: true } })).hasil, 'diterima');
  sama((await satu(M, { jenis: 'uji_telusur', isi: { periode: lalu, batch_id: s1, tertelusur: false, catatan: 'petani tidak ditemukan' } })).hasil, 'diterima');
  const [{ d2 }] = await sebagai(pengguna.keuangan.ktx, `select api_v1.data_bulanan($1) d2`, [lalu]);
  sama([d2.telusur_dicek, d2.telusur_ya, Number(d2.telusur_persen)], [2, 1, 50]);
  const [{ d3 }] = await sebagai(admin, `select api_v1.data_bulanan($1) d3`, [bi]);
  const x = d3.telusur.find((y) => y.batch_id === bNyata);
  sama([x.tertelusur, x.catatan, x.terlacak_sistem], [true, 'dicek ulang, cocok', true]);
  // Terkunci bersama periode; sampel tidak bisa dihapus.
  await sebagai(admin, `select api_v1.kunci_data_bulanan($1, 'tutup buku bulanan')`, [lalu]);
  sama((await satu(M, { jenis: 'uji_telusur', isi: { periode: lalu, batch_id: s0, tertelusur: false, catatan: 'ubah setelah kunci' } })).galat, 'periode_terkunci');
  harus((await galat(su(`delete from inti.uji_telusur where periode = $1`, [bi]))) === 'periode_terkunci', 'sampel tidak bisa dihapus');
  const [{ t2 }] = await sebagai(M, `select api_v1.tarik_data() t2`);
  harus(t2.uji_telusur.every((y) => y.terkunci === false), 'bulan ini belum terkunci');
});
await uji('18c dasbor MOV (F14): 7 indikator per bulan dari sumber rekonsiliasi, target 3 & 6 bulan, dibekukan saat bulan dikunci', async () => {
  const [{ p }] = await su(`select (inti.bulan_ini() - interval '3 month')::date::text p`);
  const [{ lalu }] = await su(`select (inti.bulan_ini() - interval '1 month')::date::text lalu`);
  const [{ g }] = await su(`select id g from inti.pengguna where id = $1`, [G.pengguna_id]);
  const [{ m }] = await su(`select id m from inti.pengguna where id = $1`, [pengguna.mutu.pengguna_id]);
  // Selisih stok: opname bulanan ditandatangani; penyesuaian +6 kg dari sistem 100 kg = 6%.
  const op = randomUUID();
  await su(`insert into inti.opname (id, wilayah_id, periode, mode, baris, dicatat_oleh, waktu_perangkat, status, ttd_keuangan_oleh, ttd_keuangan_pada)
            values ($1, 1, $2, 'bulanan', '[{"komoditas": "pala", "kelas": "A", "sistem_gram": 100000, "fisik_gram": 106000}]', $3, now(), 'terkunci', $3, now())`,
           [op, p, g]);
  await su(`insert into inti.mutasi_stok (id, wilayah_id, jenis, komoditas, kelas, berat_gram, rujukan, alasan, dicatat_oleh)
            values (gen_random_uuid(), 1, 'penyesuaian', 'pala', 'A', 6000, 'opname:' || $1, 'Selisih opname', $2)`, [op, g]);
  // Opname yang belum ditandatangani tidak dihitung.
  await su(`insert into inti.opname (id, wilayah_id, periode, mode, baris, dicatat_oleh, waktu_perangkat)
            values (gen_random_uuid(), 2, $1, 'bulanan', '[{"komoditas": "pala", "kelas": "A", "sistem_gram": 1000, "fisik_gram": 500}]', $2, now())`, [p, g]);
  // Waktu bayar: transaksi tanggal 11, lunas tanggal 17 = 6 hari.
  const pt = await daftarPetani(P.ktx, 'Petani Dasbor', 'Hila');
  const t = itemTransaksi(pt.id, 1000);
  await kirim(P.ktx, t);
  await su(`set session_replication_role = replica`);
  await su(`update inti.transaksi set waktu_perangkat = $2::date + interval '10 days' where id = $1`, [t.isi.id, p]);
  await su(`set session_replication_role = origin`);
  const by = randomUUID();
  await su(`insert into inti.bayar (id, kode, petani_id, cara, jumlah, status, tanggal_jadwal, dijadwalkan_oleh, dibayar_pada, dibayar_oleh, sumber_lunas)
            values ($1, 'NRDASB23', $2, 'transfer', $3, 'dibayar', $4::date + 15, $5, $4::date + interval '16 days', $5, 'manual')`,
           [by, pt.id, t.isi.total, p, pengguna.keuangan.pengguna_id]);
  await su(`insert into inti.bayar_transaksi (bayar_id, transaksi_id, jumlah) values ($1, $2, $3)`, [by, t.isi.id, t.isi.total]);
  // Penolakan: batch 10 kg, turun 0,5 + tolak 0,7 = 12%; Pareto kadar air dulu.
  const bt = randomUUID();
  await su(`insert into inti.batch (id, kode, wilayah_id, komoditas, kelas, status, tujuan, angkutan, tanggal_kirim, berat_kirim_gram,
                                    berat_tercatat_gram, dibuat_oleh, waktu_perangkat, dikirim_pada)
            values ($1, $2, 1, 'cengkeh', 'A', 'dikirim', 'PT Uji', 'Truk', $3::date + 4, 10000, 10000, $4, now(), now())`, [bt, kodeStruk(), p, g]);
  await su(`insert into inti.penerimaan_pembeli (id, batch_id, diterima_gram, turun_kelas_gram, ditolak_gram, alasan, dicatat_oleh, waktu_perangkat)
            values (gen_random_uuid(), $1, 8800, 500, 700, '{"kadar_air": 900, "benda_asing": 300}', $2, now())`, [bt, m]);
  // Data bulanan: 1 transaksi aplikasi + 1 di luar sistem = cakupan 50%; biaya Rp2 juta ÷ 1 = indeks 200 (awal Rp1 juta dari 18a).
  await sebagai(pengguna.keuangan.ktx, `select api_v1.simpan_data_bulanan($1, '{"cloud": 2000000}'::jsonb, 1, null)`, [p]);
  await sebagai(admin, `select api_v1.simpan_survei($1, 1::smallint, 20, 16, 'Pendamping Pemda Malteng')`, [p]);

  sama(await galat(sebagai(pengguna.mutu.ktx, `select api_v1.dasbor_mov($1)`, [p])), 'izin_ditolak:dasbor.baca');
  sama(await galat(sebagai(pengguna.pendamping.ktx, `select api_v1.dasbor_mov($1)`, [p])), 'izin_ditolak:dasbor.baca');
  const [{ d }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.dasbor_mov($1) d`, [p]);
  const ind = Object.fromEntries(d.indikator.map((x) => [x.kunci, x]));
  sama(d.indikator.map((x) => x.kunci), ['selisih_stok_persen', 'hari_bayar', 'penolakan_persen', 'cakupan_persen', 'telusur_persen',
                                         'paham_harga_persen', 'biaya_per_transaksi_rp']);
  sama(d.indikator.map((x) => x.nilai === null ? null : Number(x.nilai)), [6, 6, 12, 50, null, 80, 200]);
  sama(d.indikator.map((x) => x.status), ['tercapai_3', 'tercapai_3', 'tercapai_3', 'belum', 'tanpa_data', 'tercapai_6', 'belum']);
  sama([Number(ind.selisih_stok_persen.n), Number(ind.hari_bayar.n), Number(ind.penolakan_persen.n), Number(ind.cakupan_persen.n)], [1, 1, 1, 2]);
  sama([Number(ind.selisih_stok_persen.dasar), Number(ind.selisih_stok_persen.target_3), Number(ind.selisih_stok_persen.target_6)], [12, 8, 5]);
  sama([ind.paham_harga_persen.target_3, Number(ind.biaya_per_transaksi_rp.dasar)], [null, 100]);
  sama(ind.penolakan_persen.pareto.map((x) => x.kategori), ['kadar_air', 'benda_asing']);
  // Angka dasbor = angka halaman rekonsiliasinya.
  const [{ b }] = await sebagai(pengguna.keuangan.ktx, `select api_v1.data_bulanan($1) b`, [p]);
  sama([Number(b.cakupan_persen), Number(b.indeks_biaya), Number(b.paham_persen)], [50, 200, 80]);
  sama(b.indikator_tanpa_data, ['Batch tertelusur ke petani & lahan']);
  sama([d.tren.length, d.tren[5].periode, Number(d.tren[5].nilai.selisih_stok_persen)], [6, p, 6]);
  // Bawaan: bulan lalu (bulan berjalan belum lengkap).
  const [{ dl }] = await sebagai(pengguna.keuangan.ktx, `select api_v1.dasbor_mov(null) dl`);
  sama([dl.periode, dl.berjalan, dl.terkunci], [lalu, false, true]);
  // Dikunci: angka dibekukan walau ada data baru; koreksi beralasan menghitung ulang.
  await sebagai(admin, `select api_v1.kunci_data_bulanan($1, 'tutup buku bulanan')`, [p]);
  // Opname Tidore baru ditandatangani setelah bulan dikunci: selisih +25 kg dari sistem 25 kg.
  const [{ op2 }] = await su(`update inti.opname set status = 'terkunci', ttd_keuangan_oleh = $2, ttd_keuangan_pada = now(),
                                     baris = '[{"komoditas": "pala", "kelas": "A", "sistem_gram": 25000, "fisik_gram": 50000}]'
                               where wilayah_id = 2 and periode = $1 returning id op2`, [p, g]);
  await su(`insert into inti.mutasi_stok (id, wilayah_id, jenis, komoditas, kelas, berat_gram, rujukan, alasan, dicatat_oleh)
            values (gen_random_uuid(), 2, 'penyesuaian', 'pala', 'A', 25000, 'opname:' || $1, 'Selisih opname', $2)`, [op2, g]);
  const [{ k1 }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.dasbor_mov($1) k1`, [p]);
  sama([k1.terkunci, Number(k1.indikator[0].nilai), Number(k1.tren[5].nilai.selisih_stok_persen)], [true, 6, 6]);
  await sebagai(admin, `select api_v1.koreksi_data_bulanan($1, '{"cloud": 2000000}'::jsonb, 1, 'opname Tidore ditandatangani terlambat')`, [p]);
  const [{ k2 }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.dasbor_mov($1) k2`, [p]);
  sama(Number(k2.indikator[0].nilai), 24.8);
  const [au] = await su(`select sebelum, sesudah from inti.audit where aksi = 'koreksi_data_bulanan' and objek_id = $1`, [p]);
  sama([Number(au.sebelum.indikator[0].nilai), Number(au.sesudah.indikator[0].nilai)], [6, 24.8]);
});
const DARI_IP = (ip) => ({ role: 'anon', ip });
await uji('13a verifikasi struk publik (P3): sah/tidak, nilai berlaku setelah koreksi, nama disamarkan, dibatasi per IP', async () => {
  const pt = await daftarPetani(P.ktx, 'Maria Tuhumury', 'Hila', { no_hp: '+6281299990011' });
  const a = itemTransaksi(pt.id, 5000);
  await kirim(P.ktx, a);
  const [{ v }] = await sebagai(ANON, `select api_v1.verifikasi_struk($1) v`, [`NRS1:${a.isi.kode_struk.toLowerCase()}`]);
  harus(v.sah && v.kode_struk === a.isi.kode_struk, JSON.stringify(v));
  sama([v.petani, Number(v.total), v.status_bayar, v.dikoreksi], ['M**** T****', a.isi.total, 'belum', false]);
  harus(!JSON.stringify(v).includes('Tuhumury') && !JSON.stringify(v).includes('6281'), 'tanpa data pribadi');
  const [{ w }] = await sebagai(ANON, `select api_v1.verifikasi_struk('ZZZZZZZZZZ') w`);
  sama(w, { sah: false });
  // Batas 30 percobaan / 10 menit per IP: IP lain tidak terpengaruh.
  const ipA = DARI_IP('10.0.0.1');
  for (let i = 0; i < 30; i++) await sebagai(ipA, `select api_v1.verifikasi_struk('X${i}')`);
  const [{ b }] = await sebagai(ipA, `select api_v1.verifikasi_struk($1) b`, [a.isi.kode_struk]);
  sama(b.galat, 'terlalu_banyak_percobaan');
  const [{ c }] = await sebagai(DARI_IP('10.0.0.2'), `select api_v1.verifikasi_struk($1) c`, [a.isi.kode_struk]);
  harus(c.sah, 'IP lain tetap bisa');
});
await uji('18d portal eksportir (P6): telusur batch terkirim lewat kode QR, asal sampai desa & lahan, tanpa nama lengkap & kontak', async () => {
  const { id, kode } = globalThis.batchUji;
  const [{ v }] = await sebagai(ANON, `select api_v1.telusur_batch($1) v`, [`NRB1:${kode.toLowerCase()}`]);
  harus(v.sah && v.kode === kode && v.terlacak_sistem === true, JSON.stringify(v));
  sama([v.komoditas, v.asal.length, v.asal[0].desa, Number(v.asal[0].transaksi)], ['cengkeh', 1, 'Hila', 2]);
  harus(Number(v.asal[0].lahan_ha) > 0 && v.asal[0].petani !== 'Petani Batch', JSON.stringify(v.asal));
  sama(Number(v.asal[0].berat_gram), Number(v.berat_kirim_gram) > 0 ? Number(v.asal[0].berat_gram) : -1);
  sama(v.uji_telusur.tertelusur, true);
  const teks = JSON.stringify(v);
  harus(!teks.includes('Petani Batch') && !/\+62|08\d{6}/.test(teks) && !teks.includes('P1-') && !teks.includes('"id"'), 'tanpa nama lengkap, HP, kode anggota, id');
  // Draf/batal tidak tampil; kode salah = tidak sah.
  const kd = kodeStruk();
  const [{ g }] = await su(`select id g from inti.pengguna where id = $1`, [G.pengguna_id]);
  await su(`insert into inti.batch (id, kode, wilayah_id, komoditas, kelas, status, berat_tercatat_gram, dibuat_oleh, waktu_perangkat)
            values (gen_random_uuid(), $1, 1, 'cengkeh', 'A', 'draf', 1000, $2, now())`, [kd, g]);
  const [{ d }] = await sebagai(ANON, `select api_v1.telusur_batch($1) d`, [kd]);
  sama(d, { sah: false });
  const ip = DARI_IP('10.0.9.1');
  for (let i = 0; i < 30; i++) await sebagai(ip, `select api_v1.telusur_batch('ZZZZZZZZ${i}')`);
  sama((await sebagai(ip, `select api_v1.telusur_batch($1) b`, [kode]))[0].b.galat, 'terlalu_banyak_percobaan');
  harus((await sebagai(DARI_IP('10.0.9.2'), `select api_v1.telusur_batch($1) c`, [kode]))[0].c.sah, 'IP lain tetap bisa');
});
await uji('18e uji pemulihan cadangan: dicatat admin (append-only), jatuh tempo 3 bulan, RTO 8 jam, pengurus memeriksa', async () => {
  const A = pengguna.admin.ktx, U = pengguna.pengurus.ktx;
  await su(`set session_replication_role = replica`);
  await su(`delete from inti.uji_pulih`);
  await su(`set session_replication_role = origin`);
  const [{ s0 }] = await sebagai(U, `select api_v1.status_cadangan() s0`);
  sama([s0.lulus_terakhir, s0.terlambat, s0.target.rto_menit, s0.target.interval_bulan], [null, true, 480, 3]);
  const catat = (o = {}) => {
    const v = { wc: "now() - interval '1 day'", tgl: 'current_date', berkas: "'nusarempah-2026-12-14.dump'", mb: 48.2, sha: "'" + 'AB'.repeat(32) + "'",
                dur: 95, tab: 61, bar: 15230, cocok: true, ok: true, cat: 'null', ...o };
    return sebagai(A, `select api_v1.catat_uji_pulih(${v.wc}, ${v.tgl}, ${v.berkas}, ${v.mb}, ${v.sha}, ${v.dur}, ${v.tab}, ${v.bar}, ${v.cocok}, ${v.ok}, ${v.cat}) id`);
  };
  sama(await galat(catat({ sha: "'abc'" })), 'input_tidak_valid:sha256');
  sama(await galat(catat({ tgl: 'current_date + 2' })), 'input_tidak_valid:tanggal_uji');
  sama(await galat(catat({ wc: "now() + interval '1 hour'" })), 'input_tidak_valid:waktu_cadangan');
  sama(await galat(catat({ dur: 0 })), 'input_tidak_valid:durasi');
  sama(await galat(catat({ ok: false })), 'input_tidak_valid:catatan');
  sama(await galat(sebagai(U, `select api_v1.catat_uji_pulih(now(), current_date, 'x.dump', 1, '${'a'.repeat(64)}', 1, 1, 1, true, true, null)`)), 'izin_ditolak:cadangan.kelola');
  // Gagal pertama (catatan wajib), lalu ulang dan lulus tetapi lewat RTO, lalu lulus dalam RTO.
  await catat({ wc: "now() - interval '40 days'", tgl: 'current_date - 30', ok: false, cat: "'pg_restore galat: peran authenticated tidak ada'" });
  await catat({ wc: "now() - interval '30 days'", tgl: 'current_date - 29', dur: 600 });
  const [{ s1 }] = await sebagai(U, `select api_v1.status_cadangan() s1`);
  sama([s1.rto_terpenuhi, s1.terlambat, s1.riwayat.length], [false, false, 2]);
  const [{ id }] = await catat();
  const [{ s2 }] = await sebagai(U, `select api_v1.status_cadangan() s2`);
  const [{ jt }] = await su(`select ((inti.tanggal_lokal(now(), null)) + interval '3 months')::date::text jt`);
  sama([s2.lulus_terakhir.id, s2.lulus_terakhir.sha256, s2.rto_terpenuhi, s2.jatuh_tempo, s2.terlambat], [id, 'ab'.repeat(32), true, jt, false]);
  harus(s2.riwayat[0].pencatat && !('dicatat_oleh' in s2.riwayat[0]), 'nama pencatat, bukan id');
  // Lulus terakhir 4 bulan lalu → terlambat.
  await su(`set session_replication_role = replica`);
  await su(`update inti.uji_pulih set tanggal_uji = tanggal_uji - 120, waktu_cadangan = waktu_cadangan - interval '120 days'`);
  await su(`set session_replication_role = origin`);
  const [{ s3 }] = await sebagai(U, `select api_v1.status_cadangan() s3`);
  sama(s3.terlambat, true);
  harus((await galat(su(`update inti.uji_pulih set berhasil = true`))) !== null, 'append-only');
  harus((await sebagai(U, `select 1 from api_v1.baca_audit(500, null) where objek = 'cadangan'`)).length >= 3, 'pengurus melihat audit cadangan');
  sama(await galat(sebagai(pengguna.keuangan.ktx, `select api_v1.status_cadangan()`)), 'izin_ditolak:cadangan.baca');
});
await uji('13b riwayat petani (P12): masuk kode struk + 4 digit HP, hanya transaksinya sendiri, sesi berakhir, tebak dibatasi', async () => {
  const pt = await daftarPetani(P.ktx, 'Yohanis Riwayat', 'Hila', { no_hp: '+6281299991234' });
  const lain = await daftarPetani(P.ktx, 'Petani Lain', 'Hila', { no_hp: '+6281299995678' });
  const a = itemTransaksi(pt.id, 5000), b = itemTransaksi(pt.id, 3000, 'B'), x = itemTransaksi(lain.id, 7000);
  await kirim(P.ktx, a, b, x);
  const ip = DARI_IP('10.0.1.1');
  const [{ g }] = await sebagai(ip, `select api_v1.masuk_petani($1, '0000') g`, [a.isi.kode_struk]);
  sama(g.galat, 'data_tidak_cocok');
  const [{ m }] = await sebagai(ip, `select api_v1.masuk_petani($1, '1234') m`, [b.isi.kode_struk]);
  harus(m.token && m.token.length >= 32 && m.nama === 'Yohanis Riwayat', JSON.stringify(m));
  const [{ r }] = await sebagai(ANON, `select api_v1.riwayat_petani($1) r`, [m.token]);
  sama(r.transaksi.map((t) => t.kode_struk).sort(), [a.isi.kode_struk, b.isi.kode_struk].sort());
  harus(!r.transaksi.some((t) => t.kode_struk === x.isi.kode_struk), 'transaksi petani lain tidak terlihat');
  sama(await galat(sebagai(ANON, `select api_v1.riwayat_petani('token-palsu')`)), 'sesi_petani_habis');
  // Sesi kedaluwarsa.
  await su(`update inti.sesi_petani set kedaluwarsa = now() - interval '1 minute'`);
  sama(await galat(sebagai(ANON, `select api_v1.riwayat_petani($1)`, [m.token])), 'sesi_petani_habis');
  // Tebak 4 digit: 5 gagal per kode struk -> terkunci walau dari IP berbeda.
  for (let i = 0; i < 5; i++) await sebagai(DARI_IP(`10.0.2.${i}`), `select api_v1.masuk_petani($1, $2)`, [a.isi.kode_struk, `90${i}0`]);
  const [{ k }] = await sebagai(DARI_IP('10.0.3.1'), `select api_v1.masuk_petani($1, '1234') k`, [a.isi.kode_struk]);
  sama(k.galat, 'terlalu_banyak_percobaan');
  // Petani tanpa nomor HP diarahkan ke pendamping.
  const tanpa = await daftarPetani(P.ktx, 'Tanpa Hape', 'Hila');
  const t = itemTransaksi(tanpa.id, 1000);
  await kirim(P.ktx, t);
  const [{ h }] = await sebagai(DARI_IP('10.0.4.1'), `select api_v1.masuk_petani($1, '1234') h`, [t.isi.kode_struk]);
  sama(h.galat, 'hp_belum_terdaftar');
});
await uji('13c pengaduan (P4): web tanpa nama, lisan oleh pendamping, tenggat 3 hari kerja, tindak lanjut, tidak bisa dihapus', async () => {
  const pt = await daftarPetani(P.ktx, 'Petani Mengadu', 'Hila', { no_hp: '+6281299994321' });
  const a = itemTransaksi(pt.id, 4000);
  await kirim(P.ktx, a);
  const ip = DARI_IP('10.0.5.1');
  sama(await galat(sebagai(ip, `select api_v1.kirim_aduan('bayar', 'pendek')`)), 'input_tidak_valid:isi');
  const [{ k1 }] = await sebagai(ip, `select api_v1.kirim_aduan('bayar', 'Sudah dua minggu belum dibayar', $1) k1`, [a.isi.kode_struk]);
  harus(/^AD[A-Z2-9]{6}$/.test(k1.kode), JSON.stringify(k1));
  const [{ hk }] = await su(`select inti.tambah_hari_kerja((now() at time zone 'Asia/Jayapura')::date, 3)::text hk`);
  sama(k1.tenggat, hk);
  sama((await su(`select inti.tambah_hari_kerja('2027-12-17', 3)::text d`))[0].d, '2027-12-22', 'Jumat + 3 hari kerja = Rabu:');
  const [{ k2 }] = await sebagai(pengguna.pendamping.ktx,
    `select api_v1.catat_aduan('lisan', 'perilaku', 'Pengumpul datang terlambat terus', null, $1, '0812xxxx') k2`, [pt.id]);
  // Keuangan hanya melihat yang terkait bayar; pendamping melihat semua.
  const dk = await sebagai(K.ktx, `select kode, jenis, kode_struk from api_v1.daftar_aduan(null)`);
  harus(dk.some((x) => x.kode === k1.kode && x.kode_struk === a.isi.kode_struk) && !dk.some((x) => x.kode === k2.kode), JSON.stringify(dk));
  const dp = await sebagai(pengguna.pendamping.ktx, `select * from api_v1.daftar_aduan(null)`);
  const d1 = dp.find((x) => x.kode === k1.kode);
  harus(d1 && dp.some((x) => x.kode === k2.kode) && d1.status === 'baru' && !d1.lewat_tenggat, JSON.stringify(d1));
  sama(await galat(sebagai(K.ktx, `select api_v1.tindak_aduan($1, 'selesai', 'sudah dibayar kemarin')`, [d1.id])), 'izin_ditolak:aduan.kelola');
  await sebagai(pengguna.pendamping.ktx, `select api_v1.tindak_aduan($1, 'ditindaklanjuti', 'Diteruskan ke keuangan')`, [d1.id]);
  await sebagai(admin, `select api_v1.tindak_aduan($1, 'selesai', 'Sudah dibayar transfer 16/12')`, [d1.id]);
  await sebagai(admin, `select api_v1.tandai_aduan_berulang($1, true)`, [d1.id]);
  const [{ c }] = await sebagai(ANON, `select api_v1.cek_aduan($1) c`, [k1.kode.toLowerCase()]);
  sama([c.status, c.tindak.length, c.tindak[1].catatan], ['selesai', 2, 'Sudah dibayar transfer 16/12']);
  harus(!JSON.stringify(c).includes('Petani Mengadu'), 'cek aduan tanpa nama');
  // Lewat tenggat ditandai.
  await su(`update inti.aduan set tenggat = current_date - 1 where kode = '${k2.kode}'`);
  harus((await sebagai(admin, `select * from api_v1.daftar_aduan('baru')`)).find((x) => x.kode === k2.kode).lewat_tenggat, 'merah');
  harus(await galat(su(`delete from inti.aduan where kode = '${k2.kode}'`)), 'tidak bisa dihapus');
  // Pengaduan dari petani yang sedang masuk riwayat terhubung ke dirinya.
  const [{ m }] = await sebagai(DARI_IP('10.0.5.2'), `select api_v1.masuk_petani($1, '4321') m`, [a.isi.kode_struk]);
  await sebagai(DARI_IP('10.0.5.2'), `select api_v1.kirim_aduan('timbang', 'Timbangan pengumpul kurang tepat', null, null, $1)`, [m.token]);
  const [{ r }] = await sebagai(ANON, `select api_v1.riwayat_petani($1) r`, [m.token]);
  sama(r.aduan.length, 3, 'aduan petani (kode struk, lisan, dari sesi):');
  // Batas 5 pengaduan / jam per IP.
  for (let i = 0; i < 4; i++) await sebagai(ip, `select api_v1.kirim_aduan('lainnya', 'Pengaduan uji batas laju ${i}')`);
  const [{ z }] = await sebagai(ip, `select api_v1.kirim_aduan('lainnya', 'Pengaduan uji batas laju lagi') z`);
  sama(z.galat, 'terlalu_banyak_percobaan');
  const au = await sebagai(pengguna.pendamping.ktx, `select aksi from api_v1.baca_audit(200, null)`);
  harus(au.some((x) => x.aksi === 'tindak_aduan') && au.some((x) => x.aksi === 'catat_aduan'), 'pendamping melihat audit pengaduan');
});
await uji('18g katalog pembeli: permintaan -> bukti penawaran -> sepakat; kontak tidak bocor; laju dibatasi', async () => {
  const ip = DARI_IP('10.0.7.1'), A = pengguna.admin.ktx;
  const bulan = `(date_trunc('month', now()) + interval '2 months')::date`;
  const [{ r }] = await sebagai(ip, `select api_v1.kirim_permintaan('PT Rempah Uji', 'Belanda', 'beli@uji.example', 'cengkeh', 'A', 2000, ${bulan}, 'uji') r`);
  harus(/^PP[A-Z2-9]{8}$/.test(r.kode) && r.status === 'baru' && r.penawaran === null, JSON.stringify(r));
  sama(await galat(sebagai(ip, `select api_v1.kirim_permintaan('PT', 'NL', 'x@y.zz', 'cengkeh', 'A', 10, ${bulan})`)), 'input_tidak_valid:jumlah_kg');
  const [{ d }] = await sebagai(A, `select api_v1.daftar_permintaan(null) d`);
  const x = d.find((v) => v.kode === r.kode);
  sama(x.kontak, 'beli@uji.example');
  await sebagai(A, `select api_v1.tindak_permintaan($1, 'penawaran', 95000, current_date + 14, 'FOB Ambon')`, [x.id]);
  const [{ c }] = await sebagai(DARI_IP('10.0.7.2'), `select api_v1.cek_permintaan($1) c`, [r.kode.toLowerCase()]);
  harus(c.ada && c.status === 'penawaran' && Number(c.penawaran.nilai) === 190000000 && !c.penawaran.kedaluwarsa, JSON.stringify(c));
  harus(!JSON.stringify(c).includes('uji.example') && !('id' in c), 'kontak & id tidak publik');
  sama(await galat(sebagai(A, `select api_v1.tindak_permintaan($1, 'dihubungi')`, [x.id])), 'status_tidak_valid');
  await sebagai(A, `select api_v1.tindak_permintaan($1, 'sepakat')`, [x.id]);
  sama((await sebagai(ANON, `select api_v1.cek_permintaan($1) c`, [r.kode]))[0].c.status, 'sepakat');
  sama((await sebagai(ANON, `select api_v1.cek_permintaan('PPZZZZZZZZ') c`))[0].c, { ada: false });
  harus((await sebagai(ANON, `select api_v1.bukti_mutu() b`))[0].b.bulan !== undefined, 'bukti mutu');
  for (let i = 0; i < 4; i++) await sebagai(ip, `select api_v1.kirim_permintaan('PT Uji ${i}', 'NL', 'a@b.cd', 'pala', 'B', 100, ${bulan})`);
  sama((await sebagai(ip, `select api_v1.kirim_permintaan('PT Lagi', 'NL', 'a@b.cd', 'pala', 'B', 100, ${bulan}) z`))[0].z.galat, 'terlalu_banyak_percobaan');
});
await uji('18h balasan pembeli: kontak wajib cocok; terima -> admin sepakat; nego -> revisi; tolak -> batal; kedaluwarsa ditolak', async () => {
  const A = pengguna.admin.ktx;
  const bulan = `(date_trunc('month', now()) + interval '1 month')::date`;
  const buat = async (ip) => {
    const [{ r }] = await sebagai(DARI_IP(ip), `select api_v1.kirim_permintaan('PT Balas', 'Jepang', '+62 812-0000-9999', 'pala', 'A', 500, ${bulan}) r`);
    const [{ d }] = await sebagai(A, `select api_v1.daftar_permintaan(null) d`);
    const id = d.find((v) => v.kode === r.kode).id;
    await sebagai(A, `select api_v1.tindak_permintaan($1, 'penawaran', 120000, current_date + 7, 'CIF Osaka')`, [id]);
    return { kode: r.kode, id };
  };
  const balas = (kode, kontak, j, cat = null, h = null, ip = '10.0.8.1') =>
    sebagai(DARI_IP(ip), `select api_v1.balas_penawaran($1, $2, $3, $4, $5) b`, [kode, kontak, j, cat, h]).then((x) => x[0].b);
  // Terima
  const p1 = await buat('10.0.8.11');
  sama((await balas(p1.kode, 'orang@lain.id', 'terima')).galat, 'kontak_tidak_cocok');
  const t = await balas(p1.kode.toLowerCase(), '6281200009999', 'terima');
  harus(t.status === 'diterima' && t.balasan.jenis === 'terima' && t.balasan.dibalas_pada, JSON.stringify(t));
  sama(await galat(balas(p1.kode, '+62 812-0000-9999', 'tolak', 'berubah pikiran')), 'penawaran_tidak_bisa_dibalas');
  await sebagai(A, `select api_v1.tindak_permintaan($1, 'sepakat')`, [p1.id]);
  sama((await sebagai(ANON, `select api_v1.cek_permintaan($1) c`, [p1.kode]))[0].c.status, 'sepakat');
  // Nego -> revisi penawaran menghapus balasan aktif
  const p2 = await buat('10.0.8.12');
  sama(await galat(balas(p2.kode, '+62 812-0000-9999', 'nego')), 'alasan_wajib');
  const n = await balas(p2.kode, '+62 812-0000-9999', 'nego', 'Mohon harga 110 ribu', 110000);
  harus(n.status === 'nego' && Number(n.balasan.harga_diminta_per_kg) === 110000 && Number(n.penawaran.harga_per_kg) === 120000, JSON.stringify(n));
  await sebagai(A, `select api_v1.tindak_permintaan($1, 'penawaran', 115000, current_date + 7, null)`, [p2.id]);
  const c2 = (await sebagai(ANON, `select api_v1.cek_permintaan($1) c`, [p2.kode]))[0].c;
  harus(c2.status === 'penawaran' && c2.balasan === null && Number(c2.penawaran.harga_per_kg) === 115000, JSON.stringify(c2));
  harus(Number(c2.nego_sebelumnya?.harga_diminta_per_kg) === 110000 && c2.nego_sebelumnya.catatan === 'Mohon harga 110 ribu', 'nego sebelumnya tetap tampil');
  // Tolak
  sama((await balas(p2.kode, '+62 812-0000-9999', 'tolak', 'Sudah dapat pemasok lain')).status, 'batal');
  // Kedaluwarsa
  const p3 = await buat('10.0.8.13');
  await su(`update inti.permintaan_penawaran set berlaku_sampai = current_date - 1 where id = $1`, [p3.id]);
  sama(await galat(balas(p3.kode, '+62 812-0000-9999', 'terima')), 'penawaran_tidak_bisa_dibalas');
  // Kontak salah 5x per kode -> dikunci (IP berbeda-beda)
  for (let i = 0; i < 5; i++) await balas(p3.kode, 'salah@x.id', 'terima', null, null, `10.0.8.${30 + i}`);
  sama((await balas(p3.kode, '+62 812-0000-9999', 'terima', null, null, '10.0.8.50')).galat, 'terlalu_banyak_percobaan');
  const au = await sebagai(A, `select aksi from api_v1.baca_audit(300, null)`);
  harus(au.some((x) => x.aksi === 'balas_penawaran'), 'balasan pembeli tercatat di audit');
});
await uji('9l rantai audit tetap utuh setelah semua aktivitas Rilis 1', async () => {
  const [{ v }] = await sebagai(pengguna.pengurus.ktx, `select api_v1.verifikasi_audit() v`);
  harus(v.utuh, JSON.stringify(v));
});

// ---------------------------------------------------------------------------
console.log(`\n${lulus} lulus, ${gagal.length} gagal`);
for (const g of gagal) console.log(`  GAGAL ${g}`);
process.exit(gagal.length ? 1 : 0);
