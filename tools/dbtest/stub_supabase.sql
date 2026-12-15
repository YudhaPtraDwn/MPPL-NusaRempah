-- Tiruan minimum lingkungan Supabase untuk pengujian lokal di PGlite.
-- Di Supabase asli semua ini sudah ada; berkas ini TIDAK ikut dipasang.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin;

create schema auth;
grant usage on schema auth to anon, authenticated, service_role;

-- Sama seperti Supabase: membaca klaim `sub` dari JWT yang diset PostgREST.
create function auth.uid() returns uuid language sql stable as $$
  select nullif(nullif(current_setting('request.jwt.claims', true), '')::jsonb ->> 'sub', '')::uuid
$$;
grant execute on function auth.uid() to anon, authenticated, service_role;
