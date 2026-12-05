import type { Config } from "@netlify/functions";
import { invokeCron } from "./_invoke-cron.mjs";

/** Polls Gmail/Graph for messages missed by webhooks. Every 5 minutes. */
export default async () => invokeCron("/api/cron/email-fallback-poll");

export const config: Config = { schedule: "*/5 * * * *" };
