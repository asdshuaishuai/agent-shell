import 'dart:convert';

import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:agent_shell_mvp/workbench/recent_tasks.dart';
import 'package:agent_shell_mvp/workbench/task_registry.dart';
import 'package:agent_shell_mvp/workbench/workbench_controller.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// Lets the events already sent reach a controller.
Future<void> delivered() => Future<void>.delayed(Duration.zero);

RecentTask task(
  String agent, {
  String cwd = '/work/app',
  String? sessionId,
  DateTime? at,
}) => RecentTask(
  agentId: agent,
  agentName: agent,
  cwd: cwd,
  workspaceName: 'app',
  sessionId: sessionId,
  title: 'Do the thing',
  lastUsed: at ?? DateTime.now(),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the list of recent tasks', () {
    late RecentTasksStore store;
    setUp(() => store = RecentTasksStore.inMemory());
    tearDown(() => store.dispose());

    test('a task touched again comes first, and is kept once', () {
      store
        ..touch(task('a', sessionId: '1'))
        ..touch(task('b', sessionId: '2'))
        ..touch(task('a', sessionId: '1'));

      expect([for (final t in store.tasks) t.agentId], ['a', 'b']);
    });

    test('an entry from before the task had a session gives way to it', () {
      // Opened, so listed with nothing but its workspace; then connected.
      store
        ..touch(task('a'))
        ..touch(task('b'))
        ..touch(task('a', sessionId: '1'));

      expect(
        [for (final t in store.tasks) '${t.agentId}:${t.sessionId}'],
        ['a:1', 'b:null'],
      );
    });

    test('a task waiting for its session is listed once per workspace', () {
      store
        ..touch(task('a'))
        ..touch(task('a'));
      expect(store.tasks.length, 1);
    });

    test('no more than eight are kept, the oldest let go first', () {
      for (var i = 0; i < 10; i++) {
        store.touch(task('agent$i', sessionId: '$i'));
      }
      expect(store.tasks.length, RecentTasksStore.keep);
      expect(store.tasks.first.agentId, 'agent9');
      expect(store.tasks.last.agentId, 'agent2');
    });

    test('what is forgotten is off the list; the rest stays', () {
      final gone = task('a', sessionId: '1');
      store
        ..touch(gone)
        ..touch(task('b', sessionId: '2'))
        ..touch(task('c', sessionId: '3'));

      store.forget(gone);
      expect([for (final t in store.tasks) t.agentId], ['c', 'b']);

      store.forgetAgent('c');
      expect([for (final t in store.tasks) t.agentId], ['b']);
      // Forgetting what is not there changes nothing.
      store.forget(gone);
      expect([for (final t in store.tasks) t.agentId], ['b']);
    });

    test('a task is named by its title, else by its workspace', () {
      expect(task('a', sessionId: '1').copyWith(title: '  ').name, 'app');
      expect(task('a', sessionId: '1').name, 'Do the thing');
    });

    test(
      'what was kept is read back, and what cannot be is left out',
      () async {
        SharedPreferences.setMockInitialValues({
          RecentTasksStore.storageKey: jsonEncode([
            task('a', sessionId: '1').toJson(),
            {'agentId': 'broken'},
            'not even a map',
          ]),
        });
        final loaded = await RecentTasksStore.load();
        addTearDown(loaded.dispose);

        expect([for (final t in loaded.tasks) t.agentId], ['a']);
        expect(loaded.tasks.single.sessionId, '1');
        expect(loaded.tasks.single.name, 'Do the thing');
      },
    );

    test('what is kept is written down as it changes', () async {
      SharedPreferences.setMockInitialValues({});
      final saved = await RecentTasksStore.load();
      addTearDown(saved.dispose);

      saved.touch(task('a', sessionId: '1'));
      await delivered();

      final again = await RecentTasksStore.load();
      addTearDown(again.dispose);
      expect([for (final t in again.tasks) t.agentId], ['a']);
    });
  });

  group('the workbench', () {
    late WorkbenchController workbench;
    late RecentTasksStore recent;

    setUp(() {
      prepareWorkbenchTest();
      recent = RecentTasksStore.inMemory();
      workbench = WorkbenchController(
        agents: [stepApp()],
        recentStore: recent,
        registry: TaskRegistry(
          sessionFactory: (app, target) async {
            await Future<void>.delayed(const Duration(milliseconds: 20));
            return FakeAgentSession();
          },
        ),
      );
    });

    tearDown(() async {
      await workbench.close();
      workbench.dispose();
      recent.dispose();
      endWorkbenchTest();
    });

    test(
      'the task in front is put down as recent once it lives somewhere',
      () async {
        await workbench.registry.open(
          stepApp(),
          selection: const WorkspaceSelection(
            cwd: '/work/app',
            workspaceName: 'app',
          ),
        );
        // The session takes a moment; then the task is known by its id.
        await Future<void>.delayed(const Duration(milliseconds: 100));

        expect(recent.tasks.single.agentId, 'step');
        expect(recent.tasks.single.cwd, '/work/app');
        expect(recent.tasks.single.sessionId, 'fake-session');
        expect(recent.tasks.single.name, 'app');
      },
    );

    test('going back to a task puts it first', () async {
      final first = await workbench.registry.open(
        stepApp(),
        selection: const WorkspaceSelection(cwd: '/one', workspaceName: 'one'),
      );
      await workbench.registry.open(
        stepApp(),
        selection: const WorkspaceSelection(cwd: '/two', workspaceName: 'two'),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(recent.tasks.first.cwd, '/two');

      workbench.activateTask(first);
      expect(recent.tasks.first.cwd, '/one');
    });

    testWidgets('a task the page was asked for is opened where it was left', (
      tester,
    ) async {
      final targets = <String?>[];
      WorkbenchPage.debugSessionFactory = (app, target) async {
        targets.add(target);
        return FakeAgentSession();
      };
      await tester.pumpWidget(
        MaterialApp(
          home: WorkbenchPage(
            app: stepApp(),
            initialSelection: const WorkspaceSelection(
              cwd: '/work/app',
              workspaceName: 'app',
              sessionId: 's-1',
              taskTitle: 'Add the pull panel',
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 1));

      final query = Uri.parse(targets.single!).queryParameters;
      expect(query['cwd'], '/work/app');
      expect(query['session'], 's-1');
    });

    testWidgets(
      'a task missing from a stale catalog is still resumed, not replaced',
      (tester) async {
        final targets = <String?>[];
        WorkbenchPage.debugSessionFactory = (app, target) async {
          targets.add(target);
          return FakeAgentSession();
        };
        // The agent remembers the workspace, but not that task.
        AgentWorkspaceClient.debugFetch = (target, {agent}) async =>
            const AgentWorkspaceIndex(
              workspaces: [
                AgentWorkspaceInfo(
                  cwd: '/work/app',
                  name: 'app',
                  sessionCount: 1,
                  sessions: [AgentTaskInfo(id: 'other', name: 'Another task')],
                ),
              ],
            );
        await tester.pumpWidget(
          MaterialApp(
            home: WorkbenchPage(
              app: stepApp(),
              initialSelection: const WorkspaceSelection(
                cwd: '/work/app',
                workspaceName: 'app',
                sessionId: 'gone',
                taskTitle: 'A task that is gone',
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        await tester.pump(const Duration(seconds: 1));

        final query = Uri.parse(targets.single!).queryParameters;
        expect(query['cwd'], '/work/app');
        expect(query['session'], 'gone');
      },
    );
  });
}
