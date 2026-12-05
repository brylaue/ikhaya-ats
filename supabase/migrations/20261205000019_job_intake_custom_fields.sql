-- Migration 015: Job intake template + custom field definitions
-- Adds structured intake data to jobs and a generic custom field system.

-- ── Job intake JSONB column ───────────────────────────────────────────────────
-- Stores the structured intake template as a JSONB blob on the jobs row.
-- Schema of the JSON object:
--   {
--     mustHaveSkills:    string[],
--     niceToHaveSkills:  string[],
--     targetCompanies:   string,
--     sourcingNotes:     string,
--     stakeholders:      { name: string; role: string; interviewStage: string }[],
--     targetStartDate:   string | null,   -- ISO date
--     latestFillDate:    string | null,   -- ISO date
--     compApproved:      boolean,
--     hiringManagerName: string,
--     hiringManagerEmail: string,
--     openReqCount:      number,
--   }

ALTER TABLE jobs
  ADD COLUMN IF NOT EXISTS intake jsonb NOT NULL DEFAULT '{}';

-- The custom_field_defs / custom_field_values tables originally defined here
-- duplicated 20261205000018_custom_fields.sql (custom_field_definitions +
-- custom_field_values), which is what the app uses. Removed in the 2026-12
-- consolidation.
