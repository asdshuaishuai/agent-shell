import 'package:agent_shell_mvp/models/mini_app.dart';

import 'dart:ui' show Size;

import 'package:agent_shell_mvp/models/workspace_selection.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:agent_shell_mvp/services/workspace_files.dart';
import 'package:agent_shell_mvp/workbench/chat_item.dart';
import 'package:agent_shell_mvp/workbench/task_registry.dart';
import 'package:agent_shell_mvp/workbench/workbench_controller.dart';
import 'package:agent_shell_mvp/workbench/workspace_change.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// A session that remembers whether it was ended.
class TrackedSession extends FakeAgentSession {
  bool closed = false;

  @override
  Future<void> dispose() {
    closed = true;
    return super.dispose();
  }
}

/// Lets the events already sent reach a controller.
Future<void> delivered() => Future<void>.delayed(Duration.zero);

/// Waits until [condition] holds, for sessions that connect on their own.
Future<void> until(bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await delivered();
  }
  expect(condition(), isTrue, reason: 'the condition was not reached in time');
}

/// What the bridge would say the agent remembers.
final catalog = AgentWorkspaceIndex(
  maxHosts: 3,
  workspaces: const [
    AgentWorkspaceInfo(
      cwd: '/w/one',
      name: 'one',
      sessionCount: 1,
      sessions: [AgentTaskInfo(id: 's-1', name: 'Design the app')],
    ),
  ],
);

