-- ============================================================================
-- 2026-12 schema reconciliation
--
-- Closes the gaps found when the full migration chain was replayed from an
-- empty database for the first time:
--   1. Tables the app queries that no migration ever created (tags,
--      candidate_tags) and pipeline columns used by analytics.
--   2. Nine tables created with RLS disabled. On Supabase that exposes them to
--      anyone holding the public anon key, so every one of them is locked down
--      here.
-- ============================================================================

-- ─── 1. Tag library ──────────────────────────────────────────────────────────
-- Used by useTags / useCandidateTags (tag editor, candidate list filters,
-- merge dialog, skill normalisation). candidates.tags (text[]) stays as the
-- legacy free-form field.

CREATE TABLE IF NOT EXISTS tags (
  id          uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  agency_id   uuid        NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  name        text        NOT NULL,
  color       text        NOT NULL DEFAULT '#6366f1',
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (agency_id, name)
);

CREATE TABLE IF NOT EXISTS candidate_tags (
  candidate_id uuid        NOT NULL REFERENCES candidates(id) ON DELETE CASCADE,
  tag_id       uuid        NOT NULL REFERENCES tags(id)       ON DELETE CASCADE,
  created_at   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (candidate_id, tag_id)
);

CREATE INDEX IF NOT EXISTS candidate_tags_tag_idx ON candidate_tags (tag_id);

ALTER TABLE tags           ENABLE ROW LEVEL SECURITY;
ALTER TABLE candidate_tags ENABLE ROW LEVEL SECURITY;

CREATE POLICY tags_agency ON tags FOR ALL
  USING (agency_id = current_agency_id())
  WITH CHECK (agency_id = current_agency_id());

-- A candidate_tags row is visible/writable only when BOTH sides belong to the
-- caller's agency (prevents tagging another tenant's candidate with your tag).
CREATE POLICY candidate_tags_agency ON candidate_tags FOR ALL
  USING (
    EXISTS (SELECT 1 FROM candidates c WHERE c.id = candidate_id AND c.agency_id = current_agency_id())
  )
  WITH CHECK (
    EXISTS (SELECT 1 FROM candidates c WHERE c.id = candidate_id AND c.agency_id = current_agency_id())
    AND EXISTS (SELECT 1 FROM tags t WHERE t.id = tag_id AND t.agency_id = current_agency_id())
  );

-- ─── 2. Submission tracking on pipeline entries ──────────────────────────────
-- Read by /api/sla/submittal and /api/analytics/recruiter-ramp; written by the
-- submit-to-client flow.

