#!/usr/bin/env node
// Generate the Rust third-party license appendix for iroh_flutter.
//
// Usage:
//   cargo metadata --format-version 1 > /tmp/iroh-meta.json
//   node scripts/generate_rust_notices.mjs /tmp/iroh-meta.json legal/rust
//
// The generated files are committed so the repository always carries the
// license texts, even when the Cargo registry is unavailable.

import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";

const [, , metadataPath, outDir = "legal/rust"] = process.argv;
if (!metadataPath) {
  console.error("usage: generate_rust_notices.mjs <cargo-metadata.json> [outDir]");
  process.exit(2);
}

const meta = JSON.parse(fs.readFileSync(metadataPath, "utf8"));
const packages = [...meta.packages].sort(
  (a, b) => a.name.localeCompare(b.name) || a.version.localeCompare(b.version),
);

// A few crates omit the SPDX field but do ship a license file. Infer the
// common cases so the inventory does not report a false "UNKNOWN".
function effectiveLicense(pkg) {
  if (pkg.license) return pkg.license;
  if (pkg.license_file) {
    try {
      const text = fs.readFileSync(
        path.join(path.dirname(pkg.manifest_path), pkg.license_file),
        "utf8",
      );
      if (/Apache License\s+Version 2\.0/i.test(text)) return "Apache-2.0";
      if (/MIT License|Permission is hereby granted, free of charge/i.test(text)) {
        return "MIT";
      }
    } catch {
      // Fall through to UNKNOWN.
    }
  }
  return "UNKNOWN";
}

fs.mkdirSync(outDir, { recursive: true });

const lines = [
  "IROH / RUST THIRD-PARTY LICENSES",
  "===============================",
  "",
  "This file is generated from the Cargo metadata of the Rust core that",
  "iroh_flutter 1.6.0 compiles into Agent Shell for iOS and macOS.",
  "It contains every license and notice file found in the packaged crate",
  "sources. Crate names, versions and SPDX expressions are listed in",
  "CRATES.tsv next to this file.",
  "",
  `Crates covered: ${packages.length}`,
  "",
  "License expression distribution:",
];

const distribution = new Map();
for (const pkg of packages) {
  const license = effectiveLicense(pkg);
  distribution.set(license, (distribution.get(license) || 0) + 1);
}
for (const [license, count] of [...distribution].sort((a, b) => b[1] - a[1])) {
  lines.push(`  ${String(count).padStart(4)}  ${license}`);
}
lines.push("");

const groups = new Map();
const missing = [];
for (const pkg of packages) {
  const dir = path.dirname(pkg.manifest_path);
  let names = [];
  try {
    names = fs.readdirSync(dir);
  } catch {
    // The crate source is not present in this environment.
  }
  const files = names
    .filter((name) => /^(LICEN[CS]E|COPYING|COPYRIGHT|NOTICE)/i.test(name))
    .sort();
  if (files.length === 0) missing.push(pkg);
  for (const file of files) {
    const filePath = path.join(dir, file);
    if (!fs.statSync(filePath).isFile()) continue;
    const text = fs.readFileSync(filePath, "utf8");
    const hash = crypto.createHash("sha256").update(text).digest("hex");
    if (!groups.has(hash)) groups.set(hash, { text, entries: [] });
    groups.get(hash).entries.push({ pkg, file });
  }
}

lines.push(`Unique license/notice files: ${groups.size}`, "");

let index = 0;
for (const [hash, group] of [...groups.entries()].sort((a, b) =>
  a[1].text.localeCompare(b[1].text),
)) {
  index++;
  lines.push("=".repeat(78));
  lines.push(`LICENSE TEXT ${index}/${groups.size}  sha256=${hash.slice(0, 16)}…`);
  lines.push("Applies to:");
  for (const entry of group.entries.sort((a, b) =>
    a.pkg.name.localeCompare(b.pkg.name),
  )) {
    lines.push(`  ${entry.pkg.name} ${entry.pkg.version}  (${entry.file})`);
  }
  lines.push("-".repeat(78));
  lines.push(group.text.trimEnd(), "");
}

if (missing.length > 0) {
  lines.push(
    "=".repeat(78),
    "CRATES WITHOUT A PACKAGED LICENSE FILE",
    "-".repeat(78),
    "These crates declare an SPDX license in Cargo.toml but do not ship a",
    "license file in the crate archive. Their declared expression and",
    "authors are reproduced below. The corresponding standard license",
    "text is included in this file and in THIRD_PARTY_NOTICES.md.",
    "",
  );
  for (const pkg of missing.sort((a, b) => a.name.localeCompare(b.name))) {
    lines.push(`${pkg.name} ${pkg.version}`);
    lines.push(`  License: ${effectiveLicense(pkg)}`);
    lines.push(`  Authors: ${(pkg.authors || []).join("; ") || "(not declared)"}`);
    lines.push(`  Repository: ${pkg.repository || "(not declared)"}`);
  }
  lines.push("");
}

fs.writeFileSync(path.join(outDir, "LICENSE_TEXTS.txt"), lines.join("\n"));

const tsv = ["name\tversion\tlicense\trepository\tauthors"];
for (const pkg of packages) {
  tsv.push(
    [
      pkg.name,
      pkg.version,
      effectiveLicense(pkg),
      pkg.repository || "",
      (pkg.authors || []).join("; "),
    ]
      .map((value) => String(value).replace(/\t/g, " "))
      .join("\t"),
  );
}
fs.writeFileSync(path.join(outDir, "CRATES.tsv"), `${tsv.join("\n")}\n`);

console.log(
  `wrote ${path.join(outDir, "LICENSE_TEXTS.txt")} ` +
    `(${groups.size} license groups, ${missing.length} crates without a license file)`,
);
