#!/usr/bin/env node
// Regenerate THIRD_PARTY_NOTICES.md from the current Flutter lockfile,
// the checked-in native/Rust license bundles, and the canonical license texts.
//
// Usage (from the repository root):
//   node scripts/generate_third_party_notices.mjs

import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";

const root = process.cwd();
const client = path.join(root, "client");
const flutterRoot = process.env.FLUTTER_ROOT || "/Users/kelthas/.flutter_sdk";

const deps = JSON.parse(
  execFileSync("dart", ["pub", "deps", "--json"], {
    cwd: client,
    encoding: "utf8",
    maxBuffer: 20 * 1024 * 1024,
  }),
);
const byName = new Map(deps.packages.map((pkg) => [pkg.name, pkg]));
const config = JSON.parse(
  fs.readFileSync(path.join(client, ".dart_tool/package_config.json"), "utf8"),
);
const byConfig = new Map(config.packages.map((pkg) => [pkg.name, pkg]));

const pubspec = fs.readFileSync(path.join(client, "pubspec.yaml"), "utf8");
const dependencyBlock = pubspec
  .split(/^dependencies:/m)[1]
  .split(/^dev_dependencies:/m)[0];
const productionRoots = [
  ...dependencyBlock.matchAll(/^  ([a-z0-9_]+):/gm),
].map((match) => match[1]);

const production = new Set();
const stack = [...productionRoots];
while (stack.length > 0) {
  const name = stack.pop();
  if (production.has(name)) continue;
  production.add(name);
  for (const child of byName.get(name)?.dependencies ?? []) {
    if (!production.has(child)) stack.push(child);
  }
}

function packageDir(name) {
  const entry = byConfig.get(name);
  if (!entry) return null;
  let uri = entry.rootUri;
  if (uri.startsWith("file://")) uri = decodeURIComponent(uri.slice(7));
  return path.resolve(client, ".dart_tool", uri);
}

function licenseInfo(name) {
  const version = byName.get(name)?.version ?? "";
  const dir = packageDir(name);
  let candidates = [];
  if (dir && fs.existsSync(dir)) {
    for (const file of fs.readdirSync(dir)) {
      if (/^(LICEN[CS]E|COPYING|COPYRIGHT)/i.test(file)) {
        candidates.push(path.join(dir, file));
      }
    }
  }
  if (
    candidates.length === 0 &&
    ["flutter", "flutter_localizations", "sky_engine", "flutter_web_plugins"].includes(name)
  ) {
    candidates.push(path.join(flutterRoot, "LICENSE"));
  }
  if (candidates.length === 0) {
    return { name, version, label: "UNKNOWN", copyright: "" };
  }
  const text = fs.readFileSync(candidates[0], "utf8");
  let label = "Other";
  if (name === "sky_engine") label = "Composite";
  else if (/Apache License\s+Version 2\.0/i.test(text)) label = "Apache-2.0";
  else if (/MIT License|Permission is hereby granted, free of charge/i.test(text)) {
    label = "MIT";
  } else if (/Redistribution and use in source and binary forms/i.test(text)) {
    label = /Neither the name/i.test(text) ? "BSD-3-Clause" : "BSD-2-Clause";
  }
  const copyright = [
    ...text.matchAll(/Copyright[\s\S]{0,120}?(?:\n|$)/gi),
  ]
    .map((match) => match[0].trim())
    .filter((line) => /\d{4}/.test(line))
    .slice(0, 2)
    .join("; ")
    .replace(/\|/g, "\\|");
  return { name, version, label, copyright };
}

const packages = [...production].sort().map(licenseInfo);
const notices = [];
for (const name of [...production].sort()) {
  const dir = packageDir(name);
  if (!dir || !fs.existsSync(dir)) continue;
  for (const file of fs.readdirSync(dir)) {
    if (/^NOTICE/i.test(file)) {
      notices.push({
        name,
        version: byName.get(name)?.version ?? "",
        text: fs.readFileSync(path.join(dir, file), "utf8").trim(),
      });
    }
  }
}
const groups = ["Apache-2.0", "BSD-3-Clause", "MIT", "Composite", "Other", "UNKNOWN"];

const rustTsv = fs
  .readFileSync(path.join(root, "legal/rust/CRATES.tsv"), "utf8")
  .trim()
  .split("\n")
  .slice(1)
  .map((line) => line.split("\t"));
