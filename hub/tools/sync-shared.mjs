#!/usr/bin/env node
// Keeps Lio Hub using the SAME code and data as Lio Tweaks:
//   public/assets/js/data-guides.js   -> hub/ui/shared/data-guides.js    (free guides + Pro guide titles)
//   netlify/lib/entitlements.mjs      -> hub/ui/shared/entitlements.mjs  (who owns what; same rules as the server)
//   packs-src/app/LioEngine.ps1       -> hub/src-tauri/engine/engine-hashes.json (fingerprint of the tested engine,
//                                        as packaged in the pack zips: UTF-8 BOM + CRLF)
// Run:  node hub/tools/sync-shared.mjs          (copy)
//       node hub/tools/sync-shared.mjs --check  (fail if anything is out of date; used by the tests)
import { createHash } from "node:crypto";
import { readFileSync, writeFileSync } from "node:fs";
import { fileURLToPath } from "node:url";
import path from "node:path";

const HUB = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const REPO = path.resolve(HUB, "..");
const check = process.argv.includes("--check");
const COPIES = [
  ["public/assets/js/data-guides.js", "ui/shared/data-guides.js"],
  ["netlify/lib/entitlements.mjs", "ui/shared/entitlements.mjs"],
];

export function packagedEngineHash(source) {
  const text = source.toString("utf8").replace(/^﻿/, "").replace(/\r\n/g, "\n").replace(/\n/g, "\r\n");
  return createHash("sha256").update(Buffer.concat([Buffer.from([0xef, 0xbb, 0xbf]), Buffer.from(text, "utf8")])).digest("hex");
}

export function run({ check = false } = {}) {
  const problems = [];
  for (const [from, to] of COPIES) {
    const src = readFileSync(path.join(REPO, from));
    const dest = path.join(HUB, to);
    let cur = null; try { cur = readFileSync(dest); } catch { /* new */ }
    if (cur && cur.equals(src)) continue;
    if (check) problems.push(`${to} is out of date with ${from}`); else writeFileSync(dest, src);
  }
  const hashFile = path.join(HUB, "src-tauri/engine/engine-hashes.json");
  const cur = JSON.parse(readFileSync(hashFile, "utf8"));
  const hash = packagedEngineHash(readFileSync(path.join(REPO, "packs-src/app/LioEngine.ps1")));
  if (!cur.sha256.includes(hash)) {
    if (check) problems.push("engine-hashes.json doesn't include the current LioEngine.ps1 fingerprint");
    else { cur.sha256 = [hash]; writeFileSync(hashFile, JSON.stringify(cur, null, 2) + "\n"); }
  }
  return problems;
}

if (process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1])) {
  const problems = run({ check });
  if (problems.length) { console.error(problems.join("\n")); process.exit(1); }
  console.log(check ? "Shared files are up to date." : "Shared files synced.");
}
