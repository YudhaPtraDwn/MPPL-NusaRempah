// Edge Function `aktivasi` (Deno, Supabase). Satu-satunya tempat kunci
// service role dipakai; kunci itu hanya ada di server Supabase.
//
// POST /functions/v1/aktivasi
//   aplikasi: { kode, kanal: "aplikasi", id_perangkat, no_hp?, model?, versi_app? }
//   web:      { kode, kanal: "web", kata_sandi, no_hp }
//   no_hp wajib untuk kode jarak jauh; kode QR (tatap muka) tidak membutuhkannya.
import { createClient } from 'npm:@supabase/supabase-js@2';
import { prosesAktivasi } from './logika.ts';

const url = Deno.env.get('SUPABASE_URL')!;
const kunci = Deno.env.get('NR_SERVICE_ROLE_KEY') ?? Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const admin = createClient(url, kunci, {
  auth: { persistSession: false, autoRefreshToken: false },
  db: { schema: 'api_v1' },
});

const CORS = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};
const json = (status: number, isi: unknown) =>
  new Response(JSON.stringify(isi), { status, headers: { ...CORS, 'Content-Type': 'application/json' } });

const base64url = (b: Uint8Array) => btoa(String.fromCharCode(...b)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return json(405, { galat: 'metode_tidak_didukung' });
  let body: unknown;
  try {
    body = await req.json();
  } catch {
    return json(400, { galat: 'input_tidak_valid:json' });
  }

  const hasil = await prosesAktivasi(body, {
    async tukarKode(a) {
      const { data, error } = await admin.rpc('tukar_kode_aktivasi', {
        p_kode: a.kode, p_kanal: a.kanal, p_no_hp: a.noHp, p_id_perangkat: a.idPerangkat, p_model: a.model, p_versi_app: a.versiApp,
      });
      if (error) throw new Error(error.message);
      return data as Record<string, unknown>;
    },
    async buatAkun(id, email, sandi) {
      const { error } = await admin.auth.admin.createUser({
        id, email, password: sandi, email_confirm: true, app_metadata: { pengguna_id: id },
      });
      if (!error) return 'dibuat';
      if (error.code === 'email_exists' || error.code === 'user_already_exists') return 'sudah_ada';
      throw error;
    },
    async ubahSandi(uid, sandi) {
      const { error } = await admin.auth.admin.updateUserById(uid, { password: sandi });
      if (error) throw error;
    },
    async tautkanAuth(penggunaId, uid, kanal) {
      const { error } = await admin.rpc('tautkan_auth', { p_pengguna_id: penggunaId, p_auth_uid: uid, p_kanal: kanal });
      if (error) throw new Error(error.message);
    },
    acak: () => base64url(crypto.getRandomValues(new Uint8Array(32))),
  });

  if (hasil.status >= 500) console.error('aktivasi gagal', hasil.isi.galat);
  return json(hasil.status, hasil.isi);
});
