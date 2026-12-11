# Releasing / 发布检查清单

本项目当前在 GitHub Release 中只发布**源码**（tag + source archive），没有上传
二进制。源码包本身不包含第三方编译产物，但仍需保留许可证与 NOTICE。

一旦上传 `.app`、DMG、zip、IPA 或任何包含编译代码的产物，必须按下面执行。

## 1. 重新生成许可证文本

```sh
cd client
flutter test                       # 重新生成 build/unit_test_assets/NOTICES.Z
cd ..
gzip -dc client/build/unit_test_assets/NOTICES.Z > legal/flutter_NOTICES.txt

node scripts/generate_third_party_notices.mjs
```

Rust 依赖变化时，按 [legal/README.md](legal/README.md) 重新生成
`legal/rust/LICENSE_TEXTS.txt` 与 `legal/rust/CRATES.tsv`。

## 2. 检查 App 内的 NOTICES.Z

```sh
find client/build -name NOTICES.Z -print
```

Flutter 会把聚合后的 Dart / Flutter 许可证放进 `.app`。不要删除或裁剪。
iOS 的 `Runner.app` 与 macOS 的 `agent_shell_mvp.app` 都应包含它。

## 3. 打包法律文件

发布压缩包或 DMG 中必须包含：

- `LICENSE` — 项目自身 AGPL-3.0-only
- `NOTICE.md` — 项目定位、商标与第三方声明
- `THIRD_PARTY_NOTICES.md` — 逐包清单与 NOTICE
- `legal/` — Flutter / CocoaPods / Rust 的许可证原文

建议在 DMG 中放一个 `Licenses` 目录，或在 zip 根目录放 `legal/`。

## 4. 发布页

- Release notes 链接到 `/LICENSE`、`/NOTICE`、`/third-party.html`。
- 如果 release 附件包含编译后的 WebAssembly / JavaScript，必须同时附上其上游
  许可证与 NOTICE；不能只放项目自己的 AGPL。
- 确认 Pages 上 `/LICENSE`、`/NOTICE`、`/third-party.html` 返回 200。

## 5. 提交前

```sh
cd client && flutter analyze && flutter test
cd .. && git status --short
```

确认 `legal/` 与 `THIRD_PARTY_NOTICES.md` 已随依赖变更更新，再提交、打 tag、发布。
