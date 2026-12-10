"use client";

/**
 * Fees billed vs. collected, per month. Kept in its own module so pages can
 * load recharts (~100 KB gzipped) lazily via next/dynamic instead of shipping
 * it in the page's first-load bundle.
 */

import {
  BarChart,
  Bar,
  XAxis,
  YAxis,
  CartesianGrid,
  Tooltip,
  ResponsiveContainer,
} from "recharts";
import { formatSalary } from "@/lib/utils";

export interface RevenuePoint {
  month:     string;
  fees:      number;
  collected: number;
}

function ChartTooltip({ active, payload, label }: { active?: boolean; payload?: { value: number; name: string; fill: string }[]; label?: string }) {
  if (!active || !payload?.length) return null;
  return (
    <div className="rounded-lg border border-border bg-card p-2.5 shadow-lg text-xs">
      <p className="font-semibold text-foreground mb-1">{label}</p>
      {payload.map((p) => (
        <p key={p.name} className="text-muted-foreground">
          {p.name === "fees" ? "Fees billed" : "Collected"}: <span className="font-semibold text-foreground">{formatSalary(p.value, "USD", true)}</span>
        </p>
      ))}
    </div>
  );
}

export default function RevenueBarChart({ data, height = 220 }: { data: RevenuePoint[]; height?: number }) {
  return (
    <ResponsiveContainer width="100%" height={height}>
      <BarChart data={data} barGap={4}>
        <CartesianGrid strokeDasharray="3 3" stroke="var(--color-border)" vertical={false} />
        <XAxis dataKey="month" tick={{ fontSize: 11, fill: "var(--color-muted-foreground)" }} axisLine={false} tickLine={false} />
        <YAxis tickFormatter={(v) => `$${v / 1000}k`} tick={{ fontSize: 11, fill: "var(--color-muted-foreground)" }} axisLine={false} tickLine={false} />
        <Tooltip content={<ChartTooltip />} />
        <Bar dataKey="fees"      name="fees"      fill="#6366f1" radius={[4, 4, 0, 0]} />
        <Bar dataKey="collected" name="collected" fill="#10b981" radius={[4, 4, 0, 0]} />
      </BarChart>
    </ResponsiveContainer>
  );
}
