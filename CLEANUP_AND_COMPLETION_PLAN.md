# Ikhaya ATS — Cleanup & Completion Plan

**Generated:** 2026-08-12 · against `main` @ `740511d` (last commit 2026-05-19)
**Method:** full clone, `pnpm install --frozen-lockfile`, `tsc --noEmit`, `next build`, static scan of 149 API routes, backlog xlsx parse.

## Baseline health

| Check | Result |
|---|---|
| `tsc --noEmit` (strict: true) | **0 errors** |
| `next build` (production) | **passes** — all routes compile |
| Committed secrets (`.env*`) | none found; only `.env.example` |
| API routes | 149 |
| Routes with no auth/verification guard | 2 genuinely public (both intentional-ish, see P0-3) |
| ESLint | **not configured at all** |
| `any` / `as any` usages | 196 |
| `console.log` in app code | 8 |
| `TODO` / `FIXME` | 3 |

**Headline:** this is not a broken codebase. It typechecks clean and builds clean. The real work is deploy correctness, lint/config hygiene, three unfinished stories, and repo housekeeping — not a rewrite.

---

## P0 — Deploy correctness (these are why it 404s / silently doesn't run)

### P0-1. Two conflicting `netlify.toml` files
`/netlify.toml` (root) and `/ats-platform/netlify.toml` disagree on **base path**, **package manager**, and critically the root one **omits `@netlify/plugin-nextjs`**.

Netlify reads the root file. Without the Next plugin it publishes `.next` as a static directory — which is exactly the 404 symptom.

- Delete `/ats-platform/netlify.toml`, keep one root file.
- Add the `[[plugins]] package = "@netlify/plugin-nextjs"` block to the root file.
- Pick one package manager. The lockfile is `pnpm-lock.yaml`, but root toml runs `npm install --legacy-peer-deps` and there's a stray root `package-lock.json` (committed 2026-05-19). Standardize on pnpm; delete `package-lock.json`.

### P0-2. Cron jobs are defined in `vercel.json` but you deploy to Netlify
Four crons never fire:

| Path | Schedule | Impact when dead |
|---|---|---|
| `/api/cron/email-fallback-poll` | `*/5 * * * *` | Email sync silently stops when webhooks lapse |
| `/api/cron/email-refresh-subscriptions` | `0 */6 * * *` | Graph/Gmail subscriptions expire → sync dies |
| `/api/cron/webhook-retry` | `* * * * *` | Failed webhooks never retried |
| `/api/cron/placement-anniversaries` | `0 13 * * *` | Anniversary automation never runs |

Port to **Netlify Scheduled Functions** (or Supabase `pg_cron` + `net.http_post`). Whichever you choose, guard each route with a `CRON_SECRET` header check — several are currently reachable by anyone who knows the path.

