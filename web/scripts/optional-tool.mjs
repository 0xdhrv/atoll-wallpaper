// Runs a non-npm tool (gitleaks, osv-scanner) if it is installed.
// Locally a missing binary is skipped with a hint so hooks never break for
// contributors who haven't installed it; in CI (CI=true) it fails instead.
//
// Usage: node scripts/optional-tool.mjs <binary> [args...]
import { spawnSync } from "node:child_process";

const INSTALL = {
  gitleaks: "brew install gitleaks  (or https://github.com/gitleaks/gitleaks#installing)",
  "osv-scanner":
    "brew install osv-scanner  (or https://google.github.io/osv-scanner/installation/)",
};

const [binary, ...args] = process.argv.slice(2);
if (!binary || !Object.hasOwn(INSTALL, binary)) {
  console.error(
    `usage: node scripts/optional-tool.mjs <${Object.keys(INSTALL).join("|")}> [args...]`,
  );
  process.exit(2);
}

// `binary` is allowlisted above and no shell is involved; args come from our own scripts.
// fallow-ignore-next-line security-sink
const result = spawnSync(binary, args, { stdio: "inherit" });

if (result.error && "code" in result.error && result.error.code === "ENOENT") {
  const hint = INSTALL[binary] ?? "see README";
  if (process.env.CI) {
    console.error(`✗ ${binary} is required in CI but was not found. Install: ${hint}`);
    process.exit(1);
  }
  console.warn(`⚠ Skipping ${binary}: not installed. Install: ${hint}`);
  process.exit(0);
}

if (result.error) throw result.error;
process.exit(result.status ?? 1);
