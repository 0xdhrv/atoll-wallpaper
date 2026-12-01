# Atoll website

The site for [Atoll](../README.md): Astro on Cloudflare Workers, with Vite+ for linting,
formatting, type checks and tests, Tailwind CSS v4 and shadcn. The home page runs a live
Atoll scene in the browser (`AtollStage`).

| Layer       | Tool                                                                |
| ----------- | ------------------------------------------------------------------- |
| Framework   | Astro 7, `@astrojs/cloudflare` (Workers), `@astrojs/react` islands  |
| Toolchain   | Vite+ (`vp`): Oxlint (type-aware), Oxfmt, Vitest, task runner       |
| Styling     | Tailwind CSS v4 (`@tailwindcss/vite`), shadcn `base-lyra` + Base UI |
| Git hooks   | Lefthook (pre-commit, pre-push, commit-msg)                         |
| Code health | fallow (dead code, dupes, complexity, audit, security candidates)   |
| Security    | gitleaks, osv-scanner, zizmor, Dependabot                           |

Run every command below from `web/`. CI lives at the repository root in
`.github/workflows/web.yml` and runs only when `web/` changes.

## Requirements

- Node 24 (`.nvmrc`) and pnpm 12 (pinned in `devEngines`; Vite+ downloads it if missing)
- Optional for hooks, required in CI: [gitleaks](https://github.com/gitleaks/gitleaks#installing)
  and [osv-scanner](https://google.github.io/osv-scanner/installation/). Hooks skip them with
  an install hint when they're missing.

```sh
brew install gitleaks osv-scanner
```

## Develop

```sh
vp run dev        # astro dev on the real Workers runtime (workerd)
vp run build      # astro build → dist/
vp run preview    # serve the build with workerd
```

Astro owns dev, build and preview. Don't use `vp dev` or `vp build`: they start a plain
Vite server or build and bypass Astro.

| Script             | What it runs                                                         |
| ------------------ | -------------------------------------------------------------------- |
| `vp lint`          | Oxlint with type-aware rules, including `.astro` frontmatter/scripts |
| `vp fmt`           | Oxfmt, with import sorting and Tailwind class sorting (`.astro` too) |
| `vp test`          | Vitest (`src/**/*.test.ts`, `tests/**/*.test.ts`)                    |
| `vp run typecheck` | `wrangler types` then `astro check`                                  |
| `vp run check`     | lint, format check, typecheck and tests: what CI gates on            |
| `vp run quality`   | `fallow health`, `fallow dead-code`, `fallow dupes`                  |
| `vp run security`  | `fallow security` (+ hardcoded secrets), gitleaks, osv-scanner       |
| `vp run deploy`    | build and `wrangler deploy`                                          |

All lint, format and test config lives in `vite.config.ts`.

### Layout

```text
src/
  pages/        routes (src/pages/api/* for server endpoints)
  layouts/      Layout.astro: meta tags, theme script, fonts, skip link, header
  middleware.ts security headers on on-demand responses
  components/   UI; components/ui/ holds shadcn components
  lib/          pure, tested logic (keep it out of .astro files)
  styles/       global.css: Tailwind, theme tokens, base layer
tests/          integration tests (route handlers)
```

Pages are prerendered by default. Add `export const prerender = false` to anything that
must run per request; `src/pages/api/health.ts` is an example.

### UI

Add shadcn components as you need them:

```sh
pnpm dlx shadcn@latest add dialog
```

The CLI isn't a dependency: its Tailwind helpers are vendored in `src/styles/shadcn.css`
(refresh that file when you move to a newer shadcn). If `shadcn add` puts `shadcn` back in
`package.json`, remove it.

They're React, so hydrate them only where they're interactive (`client:load`,
`client:visible`, ...). Static markup stays in `.astro`. Use `cn()` from `src/lib/utils.ts`
for conditional classes, and keep custom CSS to the `@theme` tokens and `@layer` rules in
`src/styles/global.css`.

Dark mode is class-based (`.dark` on `<html>`). An inline script in `Layout.astro` applies
the stored choice (light, dark or system) before first paint, so there's no flash.

## Configuration

**Env vars** are declared in `astro.config.mjs` under `env.schema` and imported from
`astro:env/client` or `astro:env/server`, so they're typed and validated.

**Secrets** go in `.dev.vars` locally (copy `.dev.vars.example`) and
`pnpm exec wrangler secret put NAME` in production. Never commit them.

**Bindings** (KV, D1, R2, ...) go in `wrangler.jsonc`; there are commented examples. After
changing it, run `vp run generate-types` and read bindings with
`import { env } from "cloudflare:workers"`.

The Cloudflare adapter enables a `SESSION` KV binding (for `Astro.session`) and an
`IMAGES` binding (for image optimisation). Wrangler provisions them on first deploy. If you
don't want them, set `session: false` in the Astro config or pass a different
`imageService` to `cloudflare()` in `astro.config.mjs`.

**SEO.** `Layout.astro` writes the title, description, canonical URL and Open Graph tags
from its props and `SITE`. `@astrojs/sitemap` builds `sitemap-index.xml` and
`src/pages/robots.txt.ts` points at it. Pass `noindex` to keep a page out (the 404 does).
There's no default `og:image`; add one per project.

**Security headers.** Astro writes a per-page CSP `<meta>` with hashes for every script
and style it emits (`security.csp` in `astro.config.mjs`), so inline scripts need no
`'unsafe-inline'`. CSP can't be tested in `dev`; use `build` and `preview`. The other
headers (`frame-ancestors`, HSTS, `nosniff`, ...) are in `src/lib/security-headers.ts`:
`public/_headers` applies them to static assets and `src/middleware.ts` to on-demand
routes. A test fails if the two drift apart.

## Deploy

```sh
pnpm exec wrangler login
vp run deploy
```

Or connect the repo in the Cloudflare dashboard (Workers → Create → Import a repository)
with build command `pnpm run build` and deploy command `pnpm exec wrangler deploy`.

### Cost

Static pages are served as Workers static assets, which are free and unmetered. Only
requests that reach the Worker (server routes like `/api/health`) count against the
Workers free plan (100,000 requests/day). A small site usually costs nothing; beyond that,
the Workers Paid plan starts at $5/month. Check
[Cloudflare's pricing](https://developers.cloudflare.com/workers/platform/pricing/) for
current numbers.

## Fonts

The type follows site-26: Inter (body), Cormorant Garamond (serif), Berkeley Mono (code)
and a handwriting face. They load through Astro's Fonts API (`astro.config.mjs`); only the
Inter core is preloaded. Each font is a core file plus an extended file split by
`unicode-range`.

- **Inter and Cormorant Garamond** are under the SIL Open Font License, so they're
  committed in `src/assets/fonts/` with their licenses in `licenses/`.
- **Berkeley Mono and the handwriting font** are commercially licensed for use, not
  redistribution. `src/assets/fonts/licensed/` is gitignored: put your own licensed copies
  there to get them locally. Without them the site builds with fallbacks.

A licensed family is used only when all its files are present; otherwise the build warns
and the stacks fall back to `ui-monospace` and `cursive`. To drop one, delete its files. To
swap one, replace the files under the same names or change the list in
`src/lib/licensed-fonts.ts` and the ranges in `astro.config.mjs`.

## Quality and security

| Concern                                   | Tool                                        | Runs                              |
| ----------------------------------------- | ------------------------------------------- | --------------------------------- |
| Lint, format, types                       | `vp lint`, `vp fmt`, `astro check`          | pre-commit, pre-push, CI          |
| Dead code, dupes, complexity, cycles      | fallow                                      | pre-push (`audit`), CI (full)     |
| Risky patterns, hardcoded secrets in code | `fallow security`                           | CI                                |
| Secrets in staged changes and history     | gitleaks                                    | pre-commit (staged), CI (history) |
| Vulnerable dependencies                   | osv-scanner on `pnpm-lock.yaml`             | CI, lockfile changes, weekly      |
| Workflow security                         | zizmor                                      | CI when `.github/` changes        |
| Dependency updates                        | Dependabot, grouped weekly, actions on SHAs | weekly                            |

**Hooks** (`lefthook.yml`) stay fast. Pre-commit formats and lints staged files (fixes are
re-staged) and scans them with gitleaks. Pre-push runs typecheck, tests and `fallow audit`,
and skips jobs when no relevant files changed. Commit messages follow Conventional Commits.
CI is the real gate: skip hooks with `--no-verify` or `LEFTHOOK=0`. Lefthook is the only
hook manager; don't enable `vp hooks` or Husky.

**Suppressions** sit next to what they suppress and each one has a reason:
`.fallowrc.json` (false positives), `osv-scanner.toml` (ignores with an expiry date), and
inline `fallow-ignore-next-line` comments. `fallow security` needs two passes, because
`hardcoded-secret` only runs when explicitly included and `include` is a whitelist. The
second pass uses `.fallowrc.secrets.json`.

Report vulnerabilities as described in [SECURITY.md](../SECURITY.md).

## License

MIT. Fonts carry their own licenses; see [Fonts](#fonts).
