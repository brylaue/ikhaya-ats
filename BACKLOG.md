# Ikhaya ATS: Backlog

**Last updated:** 2026-12-05 (overnight review, branch `overnight-cleanup-2026-12-05`)
**Replaces:** `docs/history/CLEANUP_AND_COMPLETION_PLAN.md` (Aug 2026) and the backlog xlsx's "Done" column, which overstated what's reachable.

Priority: **P0** blocks launch · **P1** needed for first paying agency · **P2** next · **P3** nice to have.

---

## The big picture

The old backlog listed 256 stories as "Done". The code exists for most of them, but this review found three systemic gaps:

1. **The database never matched the code.** Until this branch, the 74 feature migrations had never been run together, and 124 queries in the app referenced tables or columns that didn't exist. This branch fixes the schema and ~100 of those queries; the remaining 25 are listed in P1.
2. **Many features are built but never wired in.** 22 feature components are imported by nothing, and 26 API routes are called by nothing in the UI. Those stories are "Done" on paper but unreachable for a user.
3. **The client portal has no real authentication.** It loads data in the browser by guessable slug, which RLS (correctly) blocks, so for an unauthenticated client it shows nothing.

---

## P0: launch blockers

| # | Item | Notes |
|---|---|---|
| P0-1 | **Restore the Supabase project and apply the migrations** | Project `jjxkzmxugguietyfqqai` (ats-platform) is paused. Restore it, check whether it holds any real data, then run `supabase db push`. Only the new `20261205*` files apply; the first four are already in its history. If the DB is empty or only seed data, `supabase db reset` against it is simpler. **Your call; nothing was touched.** |
| P0-2 | **Client portal auth** | `/portal/[slug]` reads companies/jobs/pipeline from the browser with the anon key. Under RLS that returns nothing. Build a server route that validates `companies.portal_token` (or a signed link from `client_portal_invites`) and returns only what the portal shows. The scorecard route now requires the token too, so the portal page must send it. |
| P0-3 | **Confirm a green Netlify deploy from `main`** | The build passes locally and in CI. Set env vars per `ats-platform/apps/web/.env.example`. |
| P0-4 | **Make the repo private** (or move `docs/product/*.docx/.xlsx` out) | The competitive strategy brief, backlog and gap docs are public. |
| P0-5 | **Re-enable scheduled jobs at launch** | They're parked in `netlify/scheduled-disabled/` (they were eating the Netlify quota). The README there has saner intervals. |

## P1: before the first paying agency

### Features whose queries still don't match the schema (25 sites)
Run `tools/replay-migrations.sh` for the live list. Each needs a decision: change the query or add the column.

- **Offer negotiation:** `/api/offers/[id]/rounds` uses `offer_id`, `round_index`, `offered_*`, `countered_*`; the table has `offer_letter_id`, `round_number`, `base_salary` and similar. Pay-transparency analytics depends on it.
- **Invoices:** `/api/invoices` and the aging view use `issued_at/due_at/paid_amount`; the table has `issued_on/due_on/paid_on`.
- **Client portal decisions:** `hooks.ts:1534/1577` writes `client_decision*` onto pipeline entries. Decisions belong in `portal_feedback`. Fix this with P0-2.
- **BD win/loss:** `bd_close_events` columns `kind/amount/created_by` don't exist.
- **Super-admin integrations panel:** reads `provider_connections.status/last_sync_at/last_error/is_active`. Use `error_state` or add sync-health columns (pass-20 follow-up).
- **Commission payouts:** `commission_splits` selected with a bare `placement` embed; needs `placement:placements(...)`.
- **Playbooks:** `read_count`, `tags` columns. **Search analytics:** `search_signals.metadata/query_fingerprint`.
- Smaller ones: `candidates.work_experience` (use `work_history`), `jobs.show_salary_range`, `agencies.brand_color`, `email_messages.candidate_id` in merge dialog, `provider_connections.provider_email` (→ `email`), `ikhaya_tenant_ms_tenants.id` (PK is `ikhaya_agency_id`).

### Built but not reachable (wire into pages)
Components imported by nothing: `find-similar-panel`, `relationship-graph` (US-014), `rediscovery-panel` (US-117), `shortlist-presentation` (US-123), `longlist-panel`, `jd-generator-modal`, `exclusivity-panel`, `offer-rounds-panel`, `win-loss-modal`, `closing-playbook`, `activity-log-panel`, `contact-flag-badge`, `CustomFieldsPanel`, `CandidateEmailTimeline`, `EmailIntegrationCard`, `EmailOptInModal`, `connect-email-modal`, `AdminEmailSection`, `candidate-portal-invite-button`, `portal/candidate-card`, `search-feedback-badge`, `search-history-panel`.

