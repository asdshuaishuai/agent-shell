# Third-Party Notices

Agent Shell 自身以 **AGPL-3.0-only** 发布。本文件列出随项目分发或编译进客户端的
第三方软件、它们的许可证与归属信息。

> This file is generated. Do not edit it by hand. Run
> `node scripts/generate_third_party_notices.mjs` after changing dependencies.

## 分发范围 / What ships

| 分发物 | 包含的第三方代码 | 许可证文本在哪里 |
| --- | --- | --- |
| iOS / macOS 客户端 | Flutter engine、Dart SDK、pub 包、CocoaPods、iroh Rust core | App 内置 `NOTICES.Z`；完整文本另见本文件与 `legal/` |
| GitHub Pages | 仅 HTML / CSS / PNG，不含编译代码 | 站点 `/LICENSE`、`/NOTICE`、`/third-party.html` |
| 插件（Node） | 仅 Node 内置模块，无第三方运行时依赖 | 本文件 |
| 仓库源码 | 上述依赖的源码引用，不包含其编译产物 | 本文件与 `legal/` |

Flutter 在构建时会把所有 Dart / Flutter 包的许可证聚合为 App 内的
`NOTICES.Z`。CocoaPods 与 iroh Rust core 不在该聚合文件中，因此它们的
许可证文本随仓库放在 `legal/native/` 与 `legal/rust/`，发布二进制时必须一并附带。

## Dart / Flutter 运行时依赖

当前 `client/pubspec.lock`
共 99 个生产依赖（含传递依赖）。构建/测试专用包
（`flutter_test`、`flutter_lints` 及其传递依赖）不进入客户端产物，未列入下表。
完整许可证文本见 [`legal/flutter_NOTICES.txt`](legal/flutter_NOTICES.txt)。

### Apache-2.0 (19)

