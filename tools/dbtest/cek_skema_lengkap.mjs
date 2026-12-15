// Memastikan supabase/pasang/01_skema_lengkap.sql bisa dipasang utuh di PostgreSQL kosong (PGlite + tiruan Supabase).
import { PGlite } from '@electric-sql/pglite';
import { readFileSync } from 'node:fs';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
const here = dirname(fileURLToPath(import.meta.url));
const db = new PGlite();
await db.exec(readFileSync(join(here, 'stub_supabase.sql'), 'utf8'));
await db.exec(readFileSync(join(here, '../../supabase/pasang/01_skema_lengkap.sql'), 'utf8'));
const { rows } = await db.query(`select (select count(*) from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname = 'api_v1') api,
  (select count(*) from inti.izin) izin, (select count(*) from inti.izin_peran) izin_peran`);
console.log('skema lengkap terpasang:', rows[0]);
