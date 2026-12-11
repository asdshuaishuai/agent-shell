# Legal / 第三方许可证

本目录保存项目实际分发或编译进客户端的第三方许可证与 NOTICE 原文，供源码仓库、
GitHub Pages 与二进制发布包共同使用。

## 文件

| 路径 | 内容 |
| --- | --- |
| `flutter_NOTICES.txt` | Flutter 构建生成的聚合许可证文本（Dart / Flutter 包与 engine 的第三方声明）。App 内对应 `NOTICES.Z`。 |
| `native/` | CocoaPods 与原生依赖的许可证原文：swift-collections、OrderedSet、iroh_flutter、mobile_scanner。 |
| `rust/LICENSE_TEXTS.txt` | iroh Rust core 的 402 个 crate 中去重后的全部许可证 / NOTICE 原文。 |
| `rust/CRATES.tsv` | Rust crate 清单：名称、版本、SPDX 表达式、仓库、作者。 |
| `common/` | Apache-2.0、BSD-3-Clause、MIT 的通用文本，供 `THIRD_PARTY_NOTICES.md` 引用。 |

## 重新生成

```sh
# Dart / Flutter 聚合文本（构建或测试后从产物中提取）
flutter test
gzip -dc client/build/unit_test_assets/NOTICES.Z > legal/flutter_NOTICES.txt

# THIRD_PARTY_NOTICES.md
node scripts/generate_third_party_notices.mjs

# Rust 附录（需要 iroh_flutter 的 Cargo 源码）
cd ~/.pub-cache/hosted/pub.dev/iroh_flutter-1.6.0/rust
cargo metadata --format-version 1 > /tmp/iroh-meta.json
cd -
node scripts/generate_rust_notices.mjs /tmp/iroh-meta.json legal/rust
```

## 发布二进制时

发布 `.app`、DMG 或 zip 时，必须把以下内容一起放进发布物：

- `LICENSE`（项目自身的 AGPL-3.0-only）
- `NOTICE.md`（项目声明与商标说明）
- `THIRD_PARTY_NOTICES.md`
- `legal/` 整个目录

Flutter 会在 `.app` 内自动放入 `NOTICES.Z`，不要删除它。若发布物包含编译后的
WebAssembly / JavaScript（例如站点里加入 wasm demo），还必须同时提供该产物的
上游许可证与 NOTICE，不能只放项目自己的 AGPL。
