import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('derives the HTTP workspace endpoint from a ws target', () {
    expect(
      AgentWorkspaceClient.workspaceEndpoint('ws://192.168.1.10:8790/step')
          .toString(),
      'http://192.168.1.10:8790/workspaces',
    );
    expect(
      AgentWorkspaceClient.workspaceEndpoint('wss://bridge.example/step')
          .toString(),
      'https://bridge.example/workspaces',
    );
  });

  test('asks the bridge for one agent catalog', () {
    expect(
      AgentWorkspaceClient.workspaceEndpoint(
        'ws://127.0.0.1:8790/step',
        agent: 'step',
      ).toString(),
      'http://127.0.0.1:8790/workspaces?agent=step',
    );
    expect(
      AgentWorkspaceClient.workspaceEndpoint('ws://127.0.0.1:8790/zcode')
          .toString(),
      'http://127.0.0.1:8790/workspaces',
    );
  });

  test('the catalog URL never carries the bridge token', () {
    final uri = AgentWorkspaceClient.workspaceEndpoint(
      'ws://host:8790/step?token=abc',
      agent: 'step',
    );
    expect(uri.toString(), 'http://host:8790/workspaces?agent=step');
    expect(uri.queryParameters.containsKey('token'), isFalse);
  });

  test('adds workspace and task without dropping existing query', () {
    final url = AgentWorkspaceClient.withSelection(
      'ws://host:8790/step?region=abc&cwd=/old',
      cwd: '/Volumes/dev/app',
      sessionId: 'sess_1',
    );
    final uri = Uri.parse(url);
    expect(uri.queryParameters['region'], 'abc');
    expect(uri.queryParameters['cwd'], '/Volumes/dev/app');
    expect(uri.queryParameters['session'], 'sess_1');
  });

  test('a new task clears a previously selected session', () {
    final url = AgentWorkspaceClient.withSelection(
      'ws://host:8790/step?cwd=/old&session=sess_1',
      cwd: '/new',
    );
    final uri = Uri.parse(url);
    expect(uri.queryParameters['cwd'], '/new');
    expect(uri.queryParameters.containsKey('session'), isFalse);
  });
}
