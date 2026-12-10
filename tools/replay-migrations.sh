#!/usr/bin/env bash
# Replay supabase/migrations against a throwaway Postgres (16+, with pgvector)
# using a minimal Supabase shim, then run tools/colcheck.py against the result.
#
#   PGHOST=localhost PGPORT=5432 PGUSER=postgres tools/replay-migrations.sh
#   (standard libpq env vars; the user needs CREATE DATABASE)
#
# Exits non-zero on the first migration that fails, on any public table without
# RLS, or on any app query that references a missing table/column.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DB="replay_$$"
psql -d postgres -qc "CREATE DATABASE $DB"
trap 'psql -d postgres -qc "DROP DATABASE IF EXISTS $DB" >/dev/null' EXIT
URL="$DB"
psql -d "$URL" -q -v ON_ERROR_STOP=1 <<'SQL'
DO $$ BEGIN CREATE ROLE anon NOLOGIN; CREATE ROLE authenticated NOLOGIN; CREATE ROLE service_role NOLOGIN BYPASSRLS;
EXCEPTION WHEN duplicate_object THEN NULL; END $$;
CREATE SCHEMA auth; CREATE SCHEMA extensions; CREATE SCHEMA storage;
CREATE EXTENSION IF NOT EXISTS pgcrypto WITH SCHEMA extensions;
CREATE TABLE auth.users (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), email text,
  raw_user_meta_data jsonb DEFAULT '{}', raw_app_meta_data jsonb DEFAULT '{}', created_at timestamptz DEFAULT now());
CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub', true),'')::uuid $$;
CREATE FUNCTION auth.role() RETURNS text LANGUAGE sql STABLE AS $$ SELECT current_setting('request.jwt.claim.role', true) $$;
CREATE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $$ SELECT coalesce(nullif(current_setting('request.jwt.claims', true),''),'{}')::jsonb $$;
CREATE TABLE storage.buckets (id text PRIMARY KEY, name text, public boolean DEFAULT false, file_size_limit bigint, allowed_mime_types text[]);
CREATE TABLE storage.objects (id uuid PRIMARY KEY DEFAULT gen_random_uuid(), bucket_id text, name text, owner uuid, metadata jsonb);
CREATE FUNCTION storage.foldername(name text) RETURNS text[] LANGUAGE sql AS $$ SELECT string_to_array(name,'/') $$;
GRANT USAGE ON SCHEMA public, auth, extensions TO anon, authenticated, service_role;
SQL
psql -d "$URL" -qc "ALTER DATABASE $DB SET search_path = public, extensions"
for f in "$ROOT"/supabase/migrations/*.sql; do
  psql -d "$URL" -q -1 -v ON_ERROR_STOP=1 -f "$f" >/dev/null 2>&1 || { echo "FAILED: $(basename "$f")"; psql -d "$URL" -q -1 -v ON_ERROR_STOP=1 -f "$f" 2>&1 | grep ERROR | head -3; exit 1; }
done
echo "migrations: OK ($(ls "$ROOT"/supabase/migrations/*.sql | wc -l) files)"
NORLS=$(psql -d "$URL" -tAc "select string_agg(tablename,' ') from pg_tables where schemaname='public' and not rowsecurity")
[ -z "$NORLS" ] || { echo "Tables without RLS: $NORLS"; exit 1; }
echo "rls: OK"
psql -d "$URL" -tA -F $'\t' -c "select table_name, column_name from information_schema.columns where table_schema='public'" > /tmp/schema.$$.tsv
python3 "$ROOT/tools/colcheck.py" "$ROOT/ats-platform/apps/web" /tmp/schema.$$.tsv | tee /tmp/colcheck.$$.txt
N=$(wc -l < /tmp/colcheck.$$.txt)
echo "colcheck: $N query/schema mismatches"
[ "$N" -eq 0 ] || exit 1
