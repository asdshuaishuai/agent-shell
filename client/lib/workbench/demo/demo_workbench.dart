import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../../models/workspace_selection.dart';
import '../../services/acp_session.dart';
import '../../services/agent_models.dart';
import '../../services/agent_workspaces.dart';
import '../../services/bridge_agents.dart';
import '../../services/workspace_files.dart';
import '../layout_store.dart';
import '../task_registry.dart';
import '../workbench_controller.dart';
import '../workbench_page.dart';

/// Whether this build starts in the workbench with fixed data in it, see
/// [DemoWorkbench].
const demoWorkbench = bool.fromEnvironment('DEMO_WORKBENCH');

/// What the workbench with fixed data shows.
///
/// Every setting is an environment variable of the launch, so one build
/// serves every screen, theme and language. A simulator does not hand its
/// environment to the app, so each can also be given to the build as
/// `--dart-define=NAME=value`; what the build was given stands.
///
/// | Variable             | Values                                         |
/// | -------------------- | ---------------------------------------------- |
/// | `DEMO_THEME`         | `dark`, else light                             |
/// | `DEMO_LOCALE`        | `en`, `zh`, `zh_Hant`; the system's when unset |
/// | `DEMO_WINDOW`        | `1180x800`, the window on macOS                |
/// | `DEMO_AUX`           | `plan`, `usage`, `model`, `subagents`, `closed` |
/// | `DEMO_BOTTOM`        | `output`, `changes`, `subagents`, `closed`     |
/// | `DEMO_DIFF`          | `true`: a file's change in front               |
/// | `DEMO_SPLIT`         | `task`: one beside the one in front, `diff`: a change beside it, else none |
/// | `DEMO_FILES`         | `tree`: the sidebar shows the workspace's files, `tab`: one in front, `beside`: one beside the tab in front, else none |
/// | `DEMO_CAPTURE`       | a path: the window is written there as a PNG   |
/// | `DEMO_CAPTURE_DELAY` | seconds before that, 7 when unset              |
class DemoOptions {
  const DemoOptions({
    this.dark = false,
    this.locale,
    this.aux = 'plan',
    this.bottom = 'output',
    this.diff = false,
    this.split = 'off',
    this.files = 'off',
    this.capturePath,
    this.captureDelay = const Duration(seconds: 7),
  });

  final bool dark;
  final Locale? locale;
  final String aux;
  final String bottom;
  final bool diff;

  /// What is shown beside the tab in front, when the window is wide enough.
  final String split;

  /// How the files of the workspace come in: the sidebar's tree, a file in a
  /// tab, or one beside the tab in front.
  final String files;
  final String? capturePath;
  final Duration captureDelay;

  /// The settings as they were given to the build.
  static const _built = {
    'DEMO_THEME': String.fromEnvironment('DEMO_THEME'),
    'DEMO_LOCALE': String.fromEnvironment('DEMO_LOCALE'),
    'DEMO_AUX': String.fromEnvironment('DEMO_AUX'),
    'DEMO_BOTTOM': String.fromEnvironment('DEMO_BOTTOM'),
    'DEMO_DIFF': String.fromEnvironment('DEMO_DIFF'),
    'DEMO_SPLIT': String.fromEnvironment('DEMO_SPLIT'),
    'DEMO_FILES': String.fromEnvironment('DEMO_FILES'),
  };

  ThemeMode get themeMode => dark ? ThemeMode.dark : ThemeMode.light;

  factory DemoOptions.fromEnvironment(Map<String, String> launch) {
    final environment = {
      ...launch,
      for (final MapEntry(key: name, value: value) in _built.entries)
        if (value.isNotEmpty) name: value,
    };
    Locale? locale;
    switch (environment['DEMO_LOCALE']) {
      case 'en':
        locale = const Locale('en');
      case 'zh':
        locale = const Locale('zh');
      case 'zh_Hant':
        locale = const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
        );
    }
    return DemoOptions(
      dark: environment['DEMO_THEME'] == 'dark',
      locale: locale,
      aux: environment['DEMO_AUX'] ?? 'plan',
      bottom: environment['DEMO_BOTTOM'] ?? 'output',
      diff: environment['DEMO_DIFF'] == 'true',
      split: environment['DEMO_SPLIT'] ?? 'off',
      files: environment['DEMO_FILES'] ?? 'off',
      capturePath: environment['DEMO_CAPTURE'],
      captureDelay: Duration(
        seconds: int.tryParse(environment['DEMO_CAPTURE_DELAY'] ?? '') ?? 7,
      ),
    );
  }
}

