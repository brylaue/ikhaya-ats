-- ============================================================
-- Migration 002: Full vector search across all entity types
-- Upgrades candidates index, adds embeddings to jobs + clients,
-- adds HNSW indexes, unified search function + trigger helpers
-- ============================================================

-- ─── 1. Upgrade candidates: IVFFlat → HNSW ───────────────────────────────────
-- HNSW is faster for real-time inserts and doesn't require training size

DROP INDEX IF EXISTS candidates_embedding_idx;
DROP INDEX IF EXISTS candidates_embedding_hnsw_idx;

CREATE INDEX IF NOT EXISTS candidates_embedding_hnsw_idx ON candidates
  USING hnsw (embedding vector_cosine_ops)
  WITH (m = 16, ef_construction = 64);

-- ─── 2. Add embedding columns to jobs ────────────────────────────────────────

ALTER TABLE jobs
  ADD COLUMN IF NOT EXISTS embedding vector(1536),
  ADD COLUMN IF NOT EXISTS search_text TEXT GENERATED ALWAYS AS (
    coalesce(title, '') || ' ' ||
    coalesce(description, '') || ' ' ||
    coalesce(requirements, '') || ' ' ||
    coalesce(location, '')
  ) STORED;

CREATE INDEX IF NOT EXISTS jobs_embedding_hnsw_idx ON jobs
  USING hnsw (embedding vector_cosine_ops)
  WITH (m = 16, ef_construction = 64);

CREATE INDEX IF NOT EXISTS jobs_fulltext_idx ON jobs
  USING gin (to_tsvector('english',
    coalesce(title, '') || ' ' ||
    coalesce(description, '') || ' ' ||
    coalesce(requirements, '')
  ));

CREATE INDEX IF NOT EXISTS jobs_title_trgm_idx ON jobs
  USING gin (title gin_trgm_ops);

-- Sections 3–7 of the original migration (clients embeddings, embedding_jobs,
-- search_all/search_all_keyword, queue_embedding_job triggers) targeted the
-- pre-rename org/clients model. They are superseded by:
--   * 20260508224422_076_embedding_infrastructure.sql (embedding_jobs + triggers)
--   * 20261205000045_fix_search_all.sql (search_all + search_all_keyword on companies)
-- and were removed during the 2026-12 migration consolidation.
