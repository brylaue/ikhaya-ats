/**
 * Client portal data API.
 *
 * GET  /api/portal/[portalSlug][?t=token] — company, portal-visible jobs and the
 *      candidates submitted to this client (submitted_at set).
 * POST /api/portal/[portalSlug]          — record a hiring-manager decision
 *      { entryId, decision: "advance"|"hold"|"pass", reason?, note?, t? }
 *
 * Access is resolved server-side (invite cookie, portal token, or recruiter
 * session) — see lib/portal/access.ts. All reads are scoped to that company.
 */

import { NextRequest, NextResponse } from "next/server";
import { createServiceClient } from "@/lib/supabase/service";
import { resolvePortalAccess } from "@/lib/portal/access";

const DECISIONS = new Set(["advance", "hold", "pass"]);

export async function GET(req: NextRequest, { params }: { params: Promise<{ portalSlug: string }> }) {
  const { portalSlug } = await params;
  const access = await resolvePortalAccess(req, portalSlug);
  if (!access) return NextResponse.json({ error: "Not found" }, { status: 404 });

  const db = createServiceClient();
  const { company } = access;

  const { data: jobs } = await db
    .from("jobs")
    .select("id, title, location, remote_policy, employment_type, status")
    .eq("company_id", company.id)
    .eq("agency_id", company.agency_id)
    .eq("portal_visible", true);

  const jobIds = (jobs ?? []).map((j) => j.id);
  const { data: entries } = jobIds.length
    ? await db
        .from("candidate_pipeline_entries")
        .select(`
          id, candidate_id, stage_id, job_id,
          recruiter_note, score, submitted_at,
          client_decision, client_decision_reason, client_decision_note,
          candidates(id, first_name, last_name, current_title, current_company, location, skills, headline, summary, years_experience, linkedin_url),
          pipeline_stages(name)
        `)
        .eq("agency_id", company.agency_id)
        .eq("status", "active")
        .not("submitted_at", "is", null)
        .in("job_id", jobIds)
    : { data: [] };

  return NextResponse.json({
    company,
    viewer: { name: access.viewerName, email: access.viewerEmail, via: access.via, canFeedback: access.canFeedback },
    jobs: jobs ?? [],
    submissions: entries ?? [],
  }, { headers: { "Cache-Control": "private, no-store" } });
}

export async function POST(req: NextRequest, { params }: { params: Promise<{ portalSlug: string }> }) {
  const { portalSlug } = await params;
  const b = await req.json().catch(() => ({})) as {
    entryId?: unknown; decision?: unknown; reason?: unknown; note?: unknown; t?: unknown;
  };
  const access = await resolvePortalAccess(req, portalSlug, typeof b.t === "string" ? b.t : null);
  if (!access) return NextResponse.json({ error: "Not found" }, { status: 404 });
  if (!access.canFeedback) return NextResponse.json({ error: "Read-only access" }, { status: 403 });

  if (typeof b.entryId !== "string" || typeof b.decision !== "string" || !DECISIONS.has(b.decision)) {
    return NextResponse.json({ error: "entryId and decision (advance|hold|pass) required" }, { status: 400 });
  }
  const reason = typeof b.reason === "string" ? b.reason.slice(0, 200) : null;
  const note   = typeof b.note   === "string" ? b.note.slice(0, 2000) || null : null;

  const db = createServiceClient();
  const { company } = access;

  // The entry must be a submission on one of THIS company's jobs.
  const { data: entry } = await db
    .from("candidate_pipeline_entries")
    .select("id, candidate_id, job_id, jobs!inner(company_id)")
    .eq("id", b.entryId)
    .eq("agency_id", company.agency_id)
    .eq("jobs.company_id", company.id)
    .not("submitted_at", "is", null)
    .maybeSingle();
  if (!entry) return NextResponse.json({ error: "Not found" }, { status: 404 });

  const { error } = await db
    .from("candidate_pipeline_entries")
    .update({
      client_decision:        b.decision,
      client_decision_reason: reason,
      client_decision_note:   note,
      client_decided_at:      new Date().toISOString(),
    })
    .eq("id", entry.id);
  if (error) return NextResponse.json({ error: "Could not save decision" }, { status: 500 });

  // Keep the full feedback trail (the entry only holds the latest decision).
  await db.from("portal_feedback").insert({
    agency_id:          company.agency_id,
    company_id:         company.id,
    job_id:             entry.job_id,
    candidate_id:       entry.candidate_id,
    entry_id:           entry.id,
    feedback_type:      b.decision,
    comment:            [reason, note].filter(Boolean).join(" — ") || null,
    submitted_by_name:  access.viewerName,
    submitted_by_email: access.viewerEmail,
  });

  return NextResponse.json({ ok: true });
}
