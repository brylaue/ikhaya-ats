import type { Config } from "@netlify/functions";
import { invokeCron } from "./_invoke-cron.mjs";

/** Drains the pending resume-parse queue. Every 10 minutes. */
export default async () => invokeCron("/api/cron/parse-resumes");

export const config: Config = { schedule: "*/10 * * * *" };