/// What the workbench has open: which agent the sidebar shows, how a file's
/// change becomes a tab, what is asked of the bridge, and what closing does.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final step = stepApp();
  const claude = MiniApp(
    id: 'claude',
    name: 'Claude Code',
    kind: MiniAppKind.acp,
    accentHex: '#D97706',
    acp: AcpSpec(transport: AcpTransportKind.claude, target: 'claude'),
  );

  late WorkbenchController workbench;
  late List<TrackedSession> sessions;

  setUp(() {
    prepareWorkbenchTest();
    sessions = [];
    workbench = WorkbenchController(
      agents: [step, claude],
      registry: TaskRegistry(
        sessionFactory: (app, target) async {
          final session = TrackedSession();
          sessions.add(session);
          return session;
        },
      ),
    );
  });

  tearDown(() async {
    await workbench.close();
    workbench.dispose();
    endWorkbenchTest();
  });

  /// Opens a task of [app] and waits until its session is in.
  Future<TaskEntry> open(MiniApp app, {WorkspaceSelection? selection}) async {
    final entry = await workbench.registry.open(app, selection: selection);
    await until(() => entry.controller.session != null);
    return entry;
  }

  WorkspaceFileChange change(String path, String text) =>
      WorkspaceFileChange(path: path, oldText: '', newText: text);

  List<String> paths() => [for (final tab in workbench.diffTabs) tab.file.path];

  group('sidebar', () {
    test(
      'it shows the agent of the task in front, until one is picked',
      () async {
        expect(
          workbench.sidebarAgent,
          same(step),
          reason: 'the first there is',
        );

        await open(claude);
        expect(workbench.sidebarAgent, same(claude));

        // Picked by hand, it stays put while another task comes in front.
        workbench.showInSidebar(step);
        final picked = await workbench.registry.open(claude);
        expect(workbench.sidebarAgent, same(step));

        // Put in front from the workbench, it turns to the task's agent.
        workbench.activateTask(picked);
        expect(workbench.sidebarAgent, same(claude));
        expect(workbench.activeTask, same(picked));
      },
    );

    test('the cross-agent overview can be selected and filtered again', () {
      workbench.showAllInSidebar();
      expect(workbench.showsAllAgents, isTrue);
      expect(workbench.sidebarAgent, isNull);
      expect(workbench.newTaskAgent, same(step));

      workbench.showInSidebar(claude);
      expect(workbench.showsAllAgents, isFalse);
      expect(workbench.sidebarAgent, same(claude));
      expect(workbench.newTaskAgent, same(claude));
    });

    test('tasks are told apart by agent', () async {
      expect(workbench.tasksOf(step), isEmpty);
      final one = await open(step);
      final two = await open(claude);
      final three = await open(step);

      expect(workbench.tasksOf(step), [one, three]);
      expect(workbench.tasksOf(claude), [two]);
    });
  });

  group('what waits for the user', () {
    AcpPermissionRequest request(String id) => AcpPermissionRequest(
      id: id,
      toolName: 'Bash',
      options: const [
        AcpPermissionOption(id: 'allow', name: 'Allow', kind: 'allow_once'),
        AcpPermissionOption(id: 'reject', name: 'Reject', kind: 'reject_once'),
      ],
    );

    test(
      'every task is counted, and the first in tab order comes first',
      () async {
        final one = await open(step);
        final two = await open(claude);
        expect(workbench.waiting, 0);
        expect(workbench.firstWaiting, isNull);

        sessions[0].emit(request('p1'));
        await delivered();
        expect(workbench.waiting, 1);
        expect(workbench.waitingOf(step), 1);
        expect(workbench.waitingOf(claude), 0);
        expect(workbench.firstWaiting, same(one));

        sessions[1].emit(request('p2'));
        sessions[1].emit(request('p3'));
        await delivered();
        expect(workbench.waiting, 2, reason: 'tasks, not requests');
        expect(workbench.waitingOf(claude), 1);
        expect(workbench.restlessTasks, 2);

        // The first one answered, the other is still waiting.
        final asked = one.controller.items
            .where((item) => item.kind == ChatItemKind.permission)
            .single;
        await one.controller.respondPermission(
          asked,
          asked.permission!.options.first,
        );
        await delivered();
        expect(workbench.waiting, 1);
        expect(workbench.firstWaiting, same(two));
      },
    );
  });

  group('what waits for the user', () {
    test('a request the agent gave up on stops counting', () async {
      final one = await open(step);
      sessions[0].emit(
        AcpPermissionRequest(
          id: 'p1',
          toolName: 'Bash',
          options: const [
            AcpPermissionOption(id: 'allow', name: 'Allow', kind: 'allow_once'),
          ],
        ),
      );
      await delivered();
      expect(workbench.waiting, 1);
      expect(workbench.firstWaiting, same(one));

      sessions[0].emit(const AcpPermissionClosed('p1'));
      await delivered();
      expect(workbench.waiting, 0);
      expect(workbench.firstWaiting, isNull);
      expect(workbench.restlessTasks, 0);
    });
  });

  group('diff tabs', () {
    test(
      'a file of the workspace is a tab too: after its task, one per file',
      () async {
        final one = await open(step);
        final two = await open(claude);
        workbench.openFile(one, 'lib/main.dart');
        workbench.openDiff(one, change('lib/a.dart', 'one'));
        workbench.openFile(two, 'README.md');
        expect(
          [for (final tab in workbench.tabs) tab.id],
          [one.id, 'file-1', 'diff-1', two.id, 'file-2'],
          reason: 'each task, then what was opened from it',
        );
        expect(
          workbench.activeTab,
          isA<FileTab>().having((tab) => tab.path, 'path', 'README.md'),
        );
        expect(workbench.frontTask, two);
        expect(workbench.activeDiff, isNull, reason: 'a file is no change');

        // The same file of a task is the same tab, brought in front.
        workbench.activateTask(one);
        workbench.openFile(one, 'lib/main.dart');
        expect(workbench.activeTaskTab?.id, 'file-1');
        expect(workbench.tabs.whereType<FileTab>(), hasLength(2));

        // Beside the task in front, and gone when its task is.
        workbench.activateTask(one);
        workbench.openFile(two, 'README.md', beside: true);
        expect(workbench.splitTab, isA<FileTab>());
        expect(
          workbench.splitCandidate,
          two,
          reason: 'the task whose file is in front',
        );
        await workbench.registry.close(two.id);
        expect(workbench.tabs.whereType<FileTab>().map((tab) => tab.path), [
          'lib/main.dart',
        ]);
        expect(workbench.splitShown(const Size(1440, 900)), isFalse);

        // Where a task works is where its files are read from.
        expect(
          workbench.folderOf(one),
          isNull,
          reason: 'nothing is known of it yet',
        );
        await one.controller.open(
          const WorkspaceSelection(cwd: '/w/one', workspaceName: 'one'),
        );
        expect(workbench.folderOf(one)?.cwd, '/w/one');
      },
    );

    test('a file is one tab, showing its latest change', () async {
      final task = await open(step);
      workbench.openDiff(task, change('lib/a.dart', 'one'));
      workbench.openDiff(task, change('lib/b.dart', 'one'));
      workbench.openDiff(task, change('lib/a.dart', 'two'));

      expect(paths(), ['lib/a.dart', 'lib/b.dart']);
      final shown = workbench.activeDiff!;
      expect(shown.file.path, 'lib/a.dart');
      expect(shown.file.newText, 'two');
      expect(workbench.fileOf(shown).newText, 'two');

      // The agent edits the file once more: the tab shows that.
      sessions.last.emit(
        const AcpToolCall(
          toolCallId: 'edit-1',
          title: 'Edit a.dart',
          status: 'completed',
          diffs: [
            AcpDiff(path: 'lib/a.dart', oldText: 'two', newText: 'three'),
          ],
        ),
      );
      await delivered();
      expect(workbench.fileOf(shown).newText, 'three');
      expect(
        workbench.diffTabs.map((tab) => tab.taskId),
        everyElement(task.id),
      );
    });

    test('a tab sits with its task and goes when the task does', () async {
      final one = await open(step);
      final two = await open(claude);
      workbench.openDiff(one, change('a', '1'));
      workbench.openDiff(two, change('c', '1'));
      workbench.openDiff(one, change('b', '1'));
      expect(paths(), ['a', 'b', 'c'], reason: 'each after its task');

      await workbench.registry.close(one.id);
      expect(paths(), ['c']);
      expect(workbench.activeDiff, isNull, reason: 'the one in front is gone');
      expect(workbench.diffTabs.single.taskId, two.id);

      // Closing a tab that is not in front leaves the one that is.
      workbench.openDiff(two, change('d', '1'));
      final shown = workbench.activeDiff!;
      workbench.closeTab(workbench.diffTabs.first.id);
      expect(paths(), ['d']);
      expect(workbench.activeDiff, same(shown));
      workbench.closeTab(shown.id);
      expect(workbench.diffTabs, isEmpty);
    });

    test('putting a task in front leaves no file in front', () async {
      final task = await open(step);
      workbench.openDiff(task, change('a', '1'));
      expect(workbench.activeDiff, isNotNull);
      workbench.activateTask(task);
      expect(workbench.activeDiff, isNull);
      expect(workbench.diffTabs, hasLength(1), reason: 'the tab stays');
    });
  });

  group('workspace files', () {
    test('agent changes refresh a workspace tree that has been read', () async {
      var listings = 0;
      WorkspaceFilesClient.debugList =
          (target, {required agent, required cwd, required path}) async {
            listings += 1;
            return const [];
          };
      final entry = await open(
        step,
        selection: const WorkspaceSelection(
          cwd: '/w/one',
          workspaceName: 'one',
        ),
      );
      final folder = workbench.folderOf(entry)!;
      await workbench.files.open(folder, '');
      expect(listings, 1);

      sessions.single.emit(
        const AcpToolCall(
          toolCallId: 't1',
          title: 'Edit',
          status: 'completed',
          diffs: [AcpDiff(path: 'a.dart', newText: 'next')],
        ),
      );
      await delivered();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(listings, greaterThan(1));
    });
  });

  group('what the agents remember', () {
    test('it is read again once a task is in', () async {
      var asked = 0;
      AgentWorkspaceClient.debugFetch = (target, {agent}) async {
        asked += 1;
        return catalog;
      };

      final reading = workbench.loadIndex(step);
      expect(workbench.indexLoading(step), isTrue);
      expect(
        identical(workbench.loadIndex(step), reading),
        isTrue,
        reason: 'asked once while it is being asked',
      );
      expect(await reading, same(catalog));
      expect(asked, 1);
      expect(workbench.indexLoading(step), isFalse);
      expect(workbench.indexFor(step), same(catalog));

      // How many sessions the agent keeps alive comes with it.
      expect(workbench.registry.maxHostsFor(TaskRegistry.agentIdOf(step)), 3);
      expect(workbench.registry.maxHostsFor('another'), 2);

      final task = await open(step);
      await until(() => !task.controller.connecting);
      expect(asked, 2, reason: 'a new task joins the catalog');

      // The bridge stops answering: the last reading stands.
      AgentWorkspaceClient.debugFetch = (target, {agent}) async {
        throw StateError('no bridge there');
      };
      expect(await workbench.loadIndex(step), same(catalog));
      expect(workbench.indexFor(step), same(catalog));
      expect(workbench.indexLoading(step), isFalse);
    });

    test('an agent with no bridge to ask is not asked', () async {
      var asked = 0;
      AgentWorkspaceClient.debugFetch = (target, {agent}) async {
        asked += 1;
        return catalog;
      };
      const notes = MiniApp(
        id: 'notes',
        name: 'Notes',
        kind: MiniAppKind.web,
        accentHex: '#000000',
      );

      expect(await workbench.loadIndex(notes), isNull);
      expect(asked, 0);
      expect(workbench.indexLoading(notes), isFalse);
    });
  });

  group('side by side', () {
    const desk = Size(1440, 900);

    test('a tab goes beside the one in front, and stays until let go of', () async {
      final one = await open(step);
      final two = await open(claude);
      workbench.toggleSplit(desk);

      // In front stays the one opened last; beside goes the one used before.
      expect(workbench.activeTask, same(two));
      expect(workbench.splitTab, same(one));
      expect(workbench.splitShown(desk), isTrue);
      // Narrower than two, it is only remembered.
      expect(workbench.splitShown(const Size(1200, 800)), isFalse);

      // Asked again, the pane beside closes; asked once more, the same is back.
      workbench.toggleSplit(desk);
      expect(workbench.splitShown(desk), isFalse);
      workbench.toggleSplit(desk);
      expect(workbench.splitTab, same(one));

      workbench.closeSplit();
      expect(workbench.splitShown(desk), isFalse);
      expect(
        workbench.activeTask,
        same(two),
        reason: 'nothing moved in front on that account',
      );
    });

    test('the tab beside takes the place in front when asked for it', () async {
      final one = await open(step);
      final two = await open(claude);
      workbench.toggleSplit(desk);

      workbench.activateTask(one);
      expect(workbench.activeTask, same(one));
      expect(workbench.splitTab, same(two), reason: 'what was in front');

      workbench.swapSplit();
      expect(workbench.activeTask, same(two));
      expect(workbench.splitTab, same(one));
    });

    test(
      'the pane the user is in is the one that stays when the other goes',
      () async {
        final one = await open(step);
        final two = await open(claude);
        workbench.toggleSplit(desk);
        expect(workbench.currentTask(desk), same(two));

        workbench.useSplit(true);
        expect(workbench.currentTask(desk), same(one));
        // Narrower than two there is only the one in front to be at.
        expect(workbench.currentTask(const Size(1200, 800)), same(two));

        workbench.closeSplit();
        expect(
          workbench.activeTask,
          same(one),
          reason: 'the task the user was at',
        );
        expect(workbench.splitShown(desk), isFalse);
      },
    );

    test(
      'the pane beside closes by itself once it has nothing else to show',
      () async {
        final one = await open(step);
        final two = await open(claude);
        workbench.toggleSplit(desk);

        // The task in front is closed: the one beside is all that is left.
        await workbench.registry.close(two.id);
        expect(workbench.activeTask, same(one));
        expect(workbench.splitShown(desk), isFalse);
        expect(workbench.splitTab, isNull);

        // A change in front has its conversation beside it; the change closed,
        // that conversation is what is in front.
        final three = await open(claude);
        workbench.openDiff(three, change('a', '1'));
        workbench.toggleSplit(desk);
        expect(workbench.activeDiff, isNotNull);
        expect(workbench.splitTab, same(three));
        workbench.closeTab(workbench.activeDiff!.id);
        expect(workbench.splitShown(desk), isFalse);
        expect(workbench.splitTab, isNull);
      },
    );

    test(
      'a change opened from beside stays there until it is asked for',
      () async {
        final one = await open(step);
        final two = await open(claude);
        workbench.toggleSplit(desk);

        workbench.openDiff(one, change('lib/a.dart', 'one'), beside: true);
        expect(
          workbench.activeTask,
          same(two),
          reason: 'in front, nothing moved',
        );
        expect(workbench.activeDiff, isNull);
        expect(
          workbench.splitTab,
          isA<DiffTab>().having((tab) => tab.file.path, 'path', 'lib/a.dart'),
        );

        // Asked for in front, the change takes the front, and what was in
        // front goes beside it.
        workbench.openDiff(one, change('lib/a.dart', 'two'));
        expect(workbench.activeDiff?.file.newText, 'two');
        expect(workbench.splitTab, same(two));
        expect(workbench.diffTabs, hasLength(1));
      },
    );

    test('what is said and done is about the pane the user is at', () async {
      const where = WorkspaceSelection(cwd: '/w/app', workspaceName: 'app');
      final one = await open(step, selection: where);
      final two = await open(claude, selection: where);
      workbench.toggleSplit(desk);
      workbench.useSplit(true);

      expect(workbench.currentTask(desk), same(one));
      // The task the user was at is the one to pick up next time.
      expect(workbench.recentStore.tasks.first.agentId, 'step');
      // Used now, so the last to give up its session.
      expect(one.lastUsed.isAfter(two.lastUsed), isTrue);
    });

    test('a change in front is about its task, whoever was in front', () async {
      final one = await open(step);
      final two = await open(claude);
      workbench.openDiff(one, change('a', '1'));

      expect(workbench.activeTask, same(two));
      expect(
        workbench.currentTask(desk),
        same(one),
        reason: 'the panels show the change, and what it came from',
      );
    });
  });

  group('arrangement', () {
    test('a change is kept and told', () {
      var told = 0;
      workbench.addListener(() => told += 1);

      workbench.setLayout(
        (layout) => layout.copyWith(
          sidebarWidth: 320,
          auxPane: 'usage',
          bottomOpen: true,
        ),
      );

      final layout = workbench.layout;
      expect(layout.sidebarWidth, 320);
      expect(layout.auxPane, 'usage');
      expect(layout.bottomOpen, isTrue);
      expect(told, greaterThan(0));
    });

    test('closing ends every task', () async {
      await open(step);
      await open(claude);
      expect(sessions, hasLength(2));

      await workbench.close();

      expect(workbench.registry.tasks, isEmpty);
      expect(workbench.activeTask, isNull);
      expect(sessions.map((session) => session.closed), everyElement(isTrue));
    });
  });
}
