# Ikhaya ATS: Backlog

**Last updated:** 2026-12-10 (branch `overnight-cleanup-2026-12-05`, PR #2)
**Replaces:** `docs/history/CLEANUP_AND_COMPLETION_PLAN.md` (Aug 2026) and the backlog xlsx's "Done" column, which overstated what's reachable.

Priority: **P0** blocks launch · **P1** needed for first paying agency · **P2** next · **P3** nice to have.

---

## The big picture

The old backlog listed 256 stories as "Done". The code exists for most of them, but this review found three systemic gaps:

1. **The database never matched the code.** Until this branch, the 74 feature migrations had never been run together, and 124 queries in the app referenced tables or columns that didn't exist. All 124 are fixed, and CI now fails if one comes back.
2. **Many features are built but never wired in.** 22 feature components are imported by nothing, and 26 API routes are called by nothing in the UI. Those stories are "Done" on paper but unreachable for a user.
3. **Sign-in, signup and the client portal didn't work against the real database.** A revoked grant on the RLS helper broke every signed-in query; signup and invites failed under RLS; the portal read data from the browser. All fixed on this branch (see "Done").

---

## P0: launch blockers

| # | Item | Notes |
|---|---|---|
| P0-1 | **Restore the Supabase project and apply the migrations** | Project `jjxkzmxugguietyfqqai` (ats-platform) is paused. Restore it, check whether it holds real data, then `supabase db push` (only the `20261205*` files apply). If it's only seed data, `supabase db reset` is simpler. **Your call; nothing was touched.** |
| P0-2 | **Confirm a green Netlify deploy from `main`** | Build passes locally and in CI. Set env vars per `ats-platform/apps/web/.env.example` (`SUPABASE_SERVICE_ROLE_KEY` is now required by onboarding and the portal). |
| P0-3 | **Make the repo private** (or move `docs/product/*.docx/.xlsx` out) | The competitive strategy brief, backlog and gap docs are public. |
| P0-4 | **Re-enable scheduled jobs at launch** | Parked in `netlify/scheduled-disabled/`; the README there has saner intervals. |
| P0-5 | **Smoke-test signup → invite → portal on the restored DB** | The flows were rebuilt and tested against a replayed schema, not the live project. |

## P1: before the first paying agency

### Security follow-ups
- **Candidate field encryption key is public:** `NEXT_PUBLIC_FIELD_ENCRYPTION_KEY` is read by client code, so the key ships in the browser bundle and the "encrypted" fields (US-348) can be decrypted by anyone with the app. Move encryption/decryption server-side using `CANDIDATE_FIELD_ENCRYPTION_KEY`.

### Portal follow-ups
- **Share link:** the portal accepts `?t=<companies.portal_token>`, but nothing generates or shows that token yet. Add "Copy share link" to the client's Portal Access panel. Invites (cookie-based) work today.
- **Logo upload** in Settings → Organization previews locally but isn't uploaded to storage.

### Built but not reachable (wire into pages)
Components imported by nothing: `find-similar-panel`, `relationship-graph` (US-014), `rediscovery-panel` (US-117), `shortlist-presentation` (US-123), `longlist-panel`, `jd-generator-modal`, `exclusivity-panel`, `offer-rounds-panel`, `win-loss-modal`, `closing-playbook`, `activity-log-panel`, `contact-flag-badge`, `CustomFieldsPanel`, `CandidateEmailTimeline`, `EmailIntegrationCard`, `EmailOptInModal`, `connect-email-modal`, `AdminEmailSection`, `candidate-portal-invite-button`, `portal/candidate-card`, `search-feedback-badge`, `search-history-panel`.

API routes with no caller (their queries now match the schema; they need UI): `activities/manual`, `ai/weekly-status`, `analytics/{pay-transparency,recruiter-ramp,source-of-placement}`, `applications/[id]/{calibration,stage-prep,stage-visibility}`, `bd/close-{events,reasons}`, `compliance/{external-ai-audit,legal-holds}`, `email-filter-rules`, `integrations/email/export`, `invoices`, `invoices/aging`, `pipeline/move`, `playbooks`, `resume-parse-jobs/[id]`, `admin/email/disconnect`, `admin/impersonate/{start,consent}`.

Libraries with no caller: `lib/api-key-auth.ts` (**API keys can be created but no endpoint accepts them**), `lib/experiments/use-experiment.ts`, `lib/notifications/prefs.ts`, `lib/portal/client-events.ts`, `lib/email/filter-rules.ts`, `lib/email/sync/metrics.ts`.

### Other P1
- **Settings → Pipeline is local-only:** default stages live in component state and Save only toasts. Store an agency default in `agencies.settings` and use it in the add-job wizard.
- **Client health score is hardcoded to 85** on the client detail page.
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

## Done on 2026-12-10

- **Privilege escalation closed:** users could promote themselves to owner or move into another agency; any member could change the agency's plan and Stripe fields. Guard trigger on `users`, owner/admin-only agency updates on profile columns only. Tested in `supabase/tests/privilege-escalation.sql`.
- **RLS helper fixed:** `current_agency_id()` had its grant revoked (002) and was replaced by a recursive invoker version (044). Every signed-in query failed. Restored and granted.
- **Signup and invites work:** registration and invite acceptance moved to `/api/onboarding` (browser inserts were blocked by RLS; invites trusted user-editable metadata). The signup trigger joins pending invitations and no longer errors.
- **Client portal auth:** `/api/portal/[slug]` with server-side access (invite cookie, `?t=` token, or recruiter session). Shows only submitted candidates; decisions saved with a feedback trail.
- **Submissions recorded** (`submitted_at/by`, recruiter note) without resetting the candidate's stage.
- **Real settings:** Organization and Tags load and save; Outreach shows a connect prompt instead of sample threads.
- **Schema drift: 0.** The remaining 25 mismatches fixed (invoices, BD, playbooks, payouts, super-admin integrations…); CI now fails on any new one.
