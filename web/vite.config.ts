import { getViteConfig } from "astro/config";
import { defineConfig } from "vite-plus";

// Vite+ owns lint, format, typecheck, tests and task caching. Astro owns dev,
// build and preview: run them with `vp run dev|build|preview`, never `vp dev` or
// `vp build`, which would start a plain Vite server or build and bypass Astro.
//
// getViteConfig wraps the config with Astro's Vite setup so tests resolve
// `astro:*` virtual modules (astro:env, astro:assets) the same way the app does.
export default defineConfig(
  getViteConfig({
    lint: {
      jsPlugins: [{ name: "vite-plus", specifier: "vite-plus/oxlint-plugin" }],
      plugins: ["eslint", "typescript", "react", "jsx-a11y", "unicorn", "oxc", "import", "vitest"],
      options: { typeAware: true, typeCheck: true },
      categories: {
        correctness: "error",
        suspicious: "warn",
      },
      env: { browser: true, node: true },
      settings: { react: { version: "19.3" } },
      ignorePatterns: [
        ".astro/**",
        ".wrangler/**",
        "dist/**",
        "node_modules/**",
        "public/**",
        "worker-configuration.d.ts",
      ],
      rules: {
        "vite-plus/prefer-vite-plus-imports": "error",
        "react/react-in-jsx-scope": "off",
        "typescript/no-floating-promises": "error",
        "typescript/no-misused-promises": "error",
        "typescript/await-thenable": "error",
        "typescript/no-unnecessary-type-assertion": "warn",
        // Stylesheets are imported for their side effect.
        "import/no-unassigned-import": ["warn", { allow: ["**/*.css"] }],
      },
      overrides: [
        {
          // Tests stub partial framework objects (e.g. an APIContext with only a request).
          files: ["**/*.test.ts"],
          rules: { "typescript/no-unsafe-type-assertion": "off" },
        },
      ],
    },
    fmt: {
      ignorePatterns: [
        ".astro/**",
        ".wrangler/**",
        "dist/**",
        "pnpm-lock.yaml",
        "worker-configuration.d.ts",
      ],
      astro: true,
      sortImports: true,
      sortTailwindcss: {
        stylesheet: "./src/styles/global.css",
        functions: ["cn", "clsx", "cva"],
      },
    },
    test: {
      include: ["src/**/*.test.ts", "src/**/*.test.tsx", "tests/**/*.test.ts"],
    },
  }),
);