| Package | Version | Copyright / attribution |
| --- | --- | --- |
| `a2ui_core` | 0.10.0 | See upstream license text |
| `a2ui_flutter` | 0.6.0 | Copyright (c) 2019-2025 James Murty <james@murty.co>; Copyright (c) 2014-2020 Aaron Bull Schaefer <aaron@elasticdog.com> |
| `clock` | 1.1.3 | See upstream license text |
| `cryptography` | 2.9.0 | See upstream license text |
| `decimal` | 3.2.7 | See upstream license text |
| `flutter_inappwebview` | 6.2.0-beta.3 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_android` | 1.2.0-beta.3 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_internal_annotations` | 1.3.0 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_ios` | 1.2.0-beta.3 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_linux` | 0.1.0-beta.1 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_macos` | 1.2.0-beta.3 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_platform_interface` | 1.4.0-beta.3 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_web` | 1.2.0-beta.3 | Copyright 2023 Lorenzo Pichilli |
| `flutter_inappwebview_windows` | 0.7.0-beta.3 | Copyright 2023 Lorenzo Pichilli |
| `iroh_flutter` | 1.6.0 | Copyright 2026 Leonardo Amoroso Custodio |
| `iroh_quic` | 1.6.0 | Copyright 2026 Leonardo Amoroso Custodio |
| `material_color_utilities` | 0.13.0 | Copyright 2021 Google LLC |
| `preact_signals` | 7.0.0 | See upstream license text |
| `rational` | 2.3.0 | See upstream license text |

### BSD-3-Clause (69)

| Package | Version | Copyright / attribution |
| --- | --- | --- |
| `args` | 2.7.0 | Copyright 2013, the Dart project authors. |
| `async` | 2.13.1 | Copyright 2015, the Dart project authors. |
| `characters` | 1.4.1 | Copyright 2019, the Dart project authors. |
| `code_assets` | 2.2.0 | Copyright 2025, the Dart project authors. |
| `collection` | 1.19.1 | Copyright 2015, the Dart project authors. |
| `crypto` | 3.0.8 | Copyright 2015, the Dart project authors. |
| `csslib` | 1.0.2 | Copyright 2013, the Dart project authors. |
| `cupertino_ui` | 1.1.7 | Copyright 2013 The Flutter Authors |
| `ffi` | 2.2.0 | Copyright 2019, the Dart project authors. |
| `file` | 7.0.1 | Copyright 2017, the Dart project authors. All rights reserved. |
| `flutter` | 0.0.0 | Copyright 2014 The Flutter Authors. All rights reserved. |
| `flutter_localizations` | 0.0.0 | Copyright 2014 The Flutter Authors. All rights reserved. |
| `flutter_markdown_plus` | 1.0.12 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `flutter_web_plugins` | 0.0.0 | Copyright 2014 The Flutter Authors. All rights reserved. |
| `hooks` | 2.2.0 | Copyright 2025, the Dart project authors. |
| `http` | 1.6.0 | Copyright 2014, the Dart project authors. |
| `http_parser` | 4.1.2 | Copyright 2014, the Dart project authors. |
| `intl` | 0.20.3 | Copyright 2013, the Dart project authors. |
| `jni` | 1.2.1 | Copyright 2022, the Dart project authors. |
| `jni_flutter` | 1.1.0 | Copyright 2026, the Dart project authors. |
| `jni_util` | 1.0.0 | Copyright 2026, the Dart project authors. |
| `json_annotation` | 4.12.0 | Copyright 2017, the Dart project authors. All rights reserved. |
| `json_schema_builder` | 0.1.7 | Copyright 2025 The Flutter Authors. |
| `listen` | 1.0.1 | Copyright 2013 The Flutter Authors |
| `logging` | 1.3.0 | Copyright 2013, the Dart project authors. |
| `markdown` | 7.3.1 | Copyright 2012, the Dart project authors. |
| `material_ui` | 1.12.0 | Copyright 2013 The Flutter Authors |
| `meta` | 1.19.0 | Copyright 2016, the Dart project authors. |
| `mobile_scanner` | 7.5.0 | Copyright (c) 2022, Julian Steenbakker |
| `objective_c` | 9.6.4 | Copyright 2024, the Dart project authors. |
| `package_config` | 3.0.0 | Copyright 2019, the Dart project authors. |
| `path` | 1.9.1 | Copyright 2014, the Dart project authors. |
| `path_provider` | 2.1.6 | Copyright 2013 The Flutter Authors |
| `path_provider_android` | 2.3.1 | Copyright 2013 The Flutter Authors |
| `path_provider_foundation` | 2.6.0 | Copyright 2013 The Flutter Authors |
| `path_provider_linux` | 2.2.2 | Copyright 2013 The Flutter Authors |
| `path_provider_platform_interface` | 2.1.3 | Copyright 2013 The Flutter Authors |
| `path_provider_windows` | 2.3.0 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `platform` | 3.2.0 | Copyright 2017, the Dart project authors. All rights reserved. |
| `plugin_platform_interface` | 2.1.8 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `pub_semver` | 2.2.1 | Copyright 2014, the Dart project authors. |
| `record_use` | 1.1.1 | Copyright 2024, the Dart project authors. |
| `shared_preferences` | 2.5.6 | Copyright 2013 The Flutter Authors |
| `shared_preferences_android` | 2.5.5 | Copyright 2013 The Flutter Authors |
| `shared_preferences_foundation` | 2.6.2 | Copyright 2013 The Flutter Authors |
| `shared_preferences_linux` | 2.4.1 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `shared_preferences_platform_interface` | 2.4.2 | Copyright 2013 The Flutter Authors |
| `shared_preferences_web` | 2.4.3 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `shared_preferences_windows` | 2.4.1 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `source_span` | 1.10.2 | Copyright 2014, the Dart project authors. |
| `string_scanner` | 1.4.1 | Copyright 2014, the Dart project authors. |
| `term_glyph` | 1.2.2 | Copyright 2017, the Dart project authors. |
| `typed_data` | 1.4.0 | Copyright 2015, the Dart project authors. |
| `url_launcher` | 6.3.3 | Copyright 2013 The Flutter Authors |
| `url_launcher_android` | 6.3.35 | Copyright 2013 The Flutter Authors |
| `url_launcher_ios` | 6.4.2 | Copyright 2013 The Flutter Authors |
| `url_launcher_linux` | 3.2.3 | Copyright 2013 The Flutter Authors |
| `url_launcher_macos` | 3.2.6 | Copyright 2013 The Flutter Authors |
| `url_launcher_platform_interface` | 2.3.2 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `url_launcher_web` | 2.4.3 | Copyright 2013 The Flutter Authors |
| `url_launcher_windows` | 3.1.7 | Copyright 2013 The Flutter Authors |
| `vector_math` | 2.4.4 | Copyright 2013 The Flutter Authors |
| `video_player` | 2.14.1 | Copyright 2013 The Flutter Authors |
| `video_player_android` | 2.13.0 | Copyright 2013 The Flutter Authors |
| `video_player_avfoundation` | 2.12.6 | Copyright 2013 The Flutter Authors |
| `video_player_platform_interface` | 6.9.0 | Copyright 2013 The Flutter Authors |
| `video_player_web` | 2.4.0 | Copyright 2013 The Flutter Authors. All rights reserved. |
| `web` | 1.1.2 | Copyright 2023, the Dart project authors. |
| `xdg_directories` | 1.1.0 | Copyright 2013 The Flutter Authors. All rights reserved. |

### MIT (10)

| Package | Version | Copyright / attribution |
| --- | --- | --- |
| `acp_dart` | 0.6.1 | Copyright (c) 2025 SkrOYC |
| `build_cli_annotations` | 2.1.1 | Copyright (c) 2018 Kevin Moore |
| `cupertino_icons` | 1.0.9 | Copyright (c) 2016 Vladimir Kharlampidi |
| `email_validator` | 3.0.0 | Copyright (c) 2018 Fredrik Eilertsen |
| `flutter_highlight` | 0.7.0 | Copyright (c) 2019 Rongjian Zhang |
| `flutter_rust_bridge` | 2.13.0 | Copyright (c) 2021 fzyzcjy |
| `highlight` | 0.7.0 | Copyright (c) 2019 Rongjian Zhang |
| `html` | 0.15.7 | Copyright (c) 2006-2012 The Authors |
| `path_parsing` | 1.1.0 | Copyright (c) 2018 Dan Field |
| `yaml` | 3.1.4 | Copyright (c) 2014, the Dart project authors.; Copyright (c) 2006, Kirill Simonov. |

### Composite (1)

| Package | Version | Copyright / attribution |
| --- | --- | --- |
| `sky_engine` | 0.0.0 | Copyright (c) 2017-2022 Advanced Micro Devices, Inc. All rights reserved.; Copyright © 2005-2014 Rich Felker, et al. |

## 上游 NOTICE 文件

Apache-2.0 第 4(d) 条要求随分发携带上游 NOTICE 归属。以下为当前运行时依赖
中实际带有 NOTICE 文件的包；文本按上游原样保留。

### `decimal` 3.2.7

```text
Copyright 2013 Alexandre Ardhuin

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```

### `rational` 2.3.0

```text
Copyright 2013 Alexandre Ardhuin

