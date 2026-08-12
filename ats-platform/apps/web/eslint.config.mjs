import { dirname } from "path";
import { fileURLToPath } from "url";
import { FlatCompat } from "@eslint/eslintrc";
import unusedImports from "eslint-plugin-unused-imports";

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

const compat = new FlatCompat({ baseDirectory: __dirname });

/**
 * ESLint flat config.
 *
 * `next lint` is deprecated in Next 15 and removed in 16, and this project had
 * no lint config at all — nothing was ever linted. Rules are split into two
 * tiers deliberately:
 *
 *   - errors  → things that break the build or ship bugs. Enforced hard.
 *   - warns   → the 196-usage `any` debt and friends. Warned so the codebase
 *               goes green today and the debt can be burned down file by file
 *               without blocking every PR on unrelated cleanup.
 *
 * CI runs with --max-warnings=0 disabled for now; flip it on once `any` is
 * under control (see CLEANUP_AND_COMPLETION_PLAN.md, P2-3).
 */
const eslintConfig = [
  ...compat.extends("next/core-web-vitals", "next/typescript"),
  {
    ignores: [
      ".next/**",
      "node_modules/**",
      "next-env.d.ts",
      "netlify/**",
    ],
  },
  {
    plugins: { "unused-imports": unusedImports },
    rules: {
      // ── Errors: real defects ────────────────────────────────────────────
      // `log` is banned but `info` is allowed: these are operational logs that
      // land in Netlify function output and are genuinely useful in production.
      // The distinction keeps debug printf-ing out while preserving telemetry.
      "no-console": ["error", { allow: ["info", "warn", "error"] }],

      // unused-imports supersedes the base rule and is auto-fixable, so dead
      // imports get stripped by `pnpm lint:fix` instead of accumulating.
      "@typescript-eslint/no-unused-vars": "off",
      "unused-imports/no-unused-imports": "error",
      "unused-imports/no-unused-vars": [
        "error",
        { args: "after-used", argsIgnorePattern: "^_", varsIgnorePattern: "^_", caughtErrors: "none" },
      ],

      // Cosmetic-only: flags apostrophes and quotes in JSX copy. React escapes
      // these correctly on its own, so this rule produces 60 findings of pure
      // noise across the marketing and empty-state copy. Off by choice.
      "react/no-unescaped-entities": "off",

      // ── Warnings: existing debt, tracked not blocking ───────────────────
      "@typescript-eslint/no-explicit-any": "warn",
      "react-hooks/exhaustive-deps": "warn",
    },
  },
];

export default eslintConfig;
