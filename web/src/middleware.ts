import { defineMiddleware } from "astro:middleware";

import { withSecurityHeaders } from "@/lib/security-headers";

// Prerendered pages run this at build time, where headers are discarded; they get
// the same headers from public/_headers instead.
export const onRequest = defineMiddleware(async (_context, next) =>
  withSecurityHeaders(await next()),
);
