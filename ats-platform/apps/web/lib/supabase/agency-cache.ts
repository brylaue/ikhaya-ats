/**
 * Module-level agency context cache (US-306).
 *
 * Every mutation in hooks.ts was calling auth.getUser() + a users table
 * lookup — 2 extra round trips per action. This singleton caches both
 * userId and agencyId after the first fetch; subsequent calls return
 * immediately from memory.
 *
 * The cache is keyed on userId so a user switch (logout → different login)
 * automatically invalidates it. Call clearAgencyCache() on sign-out to be safe.
 */

import type { SupabaseClient } from "@supabase/supabase-js";

let _userId:   string | null = null;
let _agencyId: string | null = null;
let _role:     string | null = null;
let _cachedAt  = 0;

// This module is also imported by API routes, where a warm serverless instance
// serves many users. Entries are keyed on the verified user id, but a role or
// agency change (e.g. an admin demoted or removed) must not live for the
// lifetime of the instance — so cache hits expire after a short TTL.
const TTL_MS = 60_000;
const fresh = () => Date.now() - _cachedAt < TTL_MS;

export interface AgencyContext {
  userId:   string;
  agencyId: string;
  role:     string;
}

/**
 * Returns the current user's { userId, agencyId, role }.
 *
 * First call: 2 DB round trips (auth.getUser + users table).
 * Subsequent calls for the same session: 0 DB round trips (memory only).
 *
 * `userIdHint` is accepted for API-route callers that have already resolved
 * the user — passing it skips the auth.getUser() round trip on cache hit.
 * Validation still happens on cache-miss via supabase.auth.getUser().
 */
export async function getAgencyContext(
  supabase: SupabaseClient,
  userIdHint?: string
): Promise<AgencyContext | null> {
  // Fast-path: caller supplied user id and matches cache — no auth round trip
  if (userIdHint && _userId === userIdHint && _agencyId && _role && fresh()) {
    return { userId: _userId, agencyId: _agencyId, role: _role };
  }

  const {
    data: { user },
  } = await supabase.auth.getUser();

  if (!user) {
    clearAgencyCache();
    return null;
  }

  // Cache hit on the authoritative user id
  if (_userId === user.id && _agencyId && _role && fresh()) {
    return { userId: _userId, agencyId: _agencyId, role: _role };
  }

  // Cache miss — fetch agency_id + role from users table
  const { data: userRow } = await supabase
    .from("users")
    .select("agency_id, role, is_active")
    .eq("id", user.id)
    .single();

  // Deactivated members (removed from the team) get no agency context.
  if (!userRow?.agency_id || userRow.is_active === false) return null;

  _userId   = user.id;
  _agencyId = userRow.agency_id as string;
  _role     = (userRow.role as string | null) ?? "member";
  _cachedAt = Date.now();
  return { userId: _userId, agencyId: _agencyId, role: _role };
}

/** Reset cache — call this on sign-out. */
export function clearAgencyCache(): void {
  _userId   = null;
  _agencyId = null;
  _role     = null;
  _cachedAt = 0;
}
