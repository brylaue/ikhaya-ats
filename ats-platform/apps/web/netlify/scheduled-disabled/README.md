# Disabled scheduled functions

These cron triggers were moved out of `netlify/functions/` on 2026-12-04 because they were
firing ~2,000 times/day against a paused database and eating the Netlify usage quota
(webhook-retry ran every minute).

Netlify only deploys functions in `netlify/functions/`, so nothing here runs.

To re-enable at launch, move the files back and relax the schedules, e.g.:
- webhook-retry: `*/15 * * * *` (was every minute)
- email-fallback-poll: `*/30 * * * *` (was every 5 min)
- parse-resumes / embed-backfill: `0 * * * *` (was every 10 min), or trigger on upload instead
- email-refresh-subscriptions: `0 */6 * * *` (unchanged)
- placement-anniversaries: `0 13 * * *` (unchanged)