ALTER TABLE candidate_pipeline_entries
  ADD COLUMN IF NOT EXISTS submitted_at timestamptz,
  ADD COLUMN IF NOT EXISTS submitted_by uuid REFERENCES users(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS cpe_submitted_by_idx
  ON candidate_pipeline_entries (submitted_by, submitted_at)
  WHERE submitted_at IS NOT NULL;

-- ─── 3. Lock down tables that were created without RLS ───────────────────────

-- Service-role only (super-admin routes, webhooks, cron). RLS on + no policy.
ALTER TABLE billing_events           ENABLE ROW LEVEL SECURITY;
ALTER TABLE support_tickets          ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant_provision_events  ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant_health_snapshots  ENABLE ROW LEVEL SECURITY;
ALTER TABLE tenant_storage_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE unsubscribe_tokens       ENABLE ROW LEVEL SECURITY;

-- SCC templates: platform templates (agency_id IS NULL) are readable by any
-- signed-in user; agency templates only by that agency.
ALTER TABLE scc_templates ENABLE ROW LEVEL SECURITY;
CREATE POLICY scc_templates_read ON scc_templates FOR SELECT
  TO authenticated
  USING (agency_id IS NULL OR agency_id = current_agency_id());
CREATE POLICY scc_templates_write ON scc_templates FOR ALL
  TO authenticated
  USING (agency_id = current_agency_id())
  WITH CHECK (agency_id = current_agency_id());

-- Experiments are resolved per request with the user's session
-- (/api/experiments/[key]); admin CRUD goes through the service role.
ALTER TABLE experiments            ENABLE ROW LEVEL SECURITY;
ALTER TABLE experiment_assignments ENABLE ROW LEVEL SECURITY;

CREATE POLICY experiments_read ON experiments FOR SELECT
  TO authenticated
  USING (true);

CREATE POLICY experiment_assignments_own_read ON experiment_assignments FOR SELECT
  TO authenticated
  USING (agency_id = current_agency_id() AND (user_id IS NULL OR user_id = auth.uid()));
CREATE POLICY experiment_assignments_own_insert ON experiment_assignments FOR INSERT
  TO authenticated
  WITH CHECK (agency_id = current_agency_id() AND (user_id IS NULL OR user_id = auth.uid()));

-- ─── 4. Columns the app reads/writes that no migration created ───────────────
-- Found with tools/colcheck.py (static check of every supabase-js query against
-- the replayed schema). Only fields with several call sites and an obvious
-- meaning are added here; one-off mismatches were fixed in the app code.

ALTER TABLE candidates
  ADD COLUMN IF NOT EXISTS summary          text,
  ADD COLUMN IF NOT EXISTS headline         text,
  ADD COLUMN IF NOT EXISTS alt_email        text,
  ADD COLUMN IF NOT EXISTS avatar_url       text,
  ADD COLUMN IF NOT EXISTS owner_id         uuid REFERENCES users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS last_activity_at timestamptz,
  ADD COLUMN IF NOT EXISTS custom_fields    jsonb NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS full_name        text GENERATED ALWAYS AS
    (btrim(coalesce(first_name, '') || ' ' || coalesce(last_name, ''))) STORED;

CREATE INDEX IF NOT EXISTS candidates_owner_idx ON candidates (agency_id, owner_id);

ALTER TABLE placements
  ADD COLUMN IF NOT EXISTS placed_at        timestamptz NOT NULL DEFAULT now(),
  ADD COLUMN IF NOT EXISTS currency         text        NOT NULL DEFAULT 'USD',
  ADD COLUMN IF NOT EXISTS invoice_status   text        NOT NULL DEFAULT 'pending'
                           CHECK (invoice_status IN ('pending','invoiced','partial','paid')),
  ADD COLUMN IF NOT EXISTS invoice_number   text,
  ADD COLUMN IF NOT EXISTS invoiced_at      timestamptz,
  ADD COLUMN IF NOT EXISTS amount_collected numeric(12,2),
  ADD COLUMN IF NOT EXISTS is_falloff       boolean     NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS ended_at         timestamptz;

CREATE INDEX IF NOT EXISTS placements_agency_placed_idx ON placements (agency_id, placed_at DESC);

-- Timeline summary text (written by manual activity log, MCP add_note, portal).
ALTER TABLE activities
  ADD COLUMN IF NOT EXISTS summary text;

-- Sync diagnostics payload (written by the email sync workers).
ALTER TABLE sync_events
  ADD COLUMN IF NOT EXISTS detail jsonb;

-- candidate_email_links is filtered by agency in 7 places but had no agency_id;
-- derive it from the linked message so callers can't get it wrong.
ALTER TABLE candidate_email_links
  ADD COLUMN IF NOT EXISTS agency_id uuid REFERENCES agencies(id) ON DELETE CASCADE;

CREATE OR REPLACE FUNCTION candidate_email_links_fill_agency()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.agency_id IS NULL THEN
    SELECT agency_id INTO NEW.agency_id FROM email_messages WHERE id = NEW.message_id;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_candidate_email_links_fill_agency ON candidate_email_links;
CREATE TRIGGER trg_candidate_email_links_fill_agency
  BEFORE INSERT ON candidate_email_links
  FOR EACH ROW EXECUTE FUNCTION candidate_email_links_fill_agency();

UPDATE candidate_email_links l
   SET agency_id = m.agency_id
  FROM email_messages m
 WHERE m.id = l.message_id AND l.agency_id IS NULL;

CREATE INDEX IF NOT EXISTS candidate_email_links_agency_idx ON candidate_email_links (agency_id);

-- Account ownership (book-of-business transfer), recruiter start date (ramp
-- analytics) and placement fee basis.
ALTER TABLE companies  ADD COLUMN IF NOT EXISTS owner_id uuid REFERENCES users(id) ON DELETE SET NULL;
ALTER TABLE users      ADD COLUMN IF NOT EXISTS hired_at date;
ALTER TABLE placements ADD COLUMN IF NOT EXISTS fee_type text;