API routes with no caller: `activities/manual`, `ai/weekly-status`, `analytics/{pay-transparency,recruiter-ramp,source-of-placement}`, `applications/[id]/{calibration,stage-prep,stage-visibility}`, `bd/close-{events,reasons}`, `compliance/{external-ai-audit,legal-holds}`, `email-filter-rules`, `integrations/email/export`, `invoices`, `invoices/aging`, `offers/[id]/rounds`, `pipeline/move`, `playbooks`, `resume-parse-jobs/[id]`, `admin/email/disconnect`, `admin/impersonate/{start,consent}`.

Libraries with no caller: `lib/api-key-auth.ts` (**API keys can be created but no endpoint accepts them**), `lib/experiments/use-experiment.ts`, `lib/notifications/prefs.ts`, `lib/portal/client-events.ts`, `lib/email/filter-rules.ts`, `lib/email/sync/metrics.ts`.

### Other P1
- **Submission tracking:** `candidate_pipeline_entries.submitted_at/submitted_by` now exist, but the submit-to-client flow doesn't set them yet, so SLA and recruiter-ramp analytics read zero.
- **Settings → Tags is fake:** local state seeded with `SEED_TAGS`, never saved. Wire it to the new `tags` table (add a `category` column).
- **Outreach inbox shows demo threads** (`DEMO_THREADS`) when no mailbox is connected. Replace with an empty state.
- **Impersonation consent email is never sent** (`admin/impersonate/start` TODO). Compliance gap on support logins.
- **Privacy portal verification email is never sent** (`privacy/submit` returns the status token but no verification link goes out).
- **Two erasure paths:** `erase_candidate(uuid,uuid,uuid)` (API route) and `erase_candidate(uuid,uuid,uuid,uuid)` (compliance hooks). Pick one.
- **Two DSAR tables:** `privacy_requests` (used) and `dsars` (only super-admin counts it). Fold `dsars` into `privacy_requests`.
- **Google OAuth app verification (CASA)**, **Microsoft Entra app registration**, **Stripe live mode**, **Chrome Web Store submission**: external setup, all still pending.
- **MCP:** full OAuth 2.1 client registration (Bearer and scopes are done).
- **EEO form** built but not linked from the candidate portal (US-240).

## P2

- **Company embeddings:** `companies.embedding` exists and `search_all` searches it, but nothing enqueues companies for embedding (076 triggers cover candidates and jobs only).
- **Pass-20 follow-ups:** nightly `/api/super-admin/health/recompute`; writer for `tenant_storage_snapshots`; per-connector writers for `agency_connectors.last_sync_*`; point Zendesk/Intercom/Linear webhooks at `/api/webhooks/support`.
- **`applications` vs `candidate_pipeline_entries`:** the code now uses one name everywhere; finish renaming the remaining "application" wording in routes and types for clarity.
- **US-303:** move the core read hooks (`useCandidates`, `useJobs`, `useCompanies`, `useDashboardStats`) to React Query.
- **US-063:** saved views and chart kit for `/reports`.
- **US-515:** inbound candidate handoff from external sourcing tools.
- **Analytics bundle (337 KB first load):** recharts is imported statically in `analytics/page.tsx` (4 charts). Move them behind `next/dynamic` like the placements chart.

## Code health (P2/P3)

- **`lib/supabase/hooks.ts` is 8,500 lines** (US-311). Split by domain once there's test coverage on the hooks; it's imported by nearly every page.
- **180 lint warnings** (mostly `any` and exhaustive-deps). CI fails on errors only; flip to `--max-warnings=0` once burned down.
- **Three `UserRole` definitions** (`types/index.ts`, `lib/constants.ts`, `lib/permissions.ts`) that disagree (`viewer/client` vs `researcher`).
- **Make `tools/colcheck.py` fatal in CI** once the P1 list above is cleared, so schema drift can't come back.
- `ats-platform/apps/web/Dockerfile` is unused by the Netlify deploy. Keep it only if self-hosting is planned.

---

## Done in this pass (2026-12-05)

- Consolidated all migrations into `supabase/migrations`; the full chain now applies from empty (141 tables). It's replayed in CI on every PR.
- RLS on every table (9 had none, including `billing_events`, `support_tickets`, `experiments`, `tenant_*`); removed public INSERT policies on scorecards and privacy requests; all views use `security_invoker`.
- Fixed ~100 app queries against nonexistent tables/columns (see commit `fix(app)`), including audit logging (the `audit_events` table didn't exist, so every security event write failed), activities, super-admin audit, tags, privacy portal and MS Graph token refresh.
- Security: portal token required for scorecards, MCP stage ownership check, agency-context cache TTL, impersonation session check.
- Performance: removed a 317 KB crypto polyfill from two settings pages; lazy-loaded recharts on placements.
- Removed: unused Drizzle package, Hono `apps/api` stub, duplicate edge function, dead components/hooks, stray npm lockfile, hardcoded revenue data.
- Netlify crons disabled until launch (pushed to `main` separately on 2026-12-04).
