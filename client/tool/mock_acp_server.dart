import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:a2ui_core/a2ui_core.dart';
import 'package:acp_dart/acp_dart.dart';

const _agentCatalogId = 'https://agent-shell.local/a2ui/agent.json';
const _demoImage =
    'iVBORw0KGgoAAAANSUhEUgAAAKAAAABaCAIAAACwpMoFAAACTUlEQVR42u3Rh1aIYQCA4a4lkSQjRMgWIZEk2qSipT3tvbJX9t57y17Z84Je338d3nOeO3hiugroLKCjkI4i2oNi2kpoK6W1lJaltCyjuSzStJymchoraAgqqV9B/UpWBVXUVVNbE6mppaaO6lWRqnqqGljZyIqgicpmKluoCFopb2N5e6Ssg7JOlnVFlq6mdA2laykJ1lG8nuINFAUbKdxEweZI/hbyt7JkW2TxdvJ2kLeTRcEucneT283CbnL2kLOXBfsi2fvJPsD8g8wLDpF1mKwjzA2OknmMzB7m9DD7OLNPMOtkJOMUGaeZeYYZwVnSz5F+nunBBaZdZOqlyJTLTLnC5KuRSdeYdJ2JN5gQ3CTtFmm3GR/cYdxdxt6LpN4n9QFjHkZGPyLlMSlPGBU8ZeQzRvYyopfk5yS/YPjLyLBXDHvN0DeRIW9JekfSewYHH0j8SGIfg/pI+ETCZwZ+icR/Jf4bA77TP/hB3E/iftEv+E3sH2L/EmOwwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhtssMEGG2ywwQYbbLDBBhts8P8V/A/6/XxluJ2F9AAAAABJRU5ErkJggg==';

class _DemoAgent extends Agent {
  _DemoAgent(this.client);

  final AgentSideConnection client;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  @override
  Future<InitializeResponse> initialize(InitializeRequest params) async =>
      InitializeResponse(
        protocolVersion: params.protocolVersion,
        agentCapabilities: AgentCapabilities(),
      );

  @override
  Future<NewSessionResponse> newSession(NewSessionRequest params) async =>
      NewSessionResponse(sessionId: 'demo-session');

  @override
  Future<void> cancel(CancelNotification params) async {}

  @override
  Future<PromptResponse> prompt(PromptRequest params) async {
    final sessionId = params.sessionId;

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: AgentThoughtChunkSessionUpdate(
          content: TextContentBlock(type: 'text', text: '先看看现有入口，再给出一个最小改动。'),
        ),
      ),
    );

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: AgentMessageChunkSessionUpdate(
          content: TextContentBlock(
            type: 'text',
            text:
                '这是 **ACP 原生渲染**：Markdown、工具卡片、diff、计划和 A2UI '
                '都由 Flutter 直接绘制，不经过 WebView。',
          ),
        ),
      ),
    );

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: ToolCallSessionUpdate(
          toolCallId: 'tool-1',
          title: '编辑 lib/main.dart',
          kind: ToolKind.edit,
          status: ToolCallStatus.completed,
          content: [
            DiffToolCallContent(
              path: 'lib/main.dart',
              oldText: 'home: const HomePage(),',
              newText: 'home: const AgentShellHome(),',
            ),
            ContentToolCallContent(
              content: TextContentBlock(
                type: 'text',
                text: '把入口重命名为更明确的 shell 名称。',
              ),
            ),
          ],
        ),
      ),
    );

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: PlanSessionUpdate(
          entries: [
            PlanEntry(
              content: '定位入口文件',
              priority: PlanEntryPriority.high,
              status: PlanEntryStatus.completed,
            ),
            PlanEntry(
              content: '重命名入口组件',
              priority: PlanEntryPriority.medium,
              status: PlanEntryStatus.inProgress,
            ),
            PlanEntry(
              content: '跑测试并截图',
              priority: PlanEntryPriority.low,
              status: PlanEntryStatus.pending,
            ),
          ],
        ),
      ),
    );

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: UsageUpdate(used: 12400, size: 128000),
      ),
    );

    final a2ui = jsonEncode([
      {
        'version': '1.0',
        'createSurface': {
          'surfaceId': 'acp-demo',
          'catalogId': BasicCatalog.v1_0Id,
        },
      },
      {
        'version': '1.0',
        'updateComponents': {
          'surfaceId': 'acp-demo',
          'components': [
            {
              'id': 'root',
              'component': 'Column',
              'children': ['title', 'body', 'action'],
            },
            {'id': 'title', 'component': 'Text', 'text': 'A2UI Surface'},
            {
              'id': 'body',
              'component': 'Text',
              'text': '这张卡片由 Agent 下发的 A2UI 消息驱动。',
            },
            {
              'id': 'action',
              'component': 'Button',
              'child': 'actionLabel',
              'action': {
                'event': {'name': 'demo-action'},
              },
            },
            {'id': 'actionLabel', 'component': 'Text', 'text': '点我'},
          ],
        },
      },
    ]);

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: AgentMessageChunkSessionUpdate(
          content: TextContentBlock(type: 'text', text: a2ui),
        ),
      ),
    );

    final customA2ui = jsonEncode([
      {
        'version': '1.0',
        'createSurface': {
          'surfaceId': 'agent-catalog',
          'catalogId': _agentCatalogId,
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
              'children': ['title', 'hint', 'diff', 'terminal'],
            },
            {'id': 'title', 'component': 'Text', 'text': '自定义 A2UI Catalog'},
            {
              'id': 'hint',
              'component': 'Text',
              'text': 'Diff / Terminal 是 Agent 下发的领域组件。',
            },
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
          ],
        },
      },
    ]);

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: AgentMessageChunkSessionUpdate(
          content: TextContentBlock(type: 'text', text: customA2ui),
        ),
      ),
    );

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: AgentMessageChunkSessionUpdate(
          content: ImageContentBlock(
            data: _demoImage,
            mimeType: 'image/png',
            uri: 'file:///workspace/preview.png',
          ),
        ),
      ),
    );

    await client.sessionUpdate(
      SessionNotification(
        sessionId: sessionId,
        update: AgentMessageChunkSessionUpdate(
          content: ResourceLinkContentBlock(
            name: 'lib/main.dart',
            uri: 'file:///workspace/lib/main.dart',
            mimeType: 'text/x-dart',
            size: 2048,
          ),
        ),
      ),
    );

    await client.requestPermission(
      RequestPermissionRequest(
        sessionId: sessionId,
        toolCall: ToolCallUpdate(
          toolCallId: 'tool-1',
          title: 'Edit lib/main.dart',
        ),
        options: [
          PermissionOption(
            optionId: 'allow-once',
            name: 'Allow once',
            kind: PermissionOptionKind.allowOnce,
          ),
          PermissionOption(
            optionId: 'allow-always',
            name: 'Always allow',
            kind: PermissionOptionKind.allowAlways,
          ),
          PermissionOption(
            optionId: 'reject-once',
            name: 'Reject',
            kind: PermissionOptionKind.rejectOnce,
          ),
        ],
      ),
    );

    return PromptResponse(stopReason: StopReason.endTurn);
  }
}

Future<void> main() async {
  final server = await AcpHttpServer.bind(
    InternetAddress.loopbackIPv4,
    8787,
    agentFactory: (connection) => _DemoAgent(connection),
  );
  print('ACP demo: ws://127.0.0.1:${server.port}/acp');
  await Completer<void>().future;
}