/// The workbench with fixed data and no agent behind it: for looking it over
/// on every screen, and for the screenshots of the docs.
///
/// Three tasks are open. The one in front has finished a turn that reads,
/// plans, edits, delegates and tests. Behind it, one waits for the user to
/// allow a command and one is still writing. What each task then says is
/// [DemoTurn]. Where the window is wide enough, one of them can be shown
/// beside the one in front, see `DemoOptions.split`.
class DemoWorkbench extends StatefulWidget {
  const DemoWorkbench({super.key, required this.options});

  final DemoOptions options;

  @override
  State<DemoWorkbench> createState() => _DemoWorkbenchState();
}

class _DemoWorkbenchState extends State<DemoWorkbench> {
  final _captureKey = GlobalKey();
  final List<ui.FrameTiming> _perfTimings = [];
  Timer? _perfTimer;
  bool _perfCaptureStarted = false;

  void _onPerfTimings(List<ui.FrameTiming> timings) {
    if (mounted) _perfTimings.addAll(timings);
  }

  void _startPerfCapture() {
    _perfCaptureStarted = true;
    SchedulerBinding.instance.addTimingsCallback(_onPerfTimings);
    _perfTimer = Timer(const Duration(seconds: 20), () {
      final samples =
          _perfTimings
              .map<int>(
                (timing) =>
                    timing.buildDuration.inMicroseconds +
                    timing.rasterDuration.inMicroseconds,
              )
              .toList()
            ..sort();
      if (samples.isEmpty) return;
      final total = samples.fold<int>(0, (sum, value) => sum + value);
      final average = total / samples.length / 1000;
      final p95 = samples[(samples.length * 0.95).floor()] / 1000;
      final worst = samples.last / 1000;
      debugPrint(
        'DEMO_PERF frames=${samples.length} '
        'avg=${average.toStringAsFixed(2)}ms '
        'p95=${p95.toStringAsFixed(2)}ms worst=${worst.toStringAsFixed(2)}ms',
      );
    });
  }

  @override
  void initState() {
    super.initState();
    final options = widget.options;
    // Nothing of this launch outlives it: the arrangement is not kept, and
    // every session is the demo's.
    WorkbenchPage.debugLayoutStore = LayoutStore.inMemory();
    WorkbenchPage.debugSessionFactory = (app, target) async =>
        DemoSession(app.id, _sessionOf(target));
    WorkbenchPage.debugSeed = (workbench) => _seed(workbench, options);
    AgentWorkspaceClient.debugFetch = (target, {agent}) async =>
        _catalog(agent);
    AgentModelClient.debugFetch = (target, {required agent}) async =>
        _endpoints(agent);
    WorkspaceFilesClient.debugList = (
      target, {
      required agent,
      required cwd,
      required path,
    }) async => _demoFolder(cwd, path);
    WorkspaceFilesClient.debugRead = (
      target, {
      required agent,
      required cwd,
      required path,
    }) async => _demoFile(cwd, path);
    final path = options.capturePath;
    if (path != null) {
      Timer(options.captureDelay, () => unawaited(_capture(path)));
    }
    if (Platform.environment['DEMO_PERF'] == '1') _startPerfCapture();
  }

  @override
  void dispose() {
    _perfTimer?.cancel();
    if (_perfCaptureStarted) {
      SchedulerBinding.instance.removeTimingsCallback(_onPerfTimings);
    }
    WorkbenchPage.debugSeed = null;
    WorkbenchPage.debugSessionFactory = null;
    AgentWorkspaceClient.debugFetch = null;
    AgentModelClient.debugFetch = null;
    WorkspaceFilesClient.debugList = null;
    WorkspaceFilesClient.debugRead = null;
    super.dispose();
  }

  /// Writes what is on screen to [path], without the screen-recording
  /// permission a capture of the display would need.
  Future<void> _capture(String path) async {
    final boundary =
        _captureKey.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return;
    final image = await boundary.toImage(pixelRatio: 1);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (data == null) return;
    await File(path).writeAsBytes(data.buffer.asUint8List(), flush: true);
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      key: _captureKey,
      child: WorkbenchPage(
        app: _app(BridgeAgent.step),
        agents: [
          _app(BridgeAgent.claude),
          _app(BridgeAgent.codex),
          _app(BridgeAgent.zcode),
        ],
      ),
    );
  }
}

const _shellPath = 'client/lib/workbench/shell/compact_workbench_shell.dart';
const _testPath = 'client/test/workbench_shell_test.dart';

