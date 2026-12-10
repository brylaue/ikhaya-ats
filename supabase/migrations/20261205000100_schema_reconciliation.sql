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
  category    text        NOT NULL DEFAULT 'custom'
              CHECK (category IN ('skills','industries','sources','custom')),
  color       text        NOT NULL DEFAULT '#6366f1',
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (agency_id, category, name)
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

-- Agency brand colour for branded résumé exports.
ALTER TABLE agencies ADD COLUMN IF NOT EXISTS brand_color text;

-- ─── 5. Client portal submission fields ──────────────────────────────────────
-- What the client sees for a submitted candidate and their latest decision.
-- Written by the recruiter (note/score) and by /api/portal/[slug] (decision);
-- the full decision trail is in portal_feedback.
ALTER TABLE candidate_pipeline_entries
  ADD COLUMN IF NOT EXISTS recruiter_note         text,
  ADD COLUMN IF NOT EXISTS score                  smallint CHECK (score BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS client_decision        text CHECK (client_decision IN ('advance','hold','pass')),
  ADD COLUMN IF NOT EXISTS client_decision_reason text,
  ADD COLUMN IF NOT EXISTS client_decision_note   text,
  ADD COLUMN IF NOT EXISTS client_decided_at      timestamptz;

-- ─── 6. Privilege-escalation fixes on users / agencies ───────────────────────
-- users_self_update let any signed-in user UPDATE their own row with any
-- values — including role = 'owner' or another agency's agency_id.
-- agency_self_update let any member rewrite plan, Stripe and feature fields.
-- Onboarding now creates these rows server-side (/api/onboarding), so the
-- browser no longer needs INSERT on either table.

-- users: role / agency / activation changes need an owner or admin of the
-- same agency, can't move anyone to another agency, and only an owner can
-- grant 'owner'. Service-role and migration code is unaffected.
-- SECURITY INVOKER on purpose: current_user must be the caller's role
-- (inside a definer function it is always the owner, which skipped the guard).
CREATE OR REPLACE FUNCTION users_guard_privileged_columns()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = public AS $$
DECLARE
  caller_role text;
BEGIN
  IF current_user NOT IN ('authenticated', 'anon') THEN
    RETURN NEW;
  END IF;

  IF NEW.agency_id IS DISTINCT FROM OLD.agency_id AND NEW.agency_id IS NOT NULL THEN
    RAISE EXCEPTION 'users.agency_id cannot be changed from the client' USING ERRCODE = '42501';
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role
     OR NEW.is_active IS DISTINCT FROM OLD.is_active
     OR NEW.agency_id IS DISTINCT FROM OLD.agency_id THEN
    SELECT role INTO caller_role FROM users WHERE id = auth.uid() AND agency_id = OLD.agency_id;
    IF caller_role IS NULL OR caller_role NOT IN ('owner', 'admin') THEN
      RAISE EXCEPTION 'only agency owners/admins can change role or membership' USING ERRCODE = '42501';
    END IF;
    IF NEW.role = 'owner' AND OLD.role IS DISTINCT FROM 'owner' AND caller_role <> 'owner' THEN
      RAISE EXCEPTION 'only an owner can grant the owner role' USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_users_guard_privileged_columns ON users;
CREATE TRIGGER trg_users_guard_privileged_columns
  BEFORE UPDATE ON users
  FOR EACH ROW EXECUTE FUNCTION users_guard_privileged_columns();

DROP POLICY IF EXISTS users_agency_insert ON users;

-- agencies: owners/admins only, and only profile/branding columns.
DROP POLICY IF EXISTS agency_self_update ON agencies;
CREATE POLICY agency_admin_update ON agencies FOR UPDATE
  TO authenticated
  USING (
    id = current_agency_id()
    AND EXISTS (SELECT 1 FROM users WHERE id = auth.uid() AND agency_id = agencies.id AND role IN ('owner','admin'))
  )
  WITH CHECK (id = current_agency_id());

REVOKE INSERT, UPDATE, DELETE ON agencies FROM anon, authenticated;
GRANT UPDATE (name, legal_name, domain, website, logo_url, brand_color, support_email,
              mailing_address, can_spam_address, ai_transparency_enabled, portal_domain)
  ON agencies TO authenticated;

-- ─── 7. RLS helper + signup provisioning ─────────────────────────────────────
-- 002_security_hardening revoked EXECUTE on current_agency_id() from
-- `authenticated`. Nearly every RLS policy calls it, so every signed-in query
-- failed with "permission denied for function current_agency_id". It only
-- returns the caller's own agency, so granting it back is safe.
-- Re-assert the definer version (an invoker copy would recurse through the
-- users RLS policy). Deactivated members (Settings → Team → Remove) resolve to
-- no agency, so they lose access everywhere RLS applies.
CREATE OR REPLACE FUNCTION public.current_agency_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = ''
AS $$
  SELECT agency_id FROM public.users WHERE id = auth.uid() AND is_active IS NOT FALSE;
$$;
GRANT EXECUTE ON FUNCTION public.current_agency_id() TO authenticated;

-- Triggers that fire while handle_new_auth_user() (search_path '') inserts an
-- agency referenced unqualified tables, so every signup failed.
ALTER FUNCTION public.create_default_retention_policy() SET search_path = public;
ALTER FUNCTION public.seed_default_processing_records() SET search_path = public;

-- New auth users: if a pending team invitation matches their email, join that
-- agency with the invited role (and mark the invite accepted). Otherwise
-- provision a new agency they own — the previous behaviour, which also ran for
-- invitees and gave every invited teammate a stray agency of their own.
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
  v_agency_id UUID;
  v_invite    RECORD;
BEGIN
  IF EXISTS (SELECT 1 FROM public.users WHERE email = NEW.email) THEN
    UPDATE public.users SET id = NEW.id WHERE email = NEW.email AND id != NEW.id;
    RETURN NEW;
  END IF;

  SELECT id, agency_id, role INTO v_invite
    FROM public.team_invitations
   WHERE lower(email) = lower(NEW.email)
     AND accepted_at IS NULL
     AND (expires_at IS NULL OR expires_at > now())
   ORDER BY created_at DESC
   LIMIT 1;

  IF FOUND THEN
    INSERT INTO public.users (id, agency_id, email, full_name, role)
    VALUES (
      NEW.id, v_invite.agency_id, NEW.email,
      coalesce(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
      CASE WHEN v_invite.role IN ('admin','senior_recruiter','recruiter','researcher') THEN v_invite.role ELSE 'recruiter' END
    );
    UPDATE public.team_invitations SET accepted_at = now() WHERE id = v_invite.id;
    RETURN NEW;
  END IF;

  INSERT INTO public.agencies (name, slug)
  VALUES (
    coalesce(NEW.raw_user_meta_data->>'agency_name', split_part(NEW.email, '@', 2)),
    regexp_replace(
      lower(coalesce(NEW.raw_user_meta_data->>'agency_name', split_part(NEW.email, '@', 2))),
      '[^a-z0-9]+', '-', 'g'
    ) || '-' || substr(replace(NEW.id::text, '-', ''), 1, 6)
  )
  RETURNING id INTO v_agency_id;

  INSERT INTO public.users (id, agency_id, email, full_name, role)
  VALUES (
    NEW.id, v_agency_id, NEW.email,
    coalesce(NEW.raw_user_meta_data->>'full_name', split_part(NEW.email, '@', 1)),
    'owner'
  );

  RETURN NEW;
END;
$$;

REVOKE EXECUTE ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;
