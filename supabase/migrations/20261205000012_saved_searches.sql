-- Migration 010: Saved searches
-- Stores candidate search filters + alert preferences per recruiter.
-- Alerts are processed by a cron job that compares current results against
-- the saved result_count and fires notifications for new matches.

-- The core schema already creates saved_searches (with a `filters` jsonb column).
-- Add the alerting columns the app uses on top of it.
ALTER TABLE saved_searches
  ADD COLUMN IF NOT EXISTS status_filter   text        NOT NULL DEFAULT 'all',
  ADD COLUMN IF NOT EXISTS source_filter   text        NOT NULL DEFAULT 'all',
  ADD COLUMN IF NOT EXISTS alerts_enabled  boolean     NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS alert_frequency text        NOT NULL DEFAULT 'daily'
                              CHECK (alert_frequency IN ('instant', 'daily', 'weekly')),
  ADD COLUMN IF NOT EXISTS last_alerted_at timestamptz;

-- Indexes
CREATE INDEX IF NOT EXISTS saved_searches_user_id_idx   ON saved_searches (user_id);
CREATE INDEX IF NOT EXISTS saved_searches_agency_id_idx ON saved_searches (agency_id);
CREATE INDEX IF NOT EXISTS saved_searches_alerts_idx    ON saved_searches (agency_id, alerts_enabled)
  WHERE alerts_enabled = true;

-- Auto-update updated_at
CREATE OR REPLACE FUNCTION update_saved_searches_updated_at()
RETURNS TRIGGER LANGUAGE plpgsql AS $$
BEGIN NEW.updated_at = now(); RETURN NEW; END; $$;

DROP TRIGGER IF EXISTS saved_searches_updated_at ON saved_searches;
CREATE TRIGGER saved_searches_updated_at
  BEFORE UPDATE ON saved_searches
  FOR EACH ROW EXECUTE FUNCTION update_saved_searches_updated_at();

-- Row Level Security
ALTER TABLE saved_searches ENABLE ROW LEVEL SECURITY;

-- Saved searches are personal: replace the core schema's agency-wide policies
-- with owner-only policies (still pinned to the caller's agency).
DROP POLICY IF EXISTS saved_searches_select ON saved_searches;
DROP POLICY IF EXISTS saved_searches_insert ON saved_searches;
DROP POLICY IF EXISTS saved_searches_update ON saved_searches;
DROP POLICY IF EXISTS saved_searches_delete ON saved_searches;

CREATE POLICY saved_searches_select ON saved_searches FOR SELECT
  USING (user_id = auth.uid() AND agency_id = current_agency_id());
CREATE POLICY saved_searches_insert ON saved_searches FOR INSERT
  WITH CHECK (user_id = auth.uid() AND agency_id = current_agency_id());
CREATE POLICY saved_searches_update ON saved_searches FOR UPDATE
  USING (user_id = auth.uid() AND agency_id = current_agency_id())
  WITH CHECK (user_id = auth.uid() AND agency_id = current_agency_id());
CREATE POLICY saved_searches_delete ON saved_searches FOR DELETE
  USING (user_id = auth.uid() AND agency_id = current_agency_id());