Licensed under the Apache License, Version 2.0 (the "License");
you may not use this file except in compliance with the License.
You may obtain a copy of the License at

    http://www.apache.org/licenses/LICENSE-2.0

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an "AS IS" BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the License for the specific language governing permissions and
limitations under the License.
```

## 原生依赖 / Native dependencies

| Component | Version | License | Copyright / attribution |
| --- | --- | --- | --- |
| Flutter engine + Dart SDK | Flutter 3.50 / Dart 3.14 | BSD-3-Clause + bundled third-party notices | The Flutter Authors; see `NOTICES.Z` |
| swift-collections | 1.1.1 | Apache-2.0 | Apple Inc. / Swift project; see `legal/native/swift-collections_LICENSE.txt` |
| InternalCollectionsUtilities | 1.1.1 | Apache-2.0 | Part of swift-collections; same license |
| OrderedSet | 6.0.3 | MIT + BSD-3-Clause (upstream file concatenates both) | Copyright (c) 2015, Weebly; see `legal/native/OrderedSet_LICENSE.txt` |
| iroh_flutter / iroh_quic | 1.6.0 | Apache-2.0 | Copyright 2026 Leonardo Amoroso Custodio; see `legal/native/iroh_flutter_LICENSE.txt` |
| mobile_scanner | 7.5.0 | BSD-3-Clause | Copyright (c) 2022, Julian Steenbakker; see `legal/native/mobile_scanner_LICENSE.txt` |
| flutter_inappwebview (iOS/macOS) | 6.2.0-beta.3 | Apache-2.0 | Copyright 2023 Lorenzo Pichilli |
| video_player_avfoundation | 2.12.6 | BSD-3-Clause | Copyright 2013 The Flutter Authors |
| url_launcher_ios / url_launcher_macos | 6.4.2 / 3.2.6 | BSD-3-Clause | Copyright 2013 The Flutter Authors |
| shared_preferences_foundation | 2.6.2 | BSD-3-Clause | Copyright 2013 The Flutter Authors |
| path_provider_foundation | 2.6.0 | BSD-3-Clause | Copyright 2013 The Flutter Authors |

## iroh Rust core

`iroh_flutter` 会把一个 Rust 静态库编译进 iOS / macOS 客户端。该 Rust core
解析出 402 个 crate，许可证表达式分布如下：

| Declared license expression | Crates |
| --- | --- |
| `MIT OR Apache-2.0` | 211 |
| `MIT` | 73 |
| `Apache-2.0 OR MIT` | 36 |
| `Unicode-3.0` | 18 |
| `MIT/Apache-2.0` | 12 |
| `Zlib OR Apache-2.0 OR MIT` | 6 |
| `Unlicense OR MIT` | 4 |
| `Apache-2.0` | 4 |
| `BSD-3-Clause` | 4 |
| `Unlicense` | 3 |
| `Apache-2.0/MIT` | 3 |
| `Apache-2.0 OR ISC OR MIT` | 3 |
| `Zlib` | 2 |
| `BSD-3-Clause OR MIT OR Apache-2.0` | 2 |
| `ISC` | 2 |
| `Unlicense/MIT` | 2 |
| `CDLA-Permissive-2.0` | 2 |
| `BSD-2-Clause OR Apache-2.0 OR MIT` | 2 |
| `0BSD OR MIT OR Apache-2.0` | 1 |
| `CC0-1.0 OR Apache-2.0 OR Apache-2.0 WITH LLVM-exception` | 1 |
| `CC0-1.0 OR MIT-0 OR Apache-2.0` | 1 |
| `MIT OR Apache-2.0 OR BSD-1-Clause` | 1 |
| `Apache-2.0 / MIT` | 1 |
| `MIT OR Apache-2.0 OR Zlib` | 1 |
| `MIT OR Zlib OR Apache-2.0` | 1 |
| `MIT OR Apache-2.0 OR LGPL-2.1-or-later` | 1 |
| `Apache-2.0 AND ISC` | 1 |
| `Apache-2.0 OR BSL-1.0` | 1 |
| `BSD-2-Clause` | 1 |
| `(MIT OR Apache-2.0) AND Unicode-3.0` | 1 |
| `Apache-2.0 WITH LLVM-exception OR Apache-2.0 OR MIT` | 1 |

完整的 crate 清单（名称、版本、SPDX 表达式、仓库）见
[`legal/rust/CRATES.tsv`](legal/rust/CRATES.tsv)；所有随 crate 归档的许可证与
NOTICE 原文、以及缺少许可证文件的 crate 的归属说明，见
[`legal/rust/LICENSE_TEXTS.txt`](legal/rust/LICENSE_TEXTS.txt)。

## 第三方商标与界面素材

ZCode、StepCode、MiniMax Code、DeepSeek Harness、Claude Code、Codex 的名称、
图标与界面截图归各自权利人所有。本项目仅在说明兼容性、识别 Agent 入口时使用，
不表示与任何官方团队存在隶属、代理或背书关系。这些素材不适用 AGPL-3.0。
详见 [`NOTICE.md`](NOTICE.md)。

## 完整许可证文本

以下为客户端主要第三方许可证的通用文本。逐包版权行见上面的表格；
Flutter / Dart 的完整聚合文本见 `legal/flutter_NOTICES.txt`。

### Apache License 2.0

```text
Apache License
                           Version 2.0, January 2004
                        http://www.apache.org/licenses/

   TERMS AND CONDITIONS FOR USE, REPRODUCTION, AND DISTRIBUTION

   1. Definitions.

      "License" shall mean the terms and conditions for use, reproduction,
      and distribution as defined by Sections 1 through 9 of this document.

      "Licensor" shall mean the copyright owner or entity authorized by
      the copyright owner that is granting the License.

      "Legal Entity" shall mean the union of the acting entity and all
      other entities that control, are controlled by, or are under common
      control with that entity. For the purposes of this definition,
      "control" means (i) the power, direct or indirect, to cause the
      direction or management of such entity, whether by contract or
      otherwise, or (ii) ownership of fifty percent (50%) or more of the
      outstanding shares, or (iii) beneficial ownership of such entity.

      "You" (or "Your") shall mean an individual or Legal Entity
      exercising permissions granted by this License.

      "Source" form shall mean the preferred form for making modifications,
      including but not limited to software source code, documentation
      source, and configuration files.

      "Object" form shall mean any form resulting from mechanical
      transformation or translation of a Source form, including but
      not limited to compiled object code, generated documentation,
      and conversions to other media types.

      "Work" shall mean the work of authorship, whether in Source or
      Object form, made available under the License, as indicated by a
      copyright notice that is included in or attached to the work
      (an example is provided in the Appendix below).

      "Derivative Works" shall mean any work, whether in Source or Object
      form, that is based on (or derived from) the Work and for which the
      editorial revisions, annotations, elaborations, or other modifications
      represent, as a whole, an original work of authorship. For the purposes
      of this License, Derivative Works shall not include works that remain
      separable from, or merely link (or bind by name) to the interfaces of,
      the Work and Derivative Works thereof.

      "Contribution" shall mean any work of authorship, including
      the original version of the Work and any modifications or additions
      to that Work or Derivative Works thereof, that is intentionally
      submitted to Licensor for inclusion in the Work by the copyright owner
      or by an individual or Legal Entity authorized to submit on behalf of
      the copyright owner. For the purposes of this definition, "submitted"
      means any form of electronic, verbal, or written communication sent
      to the Licensor or its representatives, including but not limited to
      communication on electronic mailing lists, source code control systems,
      and issue tracking systems that are managed by, or on behalf of, the
      Licensor for the purpose of discussing and improving the Work, but
      excluding communication that is conspicuously marked or otherwise
      designated in writing by the copyright owner as "Not a Contribution."

      "Contributor" shall mean Licensor and any individual or Legal Entity
      on behalf of whom a Contribution has been received by Licensor and
      subsequently incorporated within the Work.

   2. Grant of Copyright License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      copyright license to reproduce, prepare Derivative Works of,
      publicly display, publicly perform, sublicense, and distribute the
      Work and such Derivative Works in Source or Object form.

   3. Grant of Patent License. Subject to the terms and conditions of
      this License, each Contributor hereby grants to You a perpetual,
      worldwide, non-exclusive, no-charge, royalty-free, irrevocable
      (except as stated in this section) patent license to make, have made,
      use, offer to sell, sell, import, and otherwise transfer the Work,
      where such license applies only to those patent claims licensable
      by such Contributor that are necessarily infringed by their
      Contribution(s) alone or by combination of their Contribution(s)
      with the Work to which such Contribution(s) was submitted. If You
      institute patent litigation against any entity (including a
      cross-claim or counterclaim in a lawsuit) alleging that the Work
      or a Contribution incorporated within the Work constitutes direct
      or contributory patent infringement, then any patent licenses
      granted to You under this License for that Work shall terminate
      as of the date such litigation is filed.

   4. Redistribution. You may reproduce and distribute copies of the
      Work or Derivative Works thereof in any medium, with or without
      modifications, and in Source or Object form, provided that You
      meet the following conditions:

      (a) You must give any other recipients of the Work or
          Derivative Works a copy of this License; and

      (b) You must cause any modified files to carry prominent notices
          stating that You changed the files; and

      (c) You must retain, in the Source form of any Derivative Works
          that You distribute, all copyright, patent, trademark, and
          attribution notices from the Source form of the Work,
          excluding those notices that do not pertain to any part of
          the Derivative Works; and

      (d) If the Work includes a "NOTICE" text file as part of its
          distribution, then any Derivative Works that You distribute must
          include a readable copy of the attribution notices contained
          within such NOTICE file, excluding those notices that do not
          pertain to any part of the Derivative Works, in at least one
          of the following places: within a NOTICE text file distributed
          as part of the Derivative Works; within the Source form or
          documentation, if provided along with the Derivative Works; or,
          within a display generated by the Derivative Works, if and
          wherever such third-party notices normally appear. The contents
          of the NOTICE file are for informational purposes only and
          do not modify the License. You may add Your own attribution
          notices within Derivative Works that You distribute, alongside
          or as an addendum to the NOTICE text from the Work, provided
          that such additional attribution notices cannot be construed
          as modifying the License.

      You may add Your own copyright statement to Your modifications and
      may provide additional or different license terms and conditions
      for use, reproduction, or distribution of Your modifications, or
      for any such Derivative Works as a whole, provided Your use,
      reproduction, and distribution of the Work otherwise complies with
      the conditions stated in this License.

   5. Submission of Contributions. Unless You explicitly state otherwise,
      any Contribution intentionally submitted for inclusion in the Work
      by You to the Licensor shall be under the terms and conditions of
      this License, without any additional terms or conditions.
      Notwithstanding the above, nothing herein shall supersede or modify
      the terms of any separate license agreement you may have executed
      with Licensor regarding such Contributions.

   6. Trademarks. This License does not grant permission to use the trade
      names, trademarks, service marks, or product names of the Licensor,
      except as required for reasonable and customary use in describing the
      origin of the Work and reproducing the content of the NOTICE file.

   7. Disclaimer of Warranty. Unless required by applicable law or
      agreed to in writing, Licensor provides the Work (and each
      Contributor provides its Contributions) on an "AS IS" BASIS,
      WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or
      implied, including, without limitation, any warranties or conditions
      of TITLE, NON-INFRINGEMENT, MERCHANTABILITY, or FITNESS FOR A
      PARTICULAR PURPOSE. You are solely responsible for determining the
      appropriateness of using or redistributing the Work and assume any
      risks associated with Your exercise of permissions under this License.

   8. Limitation of Liability. In no event and under no legal theory,
      whether in tort (including negligence), contract, or otherwise,
      unless required by applicable law (such as deliberate and grossly
      negligent acts) or agreed to in writing, shall any Contributor be
      liable to You for damages, including any direct, indirect, special,
      incidental, or consequential damages of any character arising as a
      result of this License or out of the use or inability to use the
      Work (including but not limited to damages for loss of goodwill,
      work stoppage, computer failure or malfunction, or any and all
      other commercial damages or losses), even if such Contributor
      has been advised of the possibility of such damages.

   9. Accepting Warranty or Additional Liability. While redistributing
      the Work or Derivative Works thereof, You may choose to offer,
      and charge a fee for, acceptance of support, warranty, indemnity,
      or other liability obligations and/or rights consistent with this
      License. However, in accepting such obligations, You may act only
      on Your own behalf and on Your sole responsibility, not on behalf
      of any other Contributor, and only if You agree to indemnify,
      defend, and hold each Contributor harmless for any liability
      incurred by, or claims asserted against, such Contributor by reason
      of your accepting any such warranty or additional liability.

   END OF TERMS AND CONDITIONS

   APPENDIX: How to apply the Apache License to your work.

      To apply the Apache License to your work, attach the following
      boilerplate notice, with the fields enclosed by brackets "[]"
      replaced with your own identifying information. (Don't include
      the brackets!)  The text should be enclosed in the appropriate
      comment syntax for the file format. We also recommend that a
      file or class name and description of purpose be included on the
      same "printed page" as the copyright notice for easier
      identification within third-party archives.

   Copyright [yyyy] [name of copyright owner]

   Licensed under the Apache License, Version 2.0 (the "License");
   you may not use this file except in compliance with the License.
   You may obtain a copy of the License at

       http://www.apache.org/licenses/LICENSE-2.0

   Unless required by applicable law or agreed to in writing, software
   distributed under the License is distributed on an "AS IS" BASIS,
   WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
   See the License for the specific language governing permissions and
   limitations under the License.
```

### BSD 3-Clause License

```text
BSD 3-Clause License

Copyright (c) 2022, Julian Steenbakker
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this
   list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above copyright notice,
   this list of conditions and the following disclaimer in the documentation
   and/or other materials provided with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived from
   this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
```

### MIT License

```text
MIT License

Copyright (c) 2025 SkrOYC

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

## 发布二进制时的检查清单

1. 确认 `.app` 内包含 Flutter 生成的 `NOTICES.Z`。
2. 把 `LICENSE`、`NOTICE.md`、`THIRD_PARTY_NOTICES.md` 与整个 `legal/`
   目录放进发布压缩包（或 DMG 的 `Licenses` 目录）。
3. 如果新增 pub / CocoaPods / Cargo 依赖，先运行
   `node scripts/generate_third_party_notices.mjs`，并重新生成 Rust 附录。
4. 如果发布页面包含编译后的 WebAssembly / JavaScript，必须同时提供其
   上游许可证与 NOTICE，不能只放项目自己的 AGPL。

---

Generated from `client/pubspec.lock`, CocoaPods lockfiles and iroh_flutter's
Cargo metadata. License texts are reproduced verbatim from the upstream
packages; copyright remains with their respective owners.
