import type { Embedding } from "@/lib/embeddings";
import { Pool } from "pg";

export interface SearchRow {
  entity_type: string;
  entity_id: string;
  label: string;
  sublabel: string;
  href: string;
  similarity: string | number;
}

export interface DbClient {
  searchAll(
    embedding: Embedding,
    agencyId: string,
    limit: number,
    threshold: number
  ): Promise<SearchRow[]>;
}

declare global {
  var atsDatabasePool: Pool | undefined;
}

function positiveInteger(value: string | undefined, fallback: number): number {
  const parsed = Number.parseInt(value ?? "", 10);
  return Number.isInteger(parsed) && parsed > 0 ? parsed : fallback;
}

function sslConfig(connectionString: string) {
  const url = new URL(connectionString);
  const isLocal = ["localhost", "127.0.0.1", "::1"].includes(url.hostname);
  const sslDisabled = url.searchParams.get("sslmode") === "disable";

  return isLocal || sslDisabled ? undefined : true;
}

function getPool(): Pool {
  if (globalThis.atsDatabasePool) return globalThis.atsDatabasePool;

  const connectionString = process.env.DATABASE_URL;
  if (!connectionString) {
    throw new Error("DATABASE_URL environment variable is not set");
  }

  const pool = new Pool({
    connectionString,
    max: positiveInteger(process.env.DB_POOL_MAX, 3),
    idleTimeoutMillis: positiveInteger(process.env.DB_POOL_IDLE_TIMEOUT_MS, 10_000),
    connectionTimeoutMillis: positiveInteger(process.env.DB_POOL_CONNECT_TIMEOUT_MS, 10_000),
    allowExitOnIdle: true,
    ssl: sslConfig(connectionString),
  });

  pool.on("error", (error) => {
    console.error("[database] Idle pool client error:", error);
  });

  globalThis.atsDatabasePool = pool;
  return pool;
}

export const db: DbClient = {
  async searchAll(embedding, agencyId, limit, threshold) {
    const result = await getPool().query<SearchRow>(
      `SELECT * FROM search_all(
        $1::vector,
        $2::uuid,
        $3::int,
        $4::float
      )`,
      [`[${embedding.join(",")}]`, agencyId, limit, threshold]
    );

    return result.rows;
  },
};
