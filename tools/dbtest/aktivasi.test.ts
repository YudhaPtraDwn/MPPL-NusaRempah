// Uji logika Edge Function `aktivasi` dengan dependensi tiruan.
//   node --test aktivasi.test.ts   (Node >= 22.18: type stripping bawaan)
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { prosesAktivasi, type Deps } from '../../supabase/functions/aktivasi/logika.ts';

function tiruan(tukar: Record<string, unknown> | Error, opsi: { buat?: 'dibuat' | 'sudah_ada' | Error } = {}) {
  const log: string[] = [];
  const deps: Deps = {
    async tukarKode(a) {
      log.push(`tukar:${a.kanal}:${a.idPerangkat ?? '-'}:${a.noHp ?? '-'}`);
      if (tukar instanceof Error) throw tukar;
      return tukar;
    },
    async buatAkun(id, email) {
      log.push(`buat:${id}:${email}`);
      if (opsi.buat instanceof Error) throw opsi.buat;
      return opsi.buat ?? 'dibuat';
    },
    async ubahSandi(uid) {
      log.push(`sandi:${uid}`);
    },
    async tautkanAuth(p, uid, kanal) {
      log.push(`tautkan:${p}:${uid}:${kanal}`);
    },
    acak: () => 'RAHASIA-ACAK',
  };
  return { deps, log };
}
const P = '11111111-2222-3333-4444-555555555555';
const EMAIL = `${P}@pengguna.nusarempah.invalid`;
const okAplikasi = { pengguna_id: P, auth_uid: null, auth_id_baru: P, email: EMAIL, peran: ['pengumpul'], kanal: 'aplikasi', perangkat_id: 'dev-1' };
const bodyAplikasi = { kode: 'ABCD-EFGH', kanal: 'aplikasi', id_perangkat: 'android-123456', model: 'Redmi', versi_app: '0.1.0' };

test('aktivasi pertama aplikasi: tukar dulu, buat akun id=pengguna, tautkan, kembalikan rahasia', async () => {
  const { deps, log } = tiruan(okAplikasi);
  const h = await prosesAktivasi(bodyAplikasi, deps);
  assert.equal(h.status, 200);
  assert.deepEqual(log, [`tukar:aplikasi:android-123456:-`, `buat:${P}:${EMAIL}`, `tautkan:${P}:${P}:aplikasi`]);
  assert.equal(h.isi.rahasia, 'RAHASIA-ACAK');
  assert.equal(h.isi.perangkat_id, 'dev-1');
});

test('aktivasi ulang (ganti HP): hanya ganti sandi', async () => {
  const { deps, log } = tiruan({ ...okAplikasi, auth_uid: P });
  const h = await prosesAktivasi(bodyAplikasi, deps);
  assert.equal(h.status, 200);
  assert.deepEqual(log.slice(1), [`sandi:${P}`]);
});

test('akun auth sudah ada dari percobaan terputus: ganti sandi lalu tautkan', async () => {
  const { deps, log } = tiruan(okAplikasi, { buat: 'sudah_ada' });
  assert.equal((await prosesAktivasi(bodyAplikasi, deps)).status, 200);
  assert.deepEqual(log.slice(1), [`buat:${P}:${EMAIL}`, `sandi:${P}`, `tautkan:${P}:${P}:aplikasi`]);
});

test('web memakai kata sandi pengguna, akun auth web terpisah, nomor HP diteruskan, tanpa rahasia', async () => {
  const W = 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
  const { deps, log } = tiruan({ ...okAplikasi, peran: ['keuangan'], kanal: 'web', perangkat_id: null,
                                 auth_id_baru: W, email: '6281211112222@web.nusarempah.invalid' });
  const h = await prosesAktivasi({ kode: 'ABCD-EFGH', kanal: 'web', kata_sandi: 'kopi-cengkeh-2027', no_hp: '081211112222' }, deps);
  assert.equal(h.status, 200);
  assert.equal('rahasia' in h.isi, false);
  assert.equal(h.isi.email, '6281211112222@web.nusarempah.invalid');
  assert.deepEqual(log, ['tukar:web:-:081211112222', `buat:${W}:6281211112222@web.nusarempah.invalid`, `tautkan:${P}:${W}:web`]);
});

test('isi QR "NR1:XXXX-XXXX" diteruskan utuh (awalan dibuang di DB)', async () => {
  const { deps } = tiruan(okAplikasi);
  const h = await prosesAktivasi({ ...bodyAplikasi, kode: 'NR1:ABCD-EFGH' }, deps);
  assert.equal(h.status, 200);
});

test('validasi input sebelum kode ditukar', async () => {
  for (const [body, galat] of [
    [null, 'input_tidak_valid:json'],
    [{ kode: 'AB', kanal: 'aplikasi', id_perangkat: 'android-123456' }, 'input_tidak_valid:kode'],
    [{ kode: 'ABCD-EFGH', kanal: 'sms' }, 'input_tidak_valid:kanal'],
    [{ kode: 'ABCD-EFGH', kanal: 'aplikasi' }, 'input_tidak_valid:id_perangkat'],
    [{ kode: 'ABCD-EFGH', kanal: 'web', kata_sandi: 'pendek' }, 'input_tidak_valid:kata_sandi'],
    [{ kode: 'ABCD-EFGH', kanal: 'web', kata_sandi: 'é'.repeat(40) }, 'input_tidak_valid:kata_sandi'],
  ] as const) {
    const { deps, log } = tiruan(okAplikasi);
    const h = await prosesAktivasi(body, deps);
    assert.equal(h.status, 400, JSON.stringify(body));
    assert.equal(h.isi.galat, galat);
    assert.equal(log.length, 0, 'kode tidak boleh tersentuh');
  }
});

test('galat dari DB dipetakan ke status HTTP', async () => {
  for (const [r, status, galat] of [
    [{ galat: 'kode_tidak_valid' }, 400, 'kode_tidak_valid'],
    [{ galat: 'terlalu_banyak_percobaan' }, 429, 'terlalu_banyak_percobaan'],
    [{ galat: 'kanal_tidak_sesuai', kanal: 'web' }, 409, 'kanal_tidak_sesuai'],
    [new Error('input_tidak_valid:id_perangkat'), 400, 'input_tidak_valid:id_perangkat'],
    [new Error('koneksi putus'), 500, 'galat_server'],
  ] as const) {
    const { deps } = tiruan(r as Record<string, unknown> | Error);
    const h = await prosesAktivasi(bodyAplikasi, deps);
    assert.equal(h.status, status);
    assert.equal(h.isi.galat, galat);
  }
});

test('gagal membuat akun setelah kode terpakai: minta kode baru, tanpa membocorkan detail', async () => {
  const { deps } = tiruan(okAplikasi, { buat: new Error('rahasia internal') });
  const h = await prosesAktivasi(bodyAplikasi, deps);
  assert.equal(h.status, 500);
  assert.equal(h.isi.galat, 'aktivasi_tidak_selesai');
  assert.equal(JSON.stringify(h.isi).includes('rahasia internal'), false);
});
