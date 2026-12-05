/**
 * GET /api/privacy/status?token=xxx — US-353
 * Public endpoint — check request status by token.
 */

import { NextRequest, NextResponse } from "next/server";
import { createServiceClient } from "@/lib/supabase/service";

export async function GET(req: NextRequest) {
  const token = req.nextUrl.searchParams.get("token");
  if (!token) return NextResponse.json({ error: "token required" }, { status: 400 });

  // Public lookup by unguessable token; anon has no RLS access to this table.
  const supabase = createServiceClient();
  const { data } = await supabase
    .from("privacy_requests")
    .select("status, request_type, created_at, fulfilled_at")
    .eq("status_token", token)
    .single();

  if (!data) return NextResponse.json({ error: "Not found" }, { status: 404 });

  return NextResponse.json({
    status:      data.status,
    requestType: data.request_type,
    submittedAt: data.created_at,
    completedAt: data.fulfilled_at,
  });
}
