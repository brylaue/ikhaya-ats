import type { Config } from "@netlify/functions";
import { invokeCron } from "./_invoke-cron.mjs";

/** Fires 18/24/36-month placement re-engagement alerts. Daily 13:00 UTC. */
export default async () => invokeCron("/api/cron/placement-anniversaries");

export const config: Config = { schedule: "0 13 * * *" };
