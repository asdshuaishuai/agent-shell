import 'dart:convert';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/models/subagent.dart';
import 'package:agent_shell_mvp/services/acp_domain_events.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/widgets/subagent_detail.dart';
import 'package:agent_shell_mvp/workbench/chat_item.dart';
import 'package:agent_shell_mvp/workbench/panes/plan_pane.dart';
import 'package:agent_shell_mvp/workbench/task_controller.dart';
import 'package:agent_shell_mvp/workbench/views/chat_item_view.dart';
import 'package:agent_shell_mvp/workbench/views/code_highlighter.dart';
import 'package:flutter/material.dart';
import 'package:flutter_highlight/themes/github.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    AppStrings.current = AppStrings.forLocale(const Locale('en'));
  });

  MiniApp app() => const MiniApp(
    id: 'agent',
    name: 'Agent',
    kind: MiniAppKind.acp,
    accentHex: '#7C3AED',
    acp: AcpSpec(
      transport: AcpTransportKind.websocket,
      target: 'ws://127.0.0.1:8799/agent',
    ),
  );

  Widget page(TaskController controller, List<ChatItem> items) => MaterialApp(
    theme: buildAppTheme(Brightness.light),
    home: Scaffold(
      body: ListView(
        children: [
          for (final item in items)
            ChatItemView(
              item: item,
              controller: controller,
              highlighter: CodeHighlighter(githubTheme),
            ),
        ],
      ),
    ),
  );

  testWidgets('v2 terminal, diff, permission and background render', (
    tester,
  ) async {
    final controller = TaskController(app: app());
    addTearDown(controller.close);

    await tester.pumpWidget(
      page(controller, [
        ChatItem(
          kind: ChatItemKind.terminal,
          terminalId: 'term-1',
          terminalCommand: 'flutter test',
          terminalCwd: '/work/project',
          terminalOutput: utf8.encode('all tests passed'),
          terminalExitStatus: const {'exitCode': 0},
        ),
        ChatItem(
          kind: ChatItemKind.tool,
          toolId: 'tool-1',
          title: 'Patch files',
          status: 'completed',
          structuredDiffs: const [
            AcpDomainDiff(
              raw: {'type': 'diff'},
              changes: [
                {'operation': 'modify', 'path': '/work/a.dart'},
              ],
              patch: '@@ -1 +1 @@',
            ),
          ],
        ),
        ChatItem.domainPermission(
          const AcpDomainPermissionRequest(
            id: 'perm-1',
            sessionId: 'session-1',
            title: 'Run command',
            description: 'Runs the suite',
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
            ],
          ),
        ),
        ChatItem.background(const [
          {'type': 'terminal', 'terminalId': 'term-1'},
          {'type': 'subagent', 'sessionId': 'child-1'},
        ]),
      ]),
    );
    await tester.pumpAndSettle();

    expect(find.text('flutter test'), findsWidgets);
    expect(find.text('/work/project'), findsWidgets);
    expect(find.textContaining('all tests passed'), findsOneWidget);
    expect(find.text('Modified'), findsOneWidget);
    expect(find.text('/work/a.dart'), findsOneWidget);
    expect(find.text('Operation'), findsOneWidget);
    expect(find.text('Background work'), findsOneWidget);
    expect(find.textContaining('term-1'), findsWidgets);
    expect(find.textContaining('child-1'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('multiple plans and child-session metadata stay readable', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildAppTheme(Brightness.light),
        home: Scaffold(
          body: Column(
            children: [
              Expanded(
                child: PlanPane(
                  plan: const [],
                  plans: [
                    ChatItem(
                      kind: ChatItemKind.plan,
                      planId: 'plan-a',
                      plan: const [
                        AcpPlanEntry(
                          content: 'Inspect',
                          status: 'completed',
                          priority: '',
                        ),
                      ],
                    ),
                    ChatItem(
                      kind: ChatItemKind.plan,
                      planId: 'plan-b',
                      text: '- Ship',
                    ),
                  ],
                ),
              ),
              const Expanded(
                child: SubagentDetailView(
                  subagent: SubagentInfo(
                    id: 'child-1',
                    title: 'Investigator',
                    status: SubagentStatus.running,
                    sessionId: 'child-1',
                    cwd: '/work/project',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Plan plan-a'), findsOneWidget);
    expect(find.text('Plan plan-b'), findsOneWidget);
    expect(find.text('Inspect'), findsOneWidget);
    expect(find.text('- Ship'), findsOneWidget);
    expect(find.textContaining('Child session: child-1'), findsOneWidget);
    expect(
      find.textContaining('Working directory: /work/project'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });
}
