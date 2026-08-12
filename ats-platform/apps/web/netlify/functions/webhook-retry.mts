import type { Config } from "@netlify/functions";
import { invokeCron } from "./_invoke-cron.mjs";

/** Retries failed outbound webhook deliveries. Every minute. */
export default async () => invokeCron("/api/cron/webhook-retry");

export const config: Config = { schedule: "* * * * *" };
