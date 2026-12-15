// Menggabungkan semua migrasi (urut nama) menjadi supabase/pasang/01_skema_lengkap.sql.
// Jalankan dari akar repo: node tools/pasang/gabung_skema.mjs
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const dir = 'supabase/migrations';
const berkas = readdirSync(dir).filter((f) => f.endsWith('.sql')).sort();
let isi = '-- DIBUAT OTOMATIS dari supabase/migrations (semua berkas, urut nama). Jangan diubah manual.\n'
  + '-- Tempel seluruh isi file ini di SQL Editor Supabase, lalu Run. Cukup sekali di proyek baru.\n'
  + '-- Dibuat ulang dengan: node tools/pasang/gabung_skema.mjs\n';
for (const f of berkas) isi += `\n-- ===== migrations\\${f} =====\n` + readFileSync(join(dir, f), 'utf8').replace(/\r\n/g, '\n').trimEnd() + '\n';
writeFileSync('supabase/pasang/01_skema_lengkap.sql', isi);
console.log(`${berkas.length} migrasi digabung -> supabase/pasang/01_skema_lengkap.sql`);
