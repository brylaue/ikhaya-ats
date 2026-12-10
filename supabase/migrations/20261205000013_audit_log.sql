-- Migration 011: Global audit log
-- Immutable append-only log of user actions across the platform.
-- No UPDATE/DELETE policies — records are write-once.

CREATE TABLE audit_log (
  id           uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  agency_id    uuid        NOT NULL REFERENCES agencies(id) ON DELETE CASCADE,
  user_id      uuid        REFERENCES users(id) ON DELETE SET NULL,
  action       text        NOT NULL,   -- e.g. "candidate.create", "job.status_change"
  entity_type  text        NOT NULL,   -- "candidate" | "job" | "contact" | "company" | ...
  entity_id    uuid,                   -- id of the affected row
  entity_label text,                   -- human-readable label at time of action
  metadata     jsonb       NOT NULL DEFAULT '{}',
  ip_address   inet,
  created_at   timestamptz NOT NULL DEFAULT now()
);

-- Indexes for common query patterns
CREATE INDEX audit_log_agency_id_idx    ON audit_log (agency_id, created_at DESC);
CREATE INDEX audit_log_user_id_idx      ON audit_log (user_id,   created_at DESC);
CREATE INDEX audit_log_entity_idx       ON audit_log (entity_type, entity_id, created_at DESC);
CREATE INDEX audit_log_action_idx       ON audit_log (agency_id, action, created_at DESC);

-- Row Level Security
ALTER TABLE audit_log ENABLE ROW LEVEL SECURITY;

-- Agency members can read their own agency's log
CREATE POLICY "agency members can read audit log"
  ON audit_log FOR SELECT
  USING (
    agency_id IN (
      SELECT agency_id FROM users WHERE id = auth.uid()
    )
  );

-- Any authenticated agency member can insert entries
CREATE POLICY "agency members can insert audit log"
  ON audit_log FOR INSERT
  WITH CHECK (
    agency_id IN (
      SELECT agency_id FROM users WHERE id = auth.uid()
    )
  );

-- No UPDATE or DELETE policies — audit log is immutable

-- ─── audit_events ─────────────────────────────────────────────────────────────
-- Security-event stream (API keys, impersonation, AI/resume actions, email
-- verification). Written by ~11 API routes but never created by a migration
-- before the 2026-12 consolidation, so every insert was silently failing.
-- agency_id is filled from the actor's users row when the caller omits it.

CREATE TABLE IF NOT EXISTS audit_events (
  id         uuid        PRIMARY KEY DEFAULT gen_random_uuid(),
  agency_id  uuid        REFERENCES agencies(id) ON DELETE CASCADE,
  actor_id   uuid        REFERENCES users(id)    ON DELETE SET NULL,
  action     text        NOT NULL,
  resource   text,
  metadata   jsonb       NOT NULL DEFAULT '{}',
  ts         timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS audit_events_agency_ts_idx ON audit_events (agency_id, ts DESC);
CREATE INDEX IF NOT EXISTS audit_events_actor_ts_idx  ON audit_events (actor_id, ts DESC);

CREATE OR REPLACE FUNCTION audit_events_fill_agency()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF NEW.agency_id IS NULL AND NEW.actor_id IS NOT NULL THEN
    SELECT agency_id INTO NEW.agency_id FROM users WHERE id = NEW.actor_id;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_events_fill_agency ON audit_events;
CREATE TRIGGER trg_audit_events_fill_agency
  BEFORE INSERT ON audit_events
  FOR EACH ROW EXECUTE FUNCTION audit_events_fill_agency();

ALTER TABLE audit_events ENABLE ROW LEVEL SECURITY;

-- Append-only from the client: members read their agency's events and may
-- only insert events attributed to themselves. No UPDATE/DELETE policies.
CREATE POLICY audit_events_select ON audit_events FOR SELECT
  USING (agency_id = current_agency_id());
CREATE POLICY audit_events_insert ON audit_events FOR INSERT
  WITH CHECK (actor_id = auth.uid());
