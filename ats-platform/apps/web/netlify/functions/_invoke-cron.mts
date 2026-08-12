/**
 * Shared helper for scheduled functions.
 *
 * Each cron endpoint under /api/cron/* already fails closed on a missing
 * CRON_SECRET and expects `Authorization: Bearer <CRON_SECRET>`. These
 * scheduled functions are thin triggers — all logic stays in the route
 * handlers so behaviour is identical whether fired by the scheduler or
 * invoked manually during debugging.
 */

/** Base URL of the deployed site. Netlify injects URL/DEPLOY_URL at runtime. */
function siteUrl(): string {
  return (
    process.env.NEXT_PUBLIC_APP_URL ||
    process.env.URL ||
    process.env.DEPLOY_URL ||
    "http://localhost:3000"
  ).replace(/\/$/, "");
}

export async function invokeCron(path: string): Promise<Response> {
  const secret = process.env.CRON_SECRET;
  if (!secret) {
    // Fail closed and loudly: a scheduled function that silently no-ops is
    // worse than one that errors, because the dashboard stays green.
    console.error(`[cron] CRON_SECRET not set — refusing to invoke ${path}`);
    return new Response("CRON_SECRET not configured", { status: 500 });
  }

  const target = `${siteUrl()}${path}`;
  const started = Date.now();

  try {
    const res = await fetch(target, {
      method: "GET",
      headers: { Authorization: `Bearer ${secret}` },
    });
    const ms = Date.now() - started;
    const body = await res.text();

    if (!res.ok) {
      console.error(`[cron] ${path} → ${res.status} in ${ms}ms: ${body.slice(0, 500)}`);
      return new Response(body, { status: res.status });
    }

    console.log(`[cron] ${path} → 200 in ${ms}ms`);
    return new Response(body, { status: 200 });
  } catch (err) {
    console.error(`[cron] ${path} failed to invoke:`, err);
    return new Response("Invocation failed", { status: 502 });
  }
}
