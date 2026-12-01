# Agent notes

## Commands

- Dev, build, preview: `vp run dev`, `vp run build`, `vp run preview` (Astro). Never `vp dev` / `vp build`.
- Before handing work back: `vp run check` (lint, fmt check, `astro check`, tests).
- Lint/format/test config lives only in `vite.config.ts`. Don't add ESLint, Prettier, or `.oxlintrc`/`.oxfmtrc` files.
- Git hooks are Lefthook only (`lefthook.yml`). Don't run `vp config` hooks or add Husky.

## Code

- Routes in `src/pages`, pure logic in `src/lib` (with tests), UI in `src/components`.
- Zero client JS by default; hydrate React islands only where interactive.
- Tailwind utilities in markup; theme tokens in `src/styles/global.css`; `cn()` for conditional classes.
- Config via `astro:env` (schema in `astro.config.mjs`); bindings via `import { env } from "cloudflare:workers"`.
- Never commit secrets (`.dev.vars`).
- The repo is public. The licensed fonts in `src/assets/fonts/licensed/` are gitignored; never commit them or any other commercially licensed asset.

## Astro docs

- [Routing](https://docs.astro.build/en/guides/routing/), [components](https://docs.astro.build/en/basics/astro-components/), [framework components](https://docs.astro.build/en/guides/framework-components/), [styling](https://docs.astro.build/en/guides/styling/), [Cloudflare adapter](https://docs.astro.build/en/guides/integrations-guide/cloudflare/)
