// Response headers for every page. Static assets get them from public/_headers
// (Workers reads it at deploy); on-demand routes get them from src/middleware.ts.
// A test keeps the two in sync. The CSP for scripts and styles is a <meta> tag
// Astro writes per page (security.csp in astro.config.mjs); frame-ancestors only
// works as a header, so it lives here.
export const SECURITY_HEADERS = {
  "Content-Security-Policy": "frame-ancestors 'none'",
  "Cross-Origin-Opener-Policy": "same-origin",
  "Permissions-Policy": "camera=(), microphone=(), geolocation=()",
  "Referrer-Policy": "strict-origin-when-cross-origin",
  "Strict-Transport-Security": "max-age=63072000",
  "X-Content-Type-Options": "nosniff",
  "X-Frame-Options": "DENY",
} as const;

export function withSecurityHeaders(response: Response): Response {
  for (const [name, value] of Object.entries(SECURITY_HEADERS)) {
    if (!response.headers.has(name)) response.headers.set(name, value);
  }
  return response;
}
