import type { Config } from "@netlify/functions";
import { invokeCron } from "./_invoke-cron.mjs";

/** Renews Gmail watch + Graph subscriptions before they expire. Every 6 hours. */
export default async () => invokeCron("/api/cron/email-refresh-subscriptions");

export const config: Config = { schedule: "0 */6 * * *" };