/// The open tasks, in the order of their tabs.
final _tasks = [
  (
    agent: BridgeAgent.step,
    workspace: ('/Users/dev/agent-shell', 'agent-shell'),
    session: 's-panel',
    title: 'Add a panel above the composer',
    turn: DemoTurn.rich,
  ),
  (
    agent: BridgeAgent.step,
    workspace: ('/Users/dev/agent-shell', 'agent-shell'),
    session: 's-slow',
    title: 'Find out why StepCode starts slowly',
    turn: DemoTurn.waiting,
  ),
  (
    agent: BridgeAgent.claude,
    workspace: ('/Users/dev/agent-shell', 'agent-shell'),
    session: 'c-docs',
    title: 'Document the workbench layouts',
    turn: DemoTurn.writing,
  ),
];

MiniApp _app(BridgeAgent agent) => MiniApp(
  id: agent.id,
  name: agent.defaultName,
  kind: MiniAppKind.acp,
  accentHex: agent.accentHex,
  acp: AcpSpec(
    transport: agent.transport,
    target: 'ws://127.0.0.1:8799${agent.path}',
  ),
);

/// What the bridge would answer, were one there.
AgentWorkspaceIndex _catalog(String? agent) => switch (agent) {
  'step' => AgentWorkspaceIndex(
    maxHosts: 3,
    workspaces: const [
      AgentWorkspaceInfo(
        cwd: '/Users/dev/agent-shell',
        name: 'agent-shell',
        sessionCount: 3,
        sessions: [
          AgentTaskInfo(id: 's-panel', name: 'Add a panel above the composer'),
          AgentTaskInfo(
            id: 's-slow',
            name: 'Find out why StepCode starts slowly',
          ),
          AgentTaskInfo(
            id: 's-usage',
            name: 'Show the context that is left in the status bar',
          ),
        ],
      ),
      AgentWorkspaceInfo(
        cwd: '/Users/dev/deepcode-ui',
        name: 'deepcode-ui',
        sessionCount: 2,
        sessions: [
          AgentTaskInfo(id: 's-plan', name: 'Keep the plan while scrolling'),
          AgentTaskInfo(id: 's-split', name: 'Split two tasks side by side'),
        ],
      ),
      AgentWorkspaceInfo(
        cwd: '/Users/dev/site',
        name: 'site',
        sessionCount: 1,
        sessions: [AgentTaskInfo(id: 's-site', name: 'Publish the docs')],
      ),
    ],
  ),
  'claude' => const AgentWorkspaceIndex(
    workspaces: [
      AgentWorkspaceInfo(
        cwd: '/Users/dev/agent-shell',
        name: 'agent-shell',
        sessionCount: 2,
        sessions: [
          AgentTaskInfo(id: 'c-docs', name: 'Document the workbench layouts'),
          AgentTaskInfo(id: 'c-review', name: 'Review how the tabs close'),
        ],
      ),
    ],
  ),
  _ => const AgentWorkspaceIndex(workspaces: []),
};

/// The models the demo's StepCode runs on, and where each is served from: the
/// shape of what a bridge says, with nothing real in it.
const _demoModels = [
  AcpSettingOption(value: 'relay/kestrel-5', name: 'kestrel-5'),
  AcpSettingOption(value: 'relay/kestrel-5-air', name: 'kestrel-5-air'),
  AcpSettingOption(value: 'local/qwen3-coder', name: 'qwen3-coder'),
];

AgentModelEndpoints? _endpoints(String? agent) => switch (agent) {
  'step' => const AgentModelEndpoints([
    AgentModelProvider(
      id: 'relay',
      baseUrl: 'https://api.relay.example/v1',
      api: 'openai-responses',
      models: ['kestrel-5', 'kestrel-5-air'],
    ),
    AgentModelProvider(
      id: 'local',
      baseUrl: 'http://127.0.0.1:11434/v1',
      models: ['qwen3-coder'],
    ),
  ]),
  _ => null,
};

