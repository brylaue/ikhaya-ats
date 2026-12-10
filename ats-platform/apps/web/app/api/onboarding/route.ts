/**
 * POST /api/onboarding — create the caller's users row, server-side.
 *
 *   { action: "register",      agencyName, agencyDomain?, fullName }
 *       New agency + the caller as its owner.
 *   { action: "accept_invite", fullName }
 *       Join the agency from the caller's pending team_invitations row.
 *
 * Signup runs public.handle_new_auth_user(), which already creates the users
 * row — joining a pending invite's agency, or provisioning a new agency the
 * user owns. So these actions mostly finish that row (name, agency name) and
 * handle users who existed before they were invited.
 *
 * Why server-side: the browser used to insert agencies/users rows itself.
 * RLS (correctly) has no INSERT policy for a user who isn't in an agency yet,
 * so registration failed — and the invite flow trusted agency_id/role from
 * user_metadata, which any user can rewrite with auth.updateUser(). Here the
 * invite is matched by the caller's verified email against team_invitations.
 */

import { NextRequest, NextResponse } from "next/server";
import { createClient } from "@/lib/supabase/server";
import { createServiceClient } from "@/lib/supabase/service";
import { checkCsrf } from "@/lib/csrf";

const ROLES = new Set(["admin", "senior_recruiter", "recruiter", "researcher"]);

export async function POST(req: NextRequest) {
  const csrfError = checkCsrf(req); if (csrfError) return csrfError;

  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (!user?.email) return NextResponse.json({ error: "Unauthorized" }, { status: 401 });

  const b = await req.json().catch(() => ({})) as Record<string, unknown>;
  const fullName = typeof b.fullName === "string" ? b.fullName.trim().slice(0, 120) : "";
  if (!fullName) return NextResponse.json({ error: "Your name is required" }, { status: 400 });

  const db = createServiceClient();
  const { data: existing } = await db
    .from("users").select("id, agency_id, role").eq("id", user.id).maybeSingle();

  if (b.action === "register") {
    const agencyName = typeof b.agencyName === "string" ? b.agencyName.trim().slice(0, 120) : "";
    const domain     = typeof b.agencyDomain === "string" ? b.agencyDomain.trim().toLowerCase().slice(0, 253) || null : null;
    if (!agencyName) return NextResponse.json({ error: "Agency name is required" }, { status: 400 });

    // Usual path: signup already provisioned an agency this user owns — name it.
    if (existing?.agency_id) {
      if (existing.role !== "owner") {
        return NextResponse.json({ error: "You already belong to an agency" }, { status: 409 });
      }
      await db.from("agencies").update({ name: agencyName, domain }).eq("id", existing.agency_id);
      await db.from("users").update({ full_name: fullName }).eq("id", user.id);
      return NextResponse.json({ agencyId: existing.agency_id });
    }

    const { data: agency, error: agencyErr } = await db
      .from("agencies")
      .insert({ name: agencyName, domain, plan: "starter" })
      .select("id")
      .single();
    if (agencyErr || !agency) return NextResponse.json({ error: "Could not create agency" }, { status: 500 });

    const { error: userErr } = await db.from("users").upsert({
      id: user.id, agency_id: agency.id, email: user.email, full_name: fullName, role: "owner", is_active: true,
    });
    if (userErr) {
      await db.from("agencies").delete().eq("id", agency.id);   // only the agency created just above
      return NextResponse.json({ error: "Could not create your account" }, { status: 500 });
    }
    return NextResponse.json({ agencyId: agency.id });
  }

  if (b.action === "accept_invite") {
    const { data: invite } = await db
      .from("team_invitations")
      .select("id, agency_id, role, expires_at")
      .ilike("email", user.email)
      .is("accepted_at", null)
      .order("created_at", { ascending: false })
      .limit(1)
      .maybeSingle();
    const inviteValid = !!invite && (!invite.expires_at || new Date(invite.expires_at) > new Date());

    // Usual path: signup matched the invite and placed the user already.
    if (existing?.agency_id && !inviteValid) {
      await db.from("users").update({ full_name: fullName }).eq("id", user.id);
      return NextResponse.json({ agencyId: existing.agency_id, role: existing.role });
    }
    if (!inviteValid || !invite) {
      return NextResponse.json({ error: "This invitation is invalid or has expired. Ask your team admin to resend it." }, { status: 404 });
    }

    // Someone who signed up before being invited: move them only if they're
    // alone in their current agency (never pull a user out of a real team).
    if (existing?.agency_id && existing.agency_id !== invite.agency_id) {
      const { count } = await db.from("users")
        .select("id", { count: "exact", head: true })
        .eq("agency_id", existing.agency_id).neq("id", user.id);
      if ((count ?? 0) > 0) {
        return NextResponse.json({ error: "You already belong to another agency. Ask an admin there to remove you first." }, { status: 409 });
      }
    }

    const role = ROLES.has(invite.role) ? invite.role : "recruiter";
    const { error: userErr } = await db.from("users").upsert({
      id: user.id, agency_id: invite.agency_id, email: user.email, full_name: fullName, role, is_active: true,
    });
    if (userErr) return NextResponse.json({ error: "Could not join the agency" }, { status: 500 });

    await db.from("team_invitations").update({ accepted_at: new Date().toISOString() }).eq("id", invite.id);
    return NextResponse.json({ agencyId: invite.agency_id, role });
  }

  return NextResponse.json({ error: "Unknown action" }, { status: 400 });
}
