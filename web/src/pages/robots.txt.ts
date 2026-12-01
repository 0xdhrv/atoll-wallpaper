import type { APIRoute } from "astro";

import { robotsTxt } from "@/lib/robots";

// Prerendered; the sitemap URL comes from `site` in astro.config.mjs.
export const GET: APIRoute = ({ site }) =>
  new Response(robotsTxt(site), { headers: { "Content-Type": "text/plain; charset=utf-8" } });
