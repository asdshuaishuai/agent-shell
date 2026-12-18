import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_domain_events.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/workbench/chat_item.dart';
import 'package:agent_shell_mvp/workbench/task_controller.dart';
import 'package:agent_shell_mvp/workbench/views/chat_item_view.dart';
import 'package:agent_shell_mvp/workbench/views/code_highlighter.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('writes the ACP v2 UI review screenshot', (tester) async {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
    tester.view.physicalSize = const Size(900, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final controller = TaskController(
      app: const MiniApp(
        id: 'agent',
        name: 'Agent',
        kind: MiniAppKind.acp,
        accentHex: '#7C3AED',
        acp: AcpSpec(
          transport: AcpTransportKind.websocket,
          target: 'ws://127.0.0.1:8799/agent',
        ),
      ),
    );
    addTearDown(controller.close);
    final boundary = GlobalKey();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: RepaintBoundary(
            key: boundary,
            child: ListView(
              padding: const EdgeInsets.all(18),
              children: [
                ChatItemView(
                  item: ChatItem(
                    kind: ChatItemKind.terminal,
                    terminalId: 'term-1',
                    terminalCommand: 'flutter test',
                    terminalCwd: '/work/project',
                    terminalOutput: utf8.encode('00:01 +42: All tests passed!'),
                    terminalExitStatus: const {'exitCode': 0},
                  ),
                  controller: controller,
                  highlighter: CodeHighlighter(githubTheme),
                ),
                ChatItemView(
                  item: ChatItem(
                    kind: ChatItemKind.tool,
                    toolId: 'tool-1',
                    title: 'Patch files',
                    status: 'completed',
                    structuredDiffs: const [
                      AcpDomainDiff(
                        raw: {'type': 'diff'},
                        changes: [
                          {'operation': 'modify', 'path': '/work/a.dart'},
                          {
                            'operation': 'move',
                            'oldPath': '/work/b.dart',
                            'path': '/work/c.dart',
                          },
                        ],
                        patch: '@@ -1 +1 @@\n-old\n+new',
                      ),
                    ],
                  ),
                  controller: controller,
                  highlighter: CodeHighlighter(githubTheme),
                ),
                ChatItemView(
                  item: ChatItem.domainPermission(
                    const AcpDomainPermissionRequest(
                      id: 'perm-1',
                      sessionId: 'session-1',
                      title: 'Run command',
                      description: 'Runs the full test suite.',
                      subject: {
                        'type': 'command',
                        'command': 'flutter test',
                        'cwd': '/work/project',
                      },
                      options: [
                        AcpPermissionOption(
                          id: 'allow',
                          name: 'Allow',
                          kind: 'allow_once',
                        ),
                        AcpPermissionOption(
                          id: 'deny',
                          name: 'Deny',
                          kind: 'reject_once',
                        ),
                      ],
                    ),
                  ),
                  controller: controller,
                  highlighter: CodeHighlighter(githubTheme),
                ),
                ChatItemView(
                  item: ChatItem.background(const [
                    {'type': 'terminal', 'terminalId': 'term-1'},
                    {'type': 'subagent', 'sessionId': 'child-1'},
                  ]),
                  controller: controller,
                  highlighter: CodeHighlighter(githubTheme),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    await tester.runAsync(() async {
      final renderObject = boundary.currentContext!.findRenderObject()!;
      final image = await (renderObject as RenderRepaintBoundary).toImage();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File('/tmp/agent-shell-v2-ui.png')
          .writeAsBytes(data!.buffer.asUint8List(), flush: true);
    });
  });
}