const rustLicenses = new Map();
for (const row of rustTsv) {
  rustLicenses.set(row[2], (rustLicenses.get(row[2]) || 0) + 1);
}

const common = (name) =>
  fs.readFileSync(path.join(root, "legal/common", name), "utf8").trim();

const lines = [];
lines.push(
  "# Third-Party Notices",
  "",
  "Agent Shell 自身以 **AGPL-3.0-only** 发布。本文件列出随项目分发或编译进客户端的",
  "第三方软件、它们的许可证与归属信息。",
  "",
  "> This file is generated. Do not edit it by hand. Run",
  "> `node scripts/generate_third_party_notices.mjs` after changing dependencies.",
  "",
  "## 分发范围 / What ships",
  "",
  "| 分发物 | 包含的第三方代码 | 许可证文本在哪里 |",
  "| --- | --- | --- |",
  "| iOS / macOS 客户端 | Flutter engine、Dart SDK、pub 包、CocoaPods、iroh Rust core | App 内置 `NOTICES.Z`；完整文本另见本文件与 `legal/` |",
  "| GitHub Pages | 仅 HTML / CSS / PNG，不含编译代码 | 站点 `/LICENSE`、`/NOTICE`、`/third-party.html` |",
  "| 插件（Node） | 仅 Node 内置模块，无第三方运行时依赖 | 本文件 |",
  "| 仓库源码 | 上述依赖的源码引用，不包含其编译产物 | 本文件与 `legal/` |",
  "",
  "Flutter 在构建时会把所有 Dart / Flutter 包的许可证聚合为 App 内的",
  "`NOTICES.Z`。CocoaPods 与 iroh Rust core 不在该聚合文件中，因此它们的",
  "许可证文本随仓库放在 `legal/native/` 与 `legal/rust/`，发布二进制时必须一并附带。",
  "",
  "## Dart / Flutter 运行时依赖",
  "",
  "当前 `client/pubspec.lock`",
  `共 ${packages.length} 个生产依赖（含传递依赖）。构建/测试专用包`,
  "（`flutter_test`、`flutter_lints` 及其传递依赖）不进入客户端产物，未列入下表。",
  "完整许可证文本见 [`legal/flutter_NOTICES.txt`](legal/flutter_NOTICES.txt)。",
  "",
);
for (const label of groups) {
  const group = packages.filter((pkg) => pkg.label === label);
  if (group.length === 0) continue;
  lines.push(`### ${label} (${group.length})`, "");
  lines.push("| Package | Version | Copyright / attribution |");
  lines.push("| --- | --- | --- |");
  for (const pkg of group) {
    lines.push(
      `| \`${pkg.name}\` | ${pkg.version} | ${
        pkg.copyright || "See upstream license text"
      } |`,
    );
  }
  lines.push("");
}

lines.push(
  "## 上游 NOTICE 文件",
  "",
  "Apache-2.0 第 4(d) 条要求随分发携带上游 NOTICE 归属。以下为当前运行时依赖",
  "中实际带有 NOTICE 文件的包；文本按上游原样保留。",
  "",
);
if (notices.length === 0) {
  lines.push("当前运行时依赖中没有额外的 NOTICE 文件。", "");
} else {
  for (const notice of notices) {
    lines.push(`### \`${notice.name}\` ${notice.version}`, "", "```text");
    lines.push(notice.text, "```", "");
  }
}

