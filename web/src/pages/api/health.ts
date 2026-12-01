import type { APIRoute } from "astro";
import { SITE_NAME } from "astro:env/client";

import { healthPayload } from "@/lib/health";

// Rendered on request by the Worker; every other page is prerendered at build time.
export const prerender = false;

export const GET: APIRoute = () =>
  Response.json(healthPayload(SITE_NAME), {
    headers: { "Cache-Control": "no-store" },
  });