/// What the demo's StepCode lets a task be set to, as it says it after a turn.
AcpSettings _demoSettings({
  String model = 'relay/kestrel-5',
  String thinking = 'default',
  String permission = 'default',
}) => AcpSettings([
  AcpSetting(
    id: AcpSettingIds.model,
    name: 'Model',
    value: model,
    options: _demoModels,
  ),
  AcpSetting(
    id: AcpSettingIds.thinking,
    name: 'Thinking',
    value: thinking,
    options: [
      for (final level in const [
        'default',
        'off',
        'minimal',
        'low',
        'medium',
        'high',
        'xhigh',
      ])
        AcpSettingOption(value: level, name: level),
    ],
  ),
  AcpSetting(
    id: AcpSettingIds.permission,
    name: 'Permission',
    value: permission,
    options: [
      for (final mode in const [
        'default',
        'acceptEdits',
        'plan',
        'bypassPermissions',
        'dontAsk',
      ])
        AcpSettingOption(value: mode, name: mode),
    ],
  ),
]);

String _sessionOf(String? target) {
  final session = Uri.tryParse(target ?? '')?.queryParameters['session'];
  for (final task in _tasks) {
    if (task.session == session) return task.session;
  }
  return _tasks.first.session;
}

DemoTurn _turnOf(String session) =>
    _tasks.where((task) => task.session == session).first.turn;

/// Opens the tasks, then has each say its piece.
Future<void> _seed(WorkbenchController workbench, DemoOptions options) async {
  final registry = workbench.registry;
  final opened = <TaskEntry>[];
  for (final task in _tasks) {
    final (cwd, name) = task.workspace;
    final selection = WorkspaceSelection(
      cwd: cwd,
      workspaceName: name,
      sessionId: task.session,
      taskTitle: task.title,
    );
    opened.add(
      await registry.open(
        _app(task.agent),
        selection: selection,
        target: AgentWorkspaceClient.withSelection(
          _app(task.agent).acp!.target,
          cwd: cwd,
          sessionId: task.session,
        ),
      ),
    );
  }
  workbench.activateTask(opened.first);
  if (workbench.agents.length > 1) workbench.showAllInSidebar();
  unawaited(_play(workbench, opened, options));
}

Future<void> _play(
  WorkbenchController workbench,
  List<TaskEntry> tasks,
  DemoOptions options,
) async {
  for (final entry in tasks) {
    await _until(() => entry.controller.session != null);
  }
  // The two behind are still going; the one in front finishes.
  unawaited(tasks[1].controller.send(_askedOf(DemoTurn.waiting)));
  unawaited(tasks[2].controller.send(_askedOf(DemoTurn.writing)));
  final front = tasks.first;
  await front.controller.send(_askedOf(DemoTurn.rich));
  await _until(() => !front.controller.busy);

  final files = front.controller.workspaceSnapshot.files;
  if (options.diff && files.isNotEmpty) workbench.openDiff(front, files.first);
  if (options.split == 'task') {
    // Another agent's, still writing: two at work side by side.
    workbench.showBeside(tasks[2]);
  } else if (options.split == 'diff' && files.isNotEmpty) {
    workbench.openDiff(front, files.first, beside: true);
  }
  const read = 'client/lib/workbench/workbench_controller.dart';
  if (options.files == 'tree') {
    workbench.showFilesInSidebar();
  } else if (options.files == 'tab') {
    workbench.openFile(front, read);
  } else if (options.files == 'beside') {
    workbench.showFilesInSidebar();
    workbench.openFile(front, read, beside: true);
  }
  workbench.setLayout(
    (layout) => layout.copyWith(
      auxOpen: options.aux != 'closed',
      auxPane: options.aux == 'closed' ? layout.auxPane : options.aux,
      bottomOpen: options.bottom != 'closed',
      bottomPane: options.bottom == 'closed'
          ? layout.bottomPane
          : options.bottom,
    ),
  );
}