### P0-3. Public endpoint hardening
- `/api/privacy/submit` — no auth (correct, it's a public DSAR form) but **no rate limiting** and it returns `err.message` straight to the client on 500. Add rate limiting per IP+agency and return a generic error.
- `/api/webhooks/bounce` — **skips auth entirely if `BOUNCE_WEBHOOK_SECRET` is unset** (fails open), and compares the secret with `!==` (timing-unsafe). Make it fail closed and use `crypto.timingSafeEqual`.
- `/api/webhooks/stripe` and `/api/webhooks/support` are correct — signature/bearer verified, fail closed. No action.

### P0-4. Config baked into a committed file
Root `netlify.toml` hardcodes `NEXT_PUBLIC_SUPABASE_URL` and the anon key. The anon key is publishable so this isn't a breach, but it means config lives in two places (file + Netlify UI) and the file wins. Move both to Netlify env vars and drop them from the toml.

---

## P1 — Finish the backlog (3 real stories, ~21 pts)

Backlog xlsx: **289 stories — 253 Done, 32 Cancelled, 1 Superseded, 2 In Progress, 1 Backlog.**
"Complete the backlog" is genuinely small.

| ID | Story | Status | Pts | What's left |
|---|---|---|---|---|
| **US-303** | Migrate Core Read Hooks to React Query | In Progress | 8 | `lib/supabase/hooks.ts` has React Query patterns for newer domain hooks (`useAlertRules`, `useFeeModels`, `useBdPipeline`), but older direct-fetch hooks remain. Finish `useCandidates`, `useJobs`, `useCompanies`, `useDashboardStats`; verify request dedupe and `staleTime=30s`. |
| **US-063** | Saved Views & Chart Kit | In Progress | 8 | `/reports` exists; no saved-view persistence or chart kit. PM decision put this in MVP v2. |
| **US-515** | Sourcing-Tool Inbound (candidate handoff from external AI sourcers) | Backlog | 5 | Never started. Depends on US-497/498 (MCP scope + bearer auth). P2, Sprint TBD. |

**US-052** is Superseded (replaced by the 10-stage email rollout) — just confirm no dependency chain still points at it. The PM Decisions sheet already re-pointed US-241 → US-240 and US-115 → US-013.

**Super-admin gaps doc** (`SUPER_ADMIN_PORTAL_GAPS_AND_DEV_NOTES.md`, dated 2026-04-22) proposed US-463 cost attribution, US-464 integration health, US-465 health score, US-466 billing panel. Build output shows `/super-admin/cost`, `/super-admin/integrations`, `/super-admin/health`, `/super-admin/billing` all exist — so these appear shipped. **Verify, then mark the doc resolved or delete it** so it stops reading as open work.

---

## P2 — Code hygiene

1. **Set up ESLint.** `next lint` is deprecated and there's no config, so nothing is linted today. Migrate to the ESLint CLI (`npx @next/codemod@canary next-lint-to-eslint-cli .`) with `next/core-web-vitals` + `@typescript-eslint`. Land it with `--max-warnings=0` in CI so it can't rot.
2. **Add CI.** No GitHub Actions workflow exists. One workflow running `tsc --noEmit`, `next build`, and lint on PR would have caught the deploy config drift.
3. **196 `any` usages.** Don't do a sweep — enable `@typescript-eslint/no-explicit-any` as a *warning*, then burn it down file-by-file, starting with `app/api/**` where `any` on a request body is an input-validation gap. Zod schemas on route handlers would kill most of them.
4. **8 `console.log`** in app code → structured logger or delete.
5. **3 TODOs** — the one in `app/api/admin/impersonate/start/route.ts:89` matters: impersonation consent email is never sent. That's a compliance gap on a support-login feature, not a nit.

---

## P3 — Repo housekeeping

- **Make the repo private**, or at minimum move `ATS_Competitive_Strategy_Brief.docx`, the backlog xlsx, and `SUPER_ADMIN_PORTAL_GAPS_AND_DEV_NOTES.md` out of it. Right now anyone can read your positioning and your known gaps.
- Add a `LICENSE` (README says "no license file yet — all rights reserved").
- Move the 11 `.docx` + `.xlsx` + prototype HTML out of the repo root into `docs/` (or Drive/Notion) — they're 12MB of the clone and bury the code.
- Delete or relocate stray root files: `checkout-page.jsx`, `marketing-site.jsx`, `package-lock.json`.
- `.bolt/mcp.json` — confirm still needed.
- `STAGE_1..10_PR.md` at `ats-platform/` root — the rollout is done; archive into `docs/`.
- README references `apps/web/` as a "standalone web app separate from the main ats-platform workspace" — that path doesn't exist at repo root. Fix the table.

---

## Suggested order

1. P0-1 + P0-2 → deploy actually works and email sync stays alive
2. P0-3 + P0-4 → close the two fail-open paths
3. P2-1 + P2-2 → lint + CI, so nothing regresses from here
4. P1 → US-303, then US-063, then US-515
5. P3 → housekeeping, any time

Items 1–3 are a focused session. Item 4 is the only part that's real feature work.
