# Migrations

This folder is the **only** migration chain. `supabase db push` applies it in
filename order. Consolidated on 2026-12-05 from `ats-platform/packages/db/migrations`
(removed) — before that, only the first four files below had ever been deployed.

| Files | What they are |
|---|---|
| `20260508…_001` – `_003`, `_076` | Originally deployed core schema + embedding infra (already in the live DB's migration history). |
| `20261205000002` – `…075` | The feature migrations written Apr–May 2026, re-based onto the core schema. Several were rewritten so they apply cleanly; see the header comment in each touched file. `003_email_integration` and `005_per_job_pipeline_stages` were dropped — the core schema already contains them. |
| `20261205000100_schema_reconciliation` | Tables/columns the app uses that nothing created, and RLS for nine tables that had it off. |

## Verifying

The whole chain is replayed from an empty Postgres 16 + pgvector in CI-style
checks with a small Supabase shim (`auth`, `storage`, roles):

```bash
supabase db reset          # local Supabase stack, or:
psql "$DB" -f supabase/tests/rls-isolation.test.sql
```

`tools/colcheck.py` compares every `supabase.from(...)` query in the app against
the resulting schema and lists column/table mismatches.
