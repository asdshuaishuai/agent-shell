import 'dart:convert';
import 'dart:io';

import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/acp_session_factory.dart';
import 'package:agent_shell_mvp/services/transport_security.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'installed ACP agents negotiate and open a session without a prompt',
    () async {
      final requested = Platform.environment['ACP_CANARY_AGENTS'];
      final ids = requested == null || requested.trim().isEmpty
          ? const ['claude', 'codex', 'dsh', 'mcode']
          : requested
                .split(',')
                .map((id) => id.trim())
                .where((id) => id.isNotEmpty);
      final results = <Map<String, Object?>>[];
      for (final id in ids) {
        final transport = switch (id) {
          'claude' => AcpTransportKind.claude,
          'codex' => AcpTransportKind.codex,
          'dsh' => AcpTransportKind.dsh,
          'mcode' => AcpTransportKind.mcode,
          _ => null,
        };
        if (transport == null) {
          results.add({'agent': id, 'ok': false, 'error': 'unknown agent'});
          continue;
        }
        final workspace = await Directory.systemTemp.createTemp(
          'agent-shell-acp-canary-',
        );
        final app = MiniApp(
          id: 'canary-$id',
          name: id,
          kind: MiniAppKind.acp,
          accentHex: '#5B5BD6',
          acp: AcpSpec(
            transport: transport,
            target: 'ws://127.0.0.1:8799/$id',
            cwd: workspace.path,
          ),
        );
        try {
          final session = await connectAcpSessionAuto(
            app,
            preferLocal: true,
            replayHistory: false,
          ).timeout(const Duration(seconds: 90));
          results.add({
            'agent': id,
            'ok': session.isConnected,
            'protocolVersion': session.protocolVersion,
            'session': session.sessionId != null,
          });
          try {
            await session.closeSession().timeout(const Duration(seconds: 20));
          } finally {
            await session.dispose();
          }
        } on Object catch (error) {
          results.add({
            'agent': id,
            'ok': false,
            'error': TransportSecurity.redactText(error.toString()),
          });
        } finally {
          await workspace.delete(recursive: true);
        }
      }
      stdout.writeln(jsonEncode(results));
      expect(results.where((result) => result['ok'] != true), isEmpty);
    },
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
