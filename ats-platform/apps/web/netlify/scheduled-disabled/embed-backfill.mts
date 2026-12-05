import type { Config } from "@netlify/functions";
import { invokeCron } from "./_invoke-cron.mjs";

/** Drains the pending embedding job queue. Every 10 minutes. */
export default async () => invokeCron("/api/cron/embed-backfill");

export const config: Config = { schedule: "*/10 * * * *" };