Future<void> _until(bool Function() holds) async {
  for (var i = 0; i < 500 && !holds(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

/// The workspace as the demo shows its files: a little of every kind.
const _demoTree = <String, List<(String, WorkspaceFileKind, int)>>{
  '': [
    ('client', WorkspaceFileKind.dir, 0),
    ('docs', WorkspaceFileKind.dir, 0),
    ('plugins', WorkspaceFileKind.dir, 0),
    ('.gitignore', WorkspaceFileKind.file, 640),
    ('LICENSE', WorkspaceFileKind.file, 34523),
    ('README.md', WorkspaceFileKind.file, 8412),
  ],
  'client': [
    ('lib', WorkspaceFileKind.dir, 0),
    ('test', WorkspaceFileKind.dir, 0),
    ('pubspec.yaml', WorkspaceFileKind.file, 1211),
  ],
  'client/lib': [
    ('l10n', WorkspaceFileKind.dir, 0),
    ('workbench', WorkspaceFileKind.dir, 0),
    ('main.dart', WorkspaceFileKind.file, 2841),
  ],
  'client/lib/l10n': [('app_strings.dart', WorkspaceFileKind.file, 148212)],
  'client/lib/workbench': [
    ('shell', WorkspaceFileKind.dir, 0),
    ('views', WorkspaceFileKind.dir, 0),
    ('layout_store.dart', WorkspaceFileKind.file, 8120),
    ('workbench_controller.dart', WorkspaceFileKind.file, 18442),
    ('workbench_page.dart', WorkspaceFileKind.file, 24110),
  ],
  'client/lib/workbench/shell': [
    ('compact_workbench_shell.dart', WorkspaceFileKind.file, 20118),
    ('wide_workbench_shell.dart', WorkspaceFileKind.file, 31204),
  ],
  'client/lib/workbench/views': [
    ('conversation_view.dart', WorkspaceFileKind.file, 16402),
    ('file_view.dart', WorkspaceFileKind.file, 10933),
  ],
  'client/test': [
    ('workbench_split_test.dart', WorkspaceFileKind.file, 22310),
    ('workbench_shell_test.dart', WorkspaceFileKind.file, 41876),
  ],
  'docs': [('index.html', WorkspaceFileKind.file, 30211)],
  'plugins': [
    ('core', WorkspaceFileKind.dir, 0),
    ('stepcode', WorkspaceFileKind.dir, 0),
  ],
  'plugins/core': [
    ('files.mjs', WorkspaceFileKind.file, 6720),
    ('hub.mjs', WorkspaceFileKind.file, 14102),
  ],
  'plugins/stepcode': [('adapter.mjs', WorkspaceFileKind.file, 40211)],
};

List<WorkspaceFileEntry> _demoFolder(String cwd, String path) => [
  for (final (name, kind, size)
      in _demoTree[path] ?? const <(String, WorkspaceFileKind, int)>[])
    WorkspaceFileEntry(name: name, kind: kind, size: size),
];

WorkspaceFileText _demoFile(String cwd, String path) => WorkspaceFileText(
  path: path,
  size: _demoTexts[path]?.length ?? 0,
  content: _demoTexts[path] ?? '',
);

const _controllerExcerpt = '''
/// What the workbench has open and how it is arranged.
///
/// It holds no widget. The shells read it and ask it to change; whatever
/// needs the user's answer first (which workspace, whether to stop a running
/// task) stays with the page.
class WorkbenchController extends ChangeNotifier {
  WorkbenchController({
    this.agents = const [],
    TaskRegistry? registry,
    LayoutStore? layoutStore,
    RecentTasksStore? recentStore,
  }) : registry = registry ?? TaskRegistry(),
       layoutStore = layoutStore ?? LayoutStore.inMemory();

  /// The agents a task can be started of, as the activity bar lists them.
  final List<MiniApp> agents;
  final TaskRegistry registry;
  final LayoutStore layoutStore;

  /// Puts [entry] in front. A task that had given up its session gets it
  /// back, and the sidebar turns to its agent.
  void activateTask(TaskEntry entry) {
    final wasInFront = activeTab;
    if (entry.id == _splitId) _splitId = wasInFront?.id;
    _splitCurrent = false;
    _activeTaskTabId = null;
    showInSidebar(entry.controller.app);
    registry.activate(entry.id);
    _tellTheRegistry();
    if (wasInFront is TaskTab && registry.active == entry) _notify();
  }

  /// What opening the pane beside shows: the conversation of the task whose
  /// change or file is in front, else the task used before the one in front.
  WorkbenchTab? get splitCandidate {
    final front = activeTab;
    if (front == null) return null;
    if (front is TaskTab) return registry.byId(front.taskId);
    TaskEntry? latest;
    for (final entry in registry.tasks) {
      if (entry.id == front.id) continue;
      if (latest == null || entry.lastUsed.isAfter(latest.lastUsed)) {
        latest = entry;
      }
    }
    return latest;
  }
}
''';

const _hubExcerpt = '''
export async function startHub(options = {}) {
  const debug = options.debug ?? envFlag("AGENT_SHELL_BRIDGE_DEBUG");
  const log = options.log ?? createLogger("agent-shell", debug);
  const host = options.host ?? envStr("AGENT_SHELL_BRIDGE_HOST", "127.0.0.1");
  const port = options.port ?? envInt("AGENT_SHELL_BRIDGE_PORT", DEFAULT_PORT);

  // The folders an agent's tasks run in, as far as the hub knows them.
  const catalogs = new Map();
  const files = fileRoutes({ rootsOf, log });

  async function handleHttp(url) {
    if (url.pathname === "/files" || url.pathname === "/file") {
      const entry = findEntry(url);
      if (!entry) {
        return { status: 404, body: { ok: false, error: "unknown agent" } };
      }
      return files(url, entry);
    }
    return null;
  }

  return { config: { host, port, authRequired: auth.enforce }, adapters, close };
}
''';

const _readmeExcerpt = '''
# Agent Shell

One workbench for every coding agent: ZCode, StepCode, MiniMax Code, Claude
Code and Codex, each as a mini app of its own.

## The workbench

- A tab per task, with its plan, its changes and its output around it
- Two side by side where the window is wide enough
- The files of the workspace, read-only, a click away
- A phone gets the same task as a bar above the conversation

## Install

Add the plugin of your agent, then open the bridge from the app.
''';

/// What the demo's files hold, by path; the rest are empty.
const _demoTexts = <String, String>{
  'README.md': _readmeExcerpt,
  'plugins/core/hub.mjs': _hubExcerpt,
  'client/lib/workbench/workbench_controller.dart': _controllerExcerpt,
};

String _askedOf(DemoTurn turn) => switch (turn) {
  DemoTurn.rich =>
    'Add a panel above the composer on phones: changes, output, subagents and '
        'the plan, with three snap points.',
  DemoTurn.waiting => 'StepCode takes about 30 seconds to start. Find out why.',
  DemoTurn.writing => 'Write the README section on the workbench layouts.',
};

/// The turns the demo has.
enum DemoTurn {
  /// Reads, plans, edits, delegates to subagents, tests, and is done.
  rich,

  /// Gets as far as a command that needs the user's OK, and waits there.
  waiting,

  /// Writes for as long as it is left to.
  writing,
}

List<_Line> _linesOf(DemoTurn turn) => switch (turn) {
  DemoTurn.rich => _rich,
  DemoTurn.waiting => _waiting,
  DemoTurn.writing => const [],
};

/// One thing a demo session says, after a pause of some milliseconds.
class _Line {
  const _Line(this.pause, this.event);
  final int pause;
  final AcpEvent event;
}

const _shellBefore = '''
    return Scaffold(body: conversation);
''';

const _shellAfter = '''
    return Scaffold(
      body: Column(
        children: [
          Expanded(child: conversation),
          _DockedPanel(height: _height, child: _pane),
          const TaskComposer(),
        ],
      ),
    );
''';

const _testBefore = '''
  testWidgets('the panel starts closed', (tester) async {
    await tester.pumpWidget(shell());
    expect(find.byType(ChangesPane), findsNothing);
  });
''';

const _testAfter = '''
  testWidgets('the panel snaps to half and to full', (tester) async {
    await tester.pumpWidget(shell());
    await tester.drag(
      find.byKey(const ValueKey('panel-handle')),
      const Offset(0, -420),
    );
    await tester.pumpAndSettle();
    expect(find.byType(ChangesPane), findsOneWidget);
  });

  testWidgets('the panel folds away with the keyboard', (tester) async {
    await tester.pumpWidget(shell());
    tester.view.viewInsets = const FakeViewPadding(bottom: 336);
    await tester.pump();
    expect(find.byType(ChangesPane), findsNothing);
  });
''';

const _review = {
  'description': 'Review the snap points',
  'prompt':
      'Check that closed, half and full are reached by a drag and by a '
      'fling on a 390 point wide screen.',
};

final _rich = <_Line>[
  _Line(
    900,
    const AcpThoughtChunk(
      'The composer is pinned at the bottom and the conversation takes the rest, so the panel has to dock between the two. Three snap points are enough: closed, half and full. The handle needs a 44 point strip to be reachable by a thumb.',
    ),
  ),
  _Line(
    1100,
    const AcpTextChunk(
      "I'll add the panel in four steps: the snap points, the drag handle, the four tabs, and a full-screen diff for a change.\n\n",
    ),
  ),
  _Line(
    1300,
    const AcpToolCall(
      toolCallId: 'read-1',
      title: 'Read $_shellPath',
      status: 'completed',
      kind: 'read',
    ),
  ),
  _Line(
    700,
    const AcpToolCall(
      toolCallId: 'read-2',
      title: 'Read client/lib/ui/app_widgets.dart',
      status: 'completed',
      kind: 'read',
    ),
  ),
  _Line(
    900,
    const AcpPlan([
      AcpPlanEntry(
        content: 'Add the snap points and the drag handle',
        status: 'completed',
        priority: 'high',
      ),
      AcpPlanEntry(
        content: 'Dock the panel above the composer',
        status: 'completed',
        priority: 'high',
      ),
      AcpPlanEntry(
        content: 'Show changes, output, subagents and the plan as tabs',
        status: 'inProgress',
        priority: 'medium',
      ),
      AcpPlanEntry(
        content: 'Fold the panel away when the keyboard shows',
        status: 'pending',
        priority: 'medium',
      ),
    ]),
  ),
  _Line(
    1200,
    const AcpToolCall(
      toolCallId: 'edit-1',
      title: 'Edit compact_workbench_shell.dart',
      status: 'completed',
      kind: 'edit',
      diffs: [
        AcpDiff(path: _shellPath, oldText: _shellBefore, newText: _shellAfter),
      ],
    ),
  ),
  _Line(
    900,
    const AcpToolCall(
      toolCallId: 'sub-1',
      title: 'Task',
      status: 'inProgress',
      kind: 'task',
      rawInput: _review,
    ),
  ),
  _Line(
    800,
    const AcpToolCall(
      toolCallId: 'edit-2',
      title: 'Edit workbench_shell_test.dart',
      status: 'completed',
      kind: 'edit',
      diffs: [
        AcpDiff(path: _testPath, oldText: _testBefore, newText: _testAfter),
      ],
    ),
  ),
  _Line(
    900,
    const AcpToolCall(
      toolCallId: 'bash-1',
      title: 'flutter test test/workbench_shell_test.dart',
      status: 'completed',
      kind: 'execute',
      texts: ['00:31 +249: All tests passed!'],
    ),
  ),
  _Line(
    800,
    const AcpToolCall(
      toolCallId: 'sub-1',
      title: 'Task',
      status: 'completed',
      kind: 'task',
      rawInput: _review,
      texts: [
        'Half covers half of the room above the composer and full leaves 88 points of it. A fling moves the panel by one step, a slow drag to whichever point is nearest.',
      ],
    ),
  ),
  _Line(
    700,
    const AcpToolCall(
      toolCallId: 'sub-2',
      title: 'Task',
      status: 'inProgress',
      kind: 'task',
      rawInput: {
        'description': 'Check the keyboard on small screens',
        'prompt': 'Open the panel, then the keyboard, on a 320 point wide screen, and report what is hidden.',
      },
    ),
  ),
  _Line(
    1200,
    const AcpTextChunk(
      'The panel is in. It snaps to closed, half and full; a fling moves it one step, and it folds away as soon as the keyboard shows.\n\n',
    ),
  ),
  _Line(
    1000,
    const AcpTextChunk(
      'One thing is left for the next turn: on a 320 point wide screen the last line of the conversation is hidden while the keyboard is up. A subagent is checking that now.',
    ),
  ),
  _Line(
    600,
    const AcpToolCall(
      toolCallId: 'sub-3',
      title: 'Task',
      status: 'failed',
      kind: 'task',
      rawInput: {
        'description': 'Count the taps on the handle',
        'prompt':
            'Measure how many taps reach the handle in the compact shell.',
      },
      texts: [
        'The counter never reached the handle: the tab strip above it took the taps.',
      ],
    ),
  ),
  _Line(
    600,
    const AcpTurnUsage(
      inputTokens: 48210,
      outputTokens: 1964,
      totalTokens: 50174,
      cachedReadTokens: 40960,
      thoughtTokens: 312,
    ),
  ),
  _Line(400, const AcpUsage(used: 50174, size: 200000)),
  _Line(500, const AcpTurnEnd()),
];

final _waiting = <_Line>[
  _Line(
    700,
    const AcpThoughtChunk(
      'StepCode connects to every MCP server before it answers the first prompt, and each server may take 30 seconds to come up. Some of the servers in the config point at things that are not installed.',
    ),
  ),
  _Line(
    1000,
    const AcpTextChunk(
      'The wait is for MCP servers, not for the model. I will list them and time each one.\n\n',
    ),
  ),
  _Line(
    900,
    const AcpToolCall(
      toolCallId: 'bash-w1',
      title: 'Read ~/.stepcode/config.toml',
      status: 'completed',
      kind: 'read',
      texts: [
        '13 servers are enabled. pencil points at /Applications/Pencil.app, which is not there; open-docs-docs asks gitmcp.io.',
      ],
    ),
  ),
  _Line(
    900,
    const AcpPermissionRequest(
      id: 'perm-demo',
      toolName: 'Bash',
      options: [
        AcpPermissionOption(
          id: 'allow_once',
          name: 'Allow once',
          kind: 'allow_once',
        ),
        AcpPermissionOption(
          id: 'allow_always',
          name: 'Allow for this task',
          kind: 'allow_always',
        ),
        AcpPermissionOption(
          id: 'reject_once',
          name: 'Reject',
          kind: 'reject_once',
        ),
      ],
    ),
  ),
];

/// What the waiting turn says once the user allowed the command.
final _allowed = <_Line>[
  _Line(
    600,
    const AcpToolCall(
      toolCallId: 'bash-w2',
      title: r'for server in $(step mcp list); do step mcp probe $server; done',
      status: 'completed',
      kind: 'execute',
      texts: [
        'pencil 30.0s (failed)',
        'bb-browser 30.0s (failed)',
        'open-docs-docs 30.0s (failed)',
        'playwright 1.8s',
        'steppage 0.9s',
      ],
    ),
  ),
  _Line(
    900,
    const AcpTextChunk(
      'Three servers never come up and each holds the start for its whole 30 second timeout. Disabling them and bounding the rest at 10 seconds should bring the start under 5 seconds.',
    ),
  ),
  _Line(500, const AcpTurnEnd()),
];

const _sentences = [
  'The workbench has two layouts, and they share one rule: ',
  'the shortest side of the window decides. ',
  'From 600 points up, in a window wider than it is tall, ',
  'the workbench is a desk: ',
  'a strip of agents, a sidebar of tasks, ',
  'and a tab for everything that is open. ',
  'Below that it is a phone: ',
  'one task in front, ',
  'and a panel that pulls up from above the composer. ',
  '\n\n',
];

/// A session that answers every prompt with a fixed turn, and talks to no
/// agent.
class DemoSession implements AgentSession {
  DemoSession(this.agent, this.sessionId);

  /// The agent the task belongs to, as its mini app is named.
  final String agent;

  @override
  String? sessionId;

  AcpSettings? _settings;

  final _events = StreamController<AcpEvent>.broadcast();
  var _closed = false;
  var _run = 0;
  Timer? _writing;

  @override
  Stream<AcpEvent> get events => _events.stream;

  @override
  bool get isConnected => !_closed;

  @override
  String get diagnostic => '';

  void _say(AcpEvent event) {
    if (!_closed) _events.add(event);
  }

  @override
  Future<void> sendPrompt(String text) async {
    final turn = _turnOf(sessionId!);
    if (turn == DemoTurn.writing) {
      _write();
    } else {
      unawaited(_perform(_linesOf(turn)));
    }
  }

  /// Says [lines] in turn, unless stopped along the way.
  Future<void> _perform(List<_Line> lines) async {
    final run = ++_run;
    for (final line in lines) {
      await Future<void>.delayed(Duration(milliseconds: line.pause));
      if (_closed || run != _run) return;
      _say(line.event);
    }
  }

  /// A few words at a time, until stopped.
  void _write() {
    var at = 0;
    _writing?.cancel();
    _writing = Timer.periodic(const Duration(milliseconds: 900), (timer) {
      if (_closed || at == _sentences.length) {
        timer.cancel();
        return;
      }
      _say(AcpTextChunk(_sentences[at]));
      at += 1;
    });
  }

  @override
  Future<void> cancel() async {
    // What was still to be said is dropped.
    _run += 1;
    _writing?.cancel();
    _say(const AcpTurnEnd());
  }

  @override
  Future<void> respondPermission(String requestId, String optionId) async {
    if (optionId.startsWith('allow')) unawaited(_perform(_allowed));
  }

  @override
  Future<void> cancelPermission(String requestId) async {}

  /// What StepCode offers; the demo's other agent says nothing, as one that
  /// has nothing to choose would not.
  @override
  AcpSettings? get settings =>
      agent == 'step' ? (_settings ??= _demoSettings()) : null;

  @override
  Future<void> setSetting(String id, String value) async {
    final setting = settings?[id];
    if (setting == null ||
        !setting.options.any((option) => option.value == value)) {
      throw AcpException(AppStrings.current.t('workbench.settingNotOffered'));
    }
    _settings = _settings!.withSetting(
      setting.copyWith(value: value, pending: false, changing: false),
    );
    _say(_settings!);
  }

  @override
  Future<void> dispose() {
    _closed = true;
    _run += 1;
    _writing?.cancel();
    return _events.close();
  }
}
