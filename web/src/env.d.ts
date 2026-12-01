/// <reference types="astro/client" />

// For the linter's type checker, which can't parse .astro files: tests import pages
// to render them. `astro check` resolves the real component types instead.
declare module "*.astro" {
  const Component: import("astro/runtime/server/index.js").AstroComponentFactory;
  export default Component;
}
