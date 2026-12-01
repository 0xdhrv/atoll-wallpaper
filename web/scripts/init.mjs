// Renames a fresh copy of the template: the package and Worker name, the
// SITE_NAME default and the production origin.
//
// Usage: pnpm run init <name> <https://your.domain>
import { readFileSync, writeFileSync } from "node:fs";

const [name, site] = process.argv.slice(2);

if (!name || !site) {
  console.error("usage: pnpm run init <name> <https://your.domain>");
  process.exit(2);
}
// Worker names: lowercase letters, digits and dashes, up to 63 characters.
if (!/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(name)) {
  console.error(`✗ "${name}" isn't a valid Worker name (lowercase letters, digits, dashes).`);
  process.exit(2);
}
let origin;
try {
  origin = new URL(site).origin;
} catch {
  console.error(`✗ "${site}" isn't a URL.`);
  process.exit(2);
}

/**
 * @param {string} file
 * @param {[RegExp, string][]} replacements
 */
function edit(file, replacements) {
  let text = readFileSync(file, "utf8");
  for (const [pattern, replacement] of replacements) {
    if (!pattern.test(text)) {
      console.error(`✗ ${file}: no match for ${pattern}; was it already changed?`);
      process.exit(1);
    }
    text = text.replace(pattern, replacement);
  }
  writeFileSync(file, text);
  console.log(`✓ ${file}`);
}

edit("package.json", [[/"name": "[^"]*"/, `"name": "${name}"`]]);
edit("wrangler.jsonc", [[/"name": "[^"]*"/, `"name": "${name}"`]]);
edit("astro.config.mjs", [
  [/(SITE_NAME: envField\.string\(\{[^}]*default: )"[^"]*"/, `$1"${name}"`],
  [/const SITE = "[^"]*";/, `const SITE = "${origin}";`],
]);
