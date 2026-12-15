import { defineConfig, globalIgnores } from "eslint/config";
import nextVitals from "eslint-config-next/core-web-vitals";
import nextTs from "eslint-config-next/typescript";

const eslintConfig = defineConfig([
  ...nextVitals,
  ...nextTs,
  { files: ["src/components/block/dashboard-shell*.tsx"], rules: { "@typescript-eslint/ban-ts-comment": "off" } },
  { files: ["src/components/workbench.tsx"], rules: { "react-hooks/set-state-in-effect": "off" } },
  // Override default ignores of eslint-config-next.
  globalIgnores([
    // Default ignores of eslint-config-next:
    ".next/**",
    "out/**",
    "build/**",
    "next-env.d.ts",
    // The Salesforce DX project is Apex and metadata, not part of the web app.
    "salesforce/**",
  ]),
]);

export default eslintConfig;
