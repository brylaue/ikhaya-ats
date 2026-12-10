/**
 * Client portal access (server only).
 *
 * The portal is public-facing, so data is never read from the browser with the
 * anon key (RLS blocks that, correctly). Portal API routes call
 * resolvePortalAccess() and then read with the service role, scoped to the one
 * company it returns.
 *
 * A request may view a portal when ANY of these holds:
 *   1. It carries the hiring-manager cookie set by /api/client-invites/accept
 *      for an invite to this company that is not revoked or expired.
 *   2. It carries `?t=<companies.portal_token>` (the shareable portal link).
 *   3. It comes from a signed-in user of the agency that owns the company
 *      (recruiter preview from the dashboard).
 */

import type { NextRequest } from "next/server";
import { createServiceClient } from "@/lib/supabase/service";
import { createClient } from "@/lib/supabase/server";

export const PORTAL_INVITE_COOKIE = "ikhaya_portal_invite";

export interface PortalAccess {
  company: {
    id:          string;
    agency_id:   string;
    name:        string;
    portal_slug: string | null;
    logo_url:    string | null;
    website:     string | null;
    industry:    string | null;
  };
  via:          "invite" | "token" | "recruiter";
  viewerName:   string | null;
  viewerEmail:  string | null;
  canFeedback:  boolean;
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

/** Constant-time string compare so token checks don't leak via timing. */
function safeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  return diff === 0;
}

export async function resolvePortalAccess(
  req: NextRequest,
  portalSlug: string,
  tokenFromBody?: string | null,
): Promise<PortalAccess | null> {
  if (!portalSlug || portalSlug.length > 200) return null;
  const db = createServiceClient();

  // Dashboard links fall back to the company id when no slug is set.
  let query = db
    .from("companies")
    .select("id, agency_id, name, portal_slug, portal_token, logo_url, website, industry");
  query = UUID.test(portalSlug) ? query.or(`portal_slug.eq.${portalSlug},id.eq.${portalSlug}`) : query.eq("portal_slug", portalSlug);
  const { data: company } = await query.maybeSingle();
  if (!company) return null;

  const { portal_token, ...publicCompany } = company;

  // 1. Hiring-manager invite cookie
  const inviteToken = req.cookies.get(PORTAL_INVITE_COOKIE)?.value;
  if (inviteToken) {
    const { data: invite } = await db
      .from("client_portal_invites")
      .select("id, email, name, can_feedback, revoked_at, expires_at")
      .eq("token", inviteToken)
      .eq("company_id", company.id)
      .maybeSingle();
    if (invite && !invite.revoked_at && new Date(invite.expires_at) > new Date()) {
      return {
        company: publicCompany, via: "invite",
        viewerName: invite.name ?? null, viewerEmail: invite.email ?? null,
        canFeedback: invite.can_feedback !== false,
      };
    }
  }

  // 2. Shareable link token
  const token = tokenFromBody ?? req.nextUrl.searchParams.get("t");
  if (token && portal_token && safeEqual(token, portal_token)) {
    return { company: publicCompany, via: "token", viewerName: null, viewerEmail: null, canFeedback: true };
  }

  // 3. Recruiter preview — signed-in member of the owning agency
  const supabase = await createClient();
  const { data: { user } } = await supabase.auth.getUser();
  if (user) {
    const { data: me } = await db.from("users").select("agency_id, full_name, email").eq("id", user.id).maybeSingle();
    if (me && me.agency_id === company.agency_id) {
      return {
        company: publicCompany, via: "recruiter",
        viewerName: me.full_name ?? null, viewerEmail: me.email ?? null,
        canFeedback: false,
      };
    }
  }

  return null;
}