lines.push(
  "## 原生依赖 / Native dependencies",
  "",
  "| Component | Version | License | Copyright / attribution |",
  "| --- | --- | --- | --- |",
  "| Flutter engine + Dart SDK | Flutter 3.50 / Dart 3.14 | BSD-3-Clause + bundled third-party notices | The Flutter Authors; see `NOTICES.Z` |",
  "| swift-collections | 1.1.1 | Apache-2.0 | Apple Inc. / Swift project; see `legal/native/swift-collections_LICENSE.txt` |",
  "| InternalCollectionsUtilities | 1.1.1 | Apache-2.0 | Part of swift-collections; same license |",
  "| OrderedSet | 6.0.3 | MIT + BSD-3-Clause (upstream file concatenates both) | Copyright (c) 2015, Weebly; see `legal/native/OrderedSet_LICENSE.txt` |",
  "| iroh_flutter / iroh_quic | 1.6.0 | Apache-2.0 | Copyright 2026 Leonardo Amoroso Custodio; see `legal/native/iroh_flutter_LICENSE.txt` |",
  "| mobile_scanner | 7.5.0 | BSD-3-Clause | Copyright (c) 2022, Julian Steenbakker; see `legal/native/mobile_scanner_LICENSE.txt` |",
  "| flutter_inappwebview (iOS/macOS) | 6.2.0-beta.3 | Apache-2.0 | Copyright 2023 Lorenzo Pichilli |",
  "| video_player_avfoundation | 2.12.6 | BSD-3-Clause | Copyright 2013 The Flutter Authors |",
  "| url_launcher_ios / url_launcher_macos | 6.4.2 / 3.2.6 | BSD-3-Clause | Copyright 2013 The Flutter Authors |",
  "| shared_preferences_foundation | 2.6.2 | BSD-3-Clause | Copyright 2013 The Flutter Authors |",
  "| path_provider_foundation | 2.6.0 | BSD-3-Clause | Copyright 2013 The Flutter Authors |",
  "",
  "## iroh Rust core",
  "",
  "`iroh_flutter` 会把一个 Rust 静态库编译进 iOS / macOS 客户端。该 Rust core",
  `解析出 ${rustTsv.length} 个 crate，许可证表达式分布如下：`,
  "",
  "| Declared license expression | Crates |",
  "| --- | --- |",
);
for (const [license, count] of [...rustLicenses].sort((a, b) => b[1] - a[1])) {
  lines.push(`| \`${license}\` | ${count} |`);
}
lines.push(
  "",
  "完整的 crate 清单（名称、版本、SPDX 表达式、仓库）见",
  "[`legal/rust/CRATES.tsv`](legal/rust/CRATES.tsv)；所有随 crate 归档的许可证与",
  "NOTICE 原文、以及缺少许可证文件的 crate 的归属说明，见",
  "[`legal/rust/LICENSE_TEXTS.txt`](legal/rust/LICENSE_TEXTS.txt)。",
  "",
  "## 第三方商标与界面素材",
  "",
  "ZCode、StepCode、MiniMax Code、DeepSeek Harness、Claude Code、Codex 的名称、",
  "图标与界面截图归各自权利人所有。本项目仅在说明兼容性、识别 Agent 入口时使用，",
  "不表示与任何官方团队存在隶属、代理或背书关系。这些素材不适用 AGPL-3.0。",
  "详见 [`NOTICE.md`](NOTICE.md)。",
  "",
  "## 完整许可证文本",
  "",
  "以下为客户端主要第三方许可证的通用文本。逐包版权行见上面的表格；",
  "Flutter / Dart 的完整聚合文本见 `legal/flutter_NOTICES.txt`。",
  "",
  "### Apache License 2.0",
  "",
  "```text",
  common("APACHE-2.0.txt"),
  "```",
  "",
  "### BSD 3-Clause License",
  "",
  "```text",
  common("BSD-3-Clause.txt"),
  "```",
  "",
  "### MIT License",
  "",
  "```text",
  common("MIT.txt"),
  "```",
  "",
  "## 发布二进制时的检查清单",
  "",
  "1. 确认 `.app` 内包含 Flutter 生成的 `NOTICES.Z`。",
  "2. 把 `LICENSE`、`NOTICE.md`、`THIRD_PARTY_NOTICES.md` 与整个 `legal/`",
  "   目录放进发布压缩包（或 DMG 的 `Licenses` 目录）。",
  "3. 如果新增 pub / CocoaPods / Cargo 依赖，先运行",
  "   `node scripts/generate_third_party_notices.mjs`，并重新生成 Rust 附录。",
  "4. 如果发布页面包含编译后的 WebAssembly / JavaScript，必须同时提供其",
  "   上游许可证与 NOTICE，不能只放项目自己的 AGPL。",
  "",
  "---",
  "",
  "Generated from `client/pubspec.lock`, CocoaPods lockfiles and iroh_flutter's",
  "Cargo metadata. License texts are reproduced verbatim from the upstream",
  "packages; copyright remains with their respective owners.",
);

fs.writeFileSync(path.join(root, "THIRD_PARTY_NOTICES.md"), `${lines.join("\n")}\n`);
console.log(
  `wrote THIRD_PARTY_NOTICES.md (${packages.length} Dart packages, ` +
    `${rustTsv.length} Rust crates)`,
);
