export function robotsTxt(site: URL | undefined): string {
  const lines = ["User-agent: *", "Allow: /"];
  if (site) lines.push("", `Sitemap: ${new URL("sitemap-index.xml", site).href}`);
  return `${lines.join("\n")}\n`;
}
