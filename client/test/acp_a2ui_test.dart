import 'dart:async';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';
import 'package:a2ui_flutter/basic_catalog.dart';
import 'package:agent_shell_mvp/a2ui/agent_catalog.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('extracts A2UI envelopes embedded in text', () {
    const text =
        '[{"version":"1.0","createSurface":{"surfaceId":"s","catalogId":"cat"}},'
        '{"version":"1.0","updateComponents":{"surfaceId":"s","components":[]}}]';
    final messages = extractA2uiMessages(text);
    expect(messages, isNotNull);
    expect(messages!.length, 2);
    expect(messages.first.containsKey('createSurface'), isTrue);
  });

  test('extracts A2UI from a meta wrapper', () {
    final messages = extractA2uiMessages({
      'a2ui': [
        {
          'version': '1.0',
          'deleteSurface': {'surfaceId': 's'},
        },
      ],
    });
    expect(messages, isNotNull);
    expect(messages!.single['deleteSurface'], isNotNull);
  });

  test('rejects ordinary JSON so chat text is not swallowed', () {
    expect(extractA2uiMessages('{"hello":"world"}'), isNull);
    expect(extractA2uiMessages('just text'), isNull);
  });

  testWidgets('A2UI surface renders as native Flutter widgets', (tester) async {
    final processor = MessageProcessor<ComponentImplementation>(
      catalogs: [basicCatalog()],
    );
    addTearDown(processor.dispose);

    final created = Completer<SurfaceModel<ComponentImplementation>>();
    processor.model.onSurfaceCreated.subscribe((surface) {
      if (!created.isCompleted) created.complete(surface);
    });

    processor.processMessages(const [
      {
        'version': '1.0',
        'createSurface': {
          'surfaceId': 'acp-render',
          'catalogId': BasicCatalog.v1_0Id,
        },
      },
      {
        'version': '1.0',
        'updateComponents': {
          'surfaceId': 'acp-render',
          'components': [
            {
              'id': 'root',
              'component': 'Column',
              'children': ['title', 'body'],
            },
            {'id': 'title', 'component': 'Text', 'text': 'ACP native surface'},
            {
              'id': 'body',
              'component': 'Text',
              'text': 'Rendered with a2ui_flutter',
            },
          ],
        },
      },
    ]);

    final surface = await created.future.timeout(const Duration(seconds: 5));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: A2uiSurface(surface: surface)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ACP native surface'), findsOneWidget);
    expect(find.text('Rendered with a2ui_flutter'), findsOneWidget);
  });
  testWidgets('custom agent catalog renders Diff, Terminal and FileTree', (
    tester,
  ) async {
    final processor = MessageProcessor<ComponentImplementation>(
      catalogs: [basicCatalog(), agentCatalog()],
    );
    addTearDown(processor.dispose);

    final created = Completer<SurfaceModel<ComponentImplementation>>();
    processor.model.onSurfaceCreated.subscribe((surface) {
      if (!created.isCompleted) created.complete(surface);
    });

    processor.processMessages(const [
      {
        'version': '1.0',
        'createSurface': {
          'surfaceId': 'agent-catalog',
          'catalogId': agentCatalogId,
        },
      },
      {
        'version': '1.0',
        'updateComponents': {
          'surfaceId': 'agent-catalog',
          'components': [
            {
              'id': 'root',
              'component': 'Column',
              'children': ['title', 'diff', 'terminal', 'tree'],
            },
            {'id': 'title', 'component': 'Text', 'text': '自定义 A2UI Catalog'},
            {
              'id': 'diff',
              'component': 'Diff',
              'path': 'lib/main.dart',
              'oldText': 'home: HomePage()',
              'newText': 'home: AgentShellHome()',
            },
            {
              'id': 'terminal',
              'component': 'Terminal',
              'command': 'flutter test',
              'output': '19 tests passed',
            },
            {
              'id': 'tree',
              'component': 'FileTree',
              'root': 'agent-shell',
              'paths': [
                'lib/main.dart',
                'lib/ui/app_theme.dart',
                'test/acp_a2ui_test.dart',
              ],
            },
          ],
        },
      },
    ]);

    final surface = await created.future.timeout(const Duration(seconds: 5));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: A2uiSurface(surface: surface)),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('自定义 A2UI Catalog'), findsOneWidget);
    expect(find.textContaining('flutter test'), findsOneWidget);
    expect(find.text('19 tests passed'), findsOneWidget);
    expect(find.text('app_theme.dart'), findsOneWidget);
  });
}
