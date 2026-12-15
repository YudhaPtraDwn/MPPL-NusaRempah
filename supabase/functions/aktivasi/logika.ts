// Logika aktivasi akun (murni, tanpa I/O langsung) supaya bisa diuji di Node.
// Alur: tukar kode sekali pakai (atomik di DB) -> buat/ubah akun Supabase Auth
// -> tautkan ke inti.pengguna. Satu akun auth per kanal (HP / web); ID dan
// email akun ditentukan basis data supaya percobaan ulang aman. Kode ditukar LEBIH DULU supaya dua permintaan
// bersamaan dengan kode yang sama tidak saling menimpa kata sandi.

export type Kanal = 'aplikasi' | 'web';

export interface Deps {
  tukarKode(a: { kode: string; kanal: Kanal; noHp: string | null; idPerangkat: string | null; model: string | null; versiApp: string | null }): Promise<Record<string, unknown>>;
  /** Membuat akun auth dengan id tetap dari DB. 'sudah_ada' bila id/email sudah terdaftar. */
  buatAkun(id: string, email: string, sandi: string): Promise<'dibuat' | 'sudah_ada'>;
  ubahSandi(uid: string, sandi: string): Promise<void>;
  tautkanAuth(penggunaId: string, uid: string, kanal: Kanal): Promise<void>;
  /** 32 byte acak, base64url. */
  acak(): string;
}

export interface Hasil {
  status: number;
  isi: Record<string, unknown>;
}

const teks = (v: unknown, min: number, maks: number): string | null =>
  typeof v === 'string' && v.trim().length >= min && v.length <= maks ? v.trim() : null;

const tolak = (status: number, galat: string, lain: Record<string, unknown> = {}): Hasil => ({ status, isi: { galat, ...lain } });

export async function prosesAktivasi(body: unknown, deps: Deps): Promise<Hasil> {
  if (typeof body !== 'object' || body === null) return tolak(400, 'input_tidak_valid:json');
  const b = body as Record<string, unknown>;

  // Isi QR berbentuk "NR1:XXXX-XXXX"; awalan dibuang di DB.
  const kode = teks(b.kode, 8, 24);
  if (!kode) return tolak(400, 'input_tidak_valid:kode');
  const kanal = b.kanal;
  if (kanal !== 'aplikasi' && kanal !== 'web') return tolak(400, 'input_tidak_valid:kanal');

  let idPerangkat: string | null = null;
  let sandiWeb: string | null = null;
  if (kanal === 'aplikasi') {
    idPerangkat = teks(b.id_perangkat, 8, 200);
    if (!idPerangkat) return tolak(400, 'input_tidak_valid:id_perangkat');
  } else {
    // Batas 72 byte mengikuti bcrypt yang dipakai Supabase Auth.
    sandiWeb = typeof b.kata_sandi === 'string' && b.kata_sandi.length >= 10 && new TextEncoder().encode(b.kata_sandi).length <= 72
      ? b.kata_sandi : null;
    if (!sandiWeb) return tolak(400, 'input_tidak_valid:kata_sandi');
  }
  // Wajib untuk kode jarak jauh (diperiksa di DB); kode QR tidak butuh.
  const noHp = teks(b.no_hp, 8, 20);
  const model = teks(b.model, 1, 80);
  const versiApp = teks(b.versi_app, 1, 20);

  let r: Record<string, unknown>;
  try {
    r = await deps.tukarKode({ kode, kanal, noHp, idPerangkat, model, versiApp });
  } catch (e) {
    const pesan = e instanceof Error ? e.message : String(e);
    if (pesan.startsWith('input_tidak_valid:')) return tolak(400, pesan);
    return tolak(500, 'galat_server');
  }
  if (r.galat === 'kode_tidak_valid') return tolak(400, 'kode_tidak_valid');
  if (r.galat === 'terlalu_banyak_percobaan') return tolak(429, 'terlalu_banyak_percobaan');
  if (r.galat === 'kanal_tidak_sesuai') return tolak(409, 'kanal_tidak_sesuai', { kanal: r.kanal });
  if (r.galat) return tolak(500, 'galat_server');

  const penggunaId = String(r.pengguna_id);
  const email = String(r.email);
  const idBaru = String(r.auth_id_baru);
  const sandi = kanal === 'aplikasi' ? deps.acak() : sandiWeb!;

  try {
    if (r.auth_uid) {
      await deps.ubahSandi(String(r.auth_uid), sandi);
    } else {
      if ((await deps.buatAkun(idBaru, email, sandi)) === 'sudah_ada') {
        // Percobaan sebelumnya berhenti setelah akun dibuat: lanjutkan dengan aman.
        await deps.ubahSandi(idBaru, sandi);
      }
      await deps.tautkanAuth(penggunaId, idBaru, kanal);
    }
  } catch {
    // Kode sudah terpakai; admin perlu menerbitkan kode baru.
    return tolak(500, 'aktivasi_tidak_selesai', { pesan: 'Minta kode aktivasi baru ke admin koperasi.' });
  }

  return {
    status: 200,
    isi: {
      email,
      pengguna_id: penggunaId,
      peran: r.peran,
      kanal,
      perangkat_id: r.perangkat_id ?? null,
      // Rahasia perangkat hanya untuk aplikasi; disimpan di Android Keystore, tidak pernah ditampilkan.
      ...(kanal === 'aplikasi' ? { rahasia: sandi } : {}),
    },
  };
}
