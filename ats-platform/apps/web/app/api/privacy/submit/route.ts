/**
 * POST /api/privacy/submit — US-353: Candidate Privacy Self-Service Portal
 * Public endpoint — no auth required. Submits a DSAR request.
 */

import { NextRequest, NextResponse } from "next/server";
import { createServiceClient } from "@/lib/supabase/service";
import { rateLimit, clientIpFromHeaders } from "@/lib/rate-limit";

/** Valid DSAR request types — anything else is rejected before it hits the DB. */
const REQUEST_TYPES = new Set(["access", "delete", "rectify", "restrict", "portability", "object"]);

/** Public endpoint: 5 submissions per IP per 15 minutes. */
const RATE_LIMIT = 5;
const RATE_WINDOW_MS = 15 * 60 * 1000;

export async function POST(req: NextRequest) {
  try {
    // ── Rate limit ────────────────────────────────────────────────────────────
    // Unauthenticated and publicly reachable, so it needs a spam/DoS brake.
    // Bucketed per IP so one abusive client can't exhaust another agency's form.
    const ip = clientIpFromHeaders(req.headers);
    const rl = rateLimit(`privacy-submit:${ip}`, RATE_LIMIT, RATE_WINDOW_MS);
    if (!rl.allowed) {
      return NextResponse.json(
        { error: "Too many requests. Please try again later." },
        { status: 429, headers: { "Retry-After": String(rl.retryAfter) } }
      );
    }

    const { email, requestType, additionalInfo, agencySlug } = await req.json();

    if (!email || !requestType || !agencySlug) {
      return NextResponse.json({ error: "email, requestType, and agencySlug are required" }, { status: 400 });
    }

    if (typeof email !== "string" || !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
      return NextResponse.json({ error: "Invalid email address" }, { status: 400 });
    }

    if (!REQUEST_TYPES.has(requestType)) {
      return NextResponse.json({ error: "Invalid requestType" }, { status: 400 });
    }

    if (additionalInfo != null && (typeof additionalInfo !== "string" || additionalInfo.length > 5000)) {
      return NextResponse.json({ error: "additionalInfo must be under 5000 characters" }, { status: 400 });
    }

    // Unauthenticated portal: use the service role with narrow, explicit
    // queries. (The anon client cannot read agencies under RLS, so the old
    // version 404'd on every submission.)
    const supabase = createServiceClient();

    // Look up agency by slug
    const { data: agency } = await supabase
      .from("agencies")
      .select("id")
      .eq("slug", agencySlug)
      .single();

    if (!agency) {
      return NextResponse.json({ error: "Agency not found" }, { status: 404 });
    }

    const { data, error } = await supabase
      .from("privacy_requests")
      .insert({
        agency_id:       agency.id,
        requester_email: email.toLowerCase().trim(),
        request_type:    requestType,
        additional_info: additionalInfo || null,
      })
      .select("status_token, verification_token")
      .single();

    if (error) throw error;

    // In production: send verification email with data.verification_token link
    // For now we return the status token so the user can check status

    return NextResponse.json({ statusToken: data.status_token });
  } catch (err) {
    // Never surface the raw message: it can leak table names, constraint
    // details, and connection strings to an unauthenticated caller.
    console.error("[privacy/submit]", err);
    return NextResponse.json({ error: "Unable to submit request" }, { status: 500 });
  }
}
