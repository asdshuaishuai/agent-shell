import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../l10n/app_strings.dart';
import '../l10n/locale_controller.dart';
import '../models/mini_app.dart';
import '../models/workspace_selection.dart';
import '../services/agent_settings_store.dart';
import '../services/agent_workspaces.dart';
import '../services/bridge_agents.dart';
import '../services/icon_resolver.dart';
import '../services/local_agents.dart';
import '../services/mini_app_store.dart';
import '../services/scan_payload.dart';
import 'add_dialogs.dart';
import 'scan_page.dart';
import '../ui/adaptive_input.dart';
import '../ui/adaptive_layout.dart';
import '../ui/app_background.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';
import '../ui/haptics.dart';
import '../widgets/connect_sheet.dart';
import '../widgets/connect_tile.dart';
import '../widgets/insecure_transport_dialog.dart';
import '../widgets/mini_app_card.dart';
import 'workspace_picker_sheet.dart' show showWorkspacePicker;
import '../workbench/recent_tasks.dart';
import '../workbench/workbench_page.dart';
import 'recent_tasks_section.dart';
import 'web_mini_app_page.dart';

/// Where the app starts: the tasks left open, and the agents and apps to
/// start of.
class HomePage extends StatefulWidget {
  const HomePage({super.key});

  /// What the page lists while it shows fixed data, or under test, in place
  /// of the agents and apps that were kept. The store lists them as they are
  /// and writes nothing. Null in normal use.
  static List<MiniApp>? debugApps;

  /// What was left open, in place of what was kept. The page disposes it, so
  /// a test gives a new one each time. Null in normal use.
  static RecentTasksStore? debugRecent;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with WidgetsBindingObserver {
  static const _maxCachedWebApps = 3;
  static const _previewConnectSheet = bool.fromEnvironment(
    'INITIAL_CONNECT_SHEET',
  );

  final MiniAppStore _store = MiniAppStore();

  /// The tasks the user had in front of them, once read.
  RecentTasksStore? _recent;

  /// What the user chose for each agent before, once read.
  AgentSettingsStore? _settings;

  final Set<String> _iconAttempts = {};
  final List<MiniApp> _openWebApps = [];
  String? _activeWebId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final fixed = HomePage.debugApps;
    if (fixed == null) {
      unawaited(_store.load().then((_) => _backfillIcons()));
    } else {
      // Fixed data has the icons it has.
      _store.adopt(fixed);
    }
    final fixedRecent = HomePage.debugRecent;
    if (fixedRecent == null) {
      unawaited(_readRecent());
    } else {
      _recent = fixedRecent;
    }
    if (_previewConnectSheet) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _showConnectSheet();
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _store.dispose();
    _recent?.dispose();
    super.dispose();
  }

  /// Reads the recent tasks and what was chosen for each agent, and keeps
  /// both for as long as the start page is up: the workbench puts its tasks
  /// down in the same store.
  Future<void> _readRecent() async {
    final store = await RecentTasksStore.load();
    final settings = await AgentSettingsStore.load();
    if (!mounted) {
      store.dispose();
      return;
    }
    setState(() {
      _recent = store;
      _settings = settings;
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The last visited URL is written on a short debounce; iOS may suspend
    // the process before it fires.
    if (state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      unawaited(_store.flush());
    }
  }

  /// Existing apps (added before icon parsing existed) get their site icon on
  /// the next launch. Tether apps wait until their proxy page loads.
  Future<void> _backfillIcons() async {
    for (final app in _store.apps) {
      if (!mounted) return;
      if (app.iconFile != null) continue;
      await _ensureIcon(app);
    }
  }

  Future<void> _open(MiniApp app) async {
    unawaited(Haptics.tap());
    unawaited(_ensureIcon(app));

    if (app.kind == MiniAppKind.web) {
      // Keep opened web apps mounted so returning to the home screen does not
      // reload the page or drop its live connection.
      setState(() {
        final index = _openWebApps.indexWhere((item) => item.id == app.id);
        if (index == -1) {
          _openWebApps.add(app);
          while (_openWebApps.length > _maxCachedWebApps) {
            // Prefer evicting a plain web app: a Tether mini app owns a live
            // proxy and dropping it silently would kill a remote session.
            final disposable = _openWebApps.indexWhere(
              (item) =>
                  item.id != app.id &&
                  item.web?.transport != WebTransportKind.tether,
            );
            _openWebApps.removeAt(disposable >= 0 ? disposable : 0);
          }
        } else {
          _openWebApps[index] = app;
        }
        _activeWebId = app.id;
      });
      return;
    }

    await _pushWorkbench(app);
  }

  /// Opens the workbench on [app], in [selection] when said where to start.
  Future<void> _pushWorkbench(
    MiniApp app, {
    WorkspaceSelection? selection,
  }) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => WorkbenchPage(
          app: app,
          // The workbench can start a task of any other agent it holds.
          agents: [
            for (final other in _store.apps)
              if (other.id != app.id &&
                  other.kind == MiniAppKind.acp &&
                  other.acp != null)
                other,
          ],
          initialSelection: selection,
          recentStore: _recent,
          settingsStore: _settings,
        ),
      ),
    );
  }

  /// Whether a task can be started of [app] at all.
  static bool _isAgent(MiniApp app) =>
      app.kind == MiniAppKind.acp && app.acp != null;

  /// The agent a recent task was started of.
  MiniApp? _agentOf(String agentId) =>
      _store.apps.where((app) => app.id == agentId).firstOrNull;

  /// Goes back into a task the user had in front of them.
  Future<void> _openRecent(RecentTask task) async {
    final app = _agentOf(task.agentId);
    if (app == null || app.kind != MiniAppKind.acp || app.acp == null) return;
    unawaited(Haptics.tap());
    unawaited(_ensureIcon(app));
    await _pushWorkbench(
      app,
      selection: task.cwd.isEmpty
          ? null
          : WorkspaceSelection(
              cwd: task.cwd,
              workspaceName: task.workspaceName,
              sessionId: task.sessionId,
              taskTitle: task.title,
            ),
    );
  }

  /// Starts a task of [app] in a workspace the user picks from the ones the
  /// agent remembers. With none to pick from, the workbench asks its own way.
  Future<void> _newTaskIn(MiniApp app) async {
    unawaited(Haptics.tap());
    final spec = app.acp;
    final bridge = spec == null
        ? null
        : BridgeAgent.forTransport(spec.transport);
    AgentWorkspaceIndex? index;
    if (spec != null && bridge != null) {
      try {
        index = await AgentWorkspaceClient.fetch(spec.target, agent: bridge.id);
      } on Object {
        // Out of reach: the workbench will say so when it tries to start.
        index = null;
      }
    }
    if (!mounted) return;
    final selection = index == null || index.workspaces.isEmpty
        ? null
        : await showWorkspacePicker(context, index: index);
    if (!mounted) return;
    // Backing out of the list of workspaces backs out of the whole thing.
    if (index != null && index.workspaces.isNotEmpty && selection == null) {
      return;
    }
    unawaited(_ensureIcon(app));
    await _pushWorkbench(app, selection: selection);
  }

  void _closeWeb() {
    if (!mounted || _activeWebId == null) return;
    setState(() => _activeWebId = null);
  }

  void _removeFromWebCache(String id) {
    if (!_openWebApps.any((app) => app.id == id)) return;
    setState(() {
      _openWebApps.removeWhere((app) => app.id == id);
      if (_activeWebId == id) _activeWebId = null;
    });
  }

  Future<void> _add(MiniApp? app) async {
    if (app == null || !mounted) return;
    unawaited(Haptics.success());
    await _store.add(app);
    unawaited(_ensureIcon(app));
    if (!mounted) return;
    await _open(app);
  }

  Future<void> _ensureIcon(MiniApp app) async {
    if (app.iconFile != null || !_iconAttempts.add(app.id)) return;
    final iconFile = await IconResolver.resolveForApp(app);
    if (iconFile == null || !mounted) return;
    await _store.updateIcon(app.id, iconFile);
  }

  Future<void> _scan() async {
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(AppStrings.current.t('home.scanUnsupportedTitle')),
          content: Text(AppStrings.current.t('home.scanUnsupportedBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppStrings.current.t('common.know')),
            ),
          ],
        ),
      );
      return;
    }
    final outcome = await Navigator.of(context)
        .push<ScanOutcome>(MaterialPageRoute(builder: (_) => const ScanPage()));
    if (!mounted || outcome == null) return;
    switch (outcome) {
      case ScanWeb(:final uri, :final name):
        await _confirmWeb(uri, name);
      case ScanTether(:final pairing, :final name):
        await _confirmTether(pairing, name);
      case ScanAcp(:final target, :final websocket, :final name):
        await _confirmAcp(target, websocket, name);
      case ScanUnknown(:final raw):
        await _showUnknown(raw);
    }
  }

  Future<void> _confirmWeb(Uri uri, String? name) async {
    if (!await confirmPlaintextTransport(context, uri.toString())) return;
    if (!mounted) return;
    final appName = _cleanName(name) ?? _defaultWebName(uri);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(AppStrings.current.t('home.addWebTitle')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(appName),
            const SizedBox(height: 8),
            SelectableText(
              uri.toString(),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppStrings.current.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppStrings.current.t('home.addAndOpen')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _add(
      MiniApp(
        id: _newId(),
        name: appName,
        kind: MiniAppKind.web,
        accentHex: '#4F46E5',
        web: WebSpec(transport: WebTransportKind.direct, url: uri.toString()),
      ),
    );
  }

  Future<void> _confirmTether(String pairing, String? name) async {
    final endpoint = pairing.split('#').first;
    final short = endpoint.length > 14 ? endpoint.substring(0, 14) : endpoint;
    final appName = _cleanName(name) ?? AppStrings.current.t('common.tether');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(AppStrings.current.t('home.addTetherTitle')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(appName),
            const SizedBox(height: 8),
            Text(
              AppStrings.current.t('home.host', args: {'id': short}),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 8),
            Text(
              pairing.contains('#')
                  ? AppStrings.current.t('home.tetherFirstHint')
                  : AppStrings.current.t('home.tetherPairedHint'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppStrings.current.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppStrings.current.t('home.pairAndOpen')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _add(
      MiniApp(
        id: _newId(),
        name: appName,
        kind: MiniAppKind.web,
        accentHex: '#0E7490',
        web: WebSpec(transport: WebTransportKind.tether, pairing: pairing),
      ),
    );
  }

  Future<void> _confirmAcp(String target, bool websocket, String? name) async {
    final uri = Uri.tryParse(target);
    final scheme = uri?.scheme.toLowerCase();
    final valid =
        uri != null &&
        uri.host.isNotEmpty &&
        (websocket
            ? (scheme == 'ws' || scheme == 'wss')
            : (scheme == 'http' || scheme == 'https'));
    if (!valid) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppStrings.current.t(
              websocket ? 'addAcp.invalid' : 'addWeb.urlInvalid',
            ),
          ),
        ),
      );
      return;
    }
    if (!await confirmPlaintextTransport(context, target)) return;
    if (!mounted) return;
    final fallback = uri.host.isNotEmpty ? uri.host : 'Agent';
    final appName = _cleanName(name) ?? fallback;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(AppStrings.current.t('home.addAcpAppTitle')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(appName),
            const SizedBox(height: 8),
            SelectableText(
              target,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppStrings.current.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppStrings.current.t('home.addAndOpen')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _add(
      MiniApp(
        id: _newId(),
        name: appName,
        kind: MiniAppKind.acp,
        accentHex: '#7C3AED',
        acp: AcpSpec(
          transport: websocket
              ? AcpTransportKind.websocket
              : AcpTransportKind.http,
          target: target,
        ),
      ),
    );
  }

  Future<void> _addLocalAcp() async {
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const Center(child: CircularProgressIndicator()),
    );
    LocalAgentsReport report;
    try {
      report = await LocalAgents.detect();
    } on Object catch (error) {
      if (!mounted) return;
      Navigator.of(context).pop();
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(AppStrings.current.t('home.noLocalAcpTitle')),
          content: Text(
            AppStrings.current.t('home.localAcpFailed', args: {'error': error}),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppStrings.current.t('common.know')),
            ),
          ],
        ),
      );
      return;
    }
    if (!mounted) return;
    Navigator.of(context).pop();

    final available = report.agents.where((agent) => agent.available).toList();
    if (available.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: Text(AppStrings.current.t('home.noLocalAcpTitle')),
          content: Text(AppStrings.current.t('home.noLocalAcpBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(AppStrings.current.t('common.know')),
            ),
          ],
        ),
      );
      return;
    }

    final selected = await showDialog<LocalAgent>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text(AppStrings.current.t('home.selectLocalAcp')),
        children: [
          for (final agent in available)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, agent),
              child: ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.terminal),
                title: Text(agent.name),
                subtitle: Text(_agentDescription(agent)),
              ),
            ),
        ],
      ),
    );
    if (selected == null || !mounted) return;

    MiniApp? existing;
    for (final app in _store.apps) {
      final spec = app.acp;
      if (app.kind == MiniAppKind.acp &&
          spec != null &&
          spec.transport == AcpTransportKind.local &&
          spec.target == selected.id) {
        existing = app;
        break;
      }
    }
    final app =
        existing ??
        MiniApp(
          id: 'local-${selected.id}',
          name: selected.name,
          kind: MiniAppKind.acp,
          accentHex: '#0F766E',
          acp: AcpSpec(transport: AcpTransportKind.local, target: selected.id),
        );
    if (existing == null) await _store.add(app);
    if (mounted) await _open(app);
  }

  Future<void> _showUnknown(String raw) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(AppStrings.current.t('home.unknownQrTitle')),
        content: SingleChildScrollView(
          child: SelectableText(
            raw,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(AppStrings.current.t('common.close')),
          ),
          FilledButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: raw));
              if (context.mounted) Navigator.pop(context);
            },
            child: Text(AppStrings.current.t('common.copy')),
          ),
        ],
      ),
    );
  }

  Future<void> _rename(MiniApp app) async {
    final s = AppStrings.current;
    final formKey = GlobalKey<FormState>();
    final controller = TextEditingController(text: app.name);

    String? build() {
      if (formKey.currentState?.validate() != true) return null;
      return controller.text.trim();
    }

    final name = await showAdaptiveForm<String>(
      context: context,
      title: s.t('common.rename'),
      submitLabel: s.t('common.save'),
      cancelLabel: s.t('common.cancel'),
      controllers: [controller],
      onSubmit: build,
      formBuilder: (routeContext) => Form(
        key: formKey,
        child: TextFormField(
          controller: controller,
          autofocus: true,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(labelText: s.t('home.name')),
          onFieldSubmitted: (_) {
            final value = build();
            if (value != null) Navigator.of(routeContext).pop(value);
          },
          validator: (value) => (value == null || value.trim().isEmpty)
              ? s.t('addWeb.nameRequired')
              : null,
        ),
      ),
    );
    if (name == null) return;
    unawaited(Haptics.success());
    await _store.rename(app.id, name);
  }

  Future<void> _delete(MiniApp app) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(AppStrings.current.t('home.removeTitle')),
        content: Text(
          AppStrings.current.t('home.removeBody', args: {'name': app.name}),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(AppStrings.current.t('common.cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(AppStrings.current.t('common.remove')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    unawaited(Haptics.warn());
    // Its tasks are the agent's to keep; only the ways back to them go.
    _recent?.forgetAgent(app.id);
    _settings?.forgetAgent(app.id);
    await _removeWithUndo(app);
  }

  /// Swipe-to-delete keeps the app in memory so the snackbar can put it back
  /// at its old position.
  Future<void> _removeWithUndo(MiniApp app) async {
    _removeFromWebCache(app.id);
    final index = _store.indexOf(app.id);
    await _store.remove(app.id);
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          AppStrings.current.t('home.removed', args: {'name': app.name}),
        ),
        action: SnackBarAction(
          label: AppStrings.current.t('common.undo'),
          onPressed: () => unawaited(_store.insertAt(index, app)),
        ),
      ),
    );
  }

  void _showLicenses() {
    showLicensePage(
      context: context,
      applicationName: 'Agent Shell',
      applicationVersion: '1.0.0',
      applicationLegalese:
          'AGPL-3.0-only · Third-party notices: '
          'https://github.com/asdshuaishuai/agent-shell/blob/main/THIRD_PARTY_NOTICES.md',
    );
  }

  Future<void> _showAppActions(MiniApp app) async {
    unawaited(Haptics.tap());
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: SingleChildScrollView(child: _MiniAppActionsSheet(app: app)),
      ),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'open':
        await _open(app);
      case 'newTask':
        await _newTaskIn(app);
      case 'rename':
        await _rename(app);
      case 'remove':
        await _delete(app);
    }
  }

  @override
  Widget build(BuildContext context) {
    final home = Scaffold(
      backgroundColor: Colors.transparent,
      body: AppBackground(
        child: SafeArea(
          child: AnimatedBuilder(
            animation: _store,
            builder: (context, _) {
              if (!_store.isLoaded) {
                return const Center(child: CircularProgressIndicator());
              }
              final apps = _store.apps;
              // HomePage is const, so the tree above this builder never
              // rebuilds on a language change. This lookup is what registers
              // the list as a dependent of the locale scope; the rows below
              // read the global AppStrings when the builder re-runs.
              LocaleScope.of(context);
              // Side by side where there is room: what to pick up again, and
              // what to start of.
              final wide = useWorkspaceSplit(MediaQuery.sizeOf(context));
              final recent = _recent;
              return Center(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: wide ? 1180 : 760),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(20, 6, 20, 28),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    children: [
                      _header(context),
                      const SizedBox(height: 28),
                      if (wide)
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _hero(context, apps.length),
                                  const SizedBox(height: 30),
                                  if (recent != null && apps.isNotEmpty)
                                    RecentTasksSection(
                                      store: recent,
                                      agentOf: _agentOf,
                                      onOpen: _openRecent,
                                    ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 44),
                            SizedBox(
                              width: 420,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: _agentsAndApps(apps),
                              ),
                            ),
                          ],
                        )
                      else ...[
                        _hero(context, apps.length),
                        const SizedBox(height: 30),
                        // With nothing to start a task of there is nothing to
                        // pick up either: the page says how to begin.
                        if (recent != null && apps.isNotEmpty) ...[
                          RecentTasksSection(
                            store: recent,
                            agentOf: _agentOf,
                            onOpen: _openRecent,
                          ),
                          const SizedBox(height: 30),
                        ],
                        ..._agentsAndApps(apps),
                      ],
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );

    final showHome = _activeWebId == null;
    return PopScope(
      canPop: showHome,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && !showHome) _closeWeb();
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          home,
          IndexedStack(
            index: showHome
                ? 0
                : _openWebApps.indexWhere((app) => app.id == _activeWebId) + 1,
            children: [
              const SizedBox.shrink(),
              for (final app in _openWebApps)
                WebMiniAppPage(
                  key: ValueKey('web-cache-${app.id}'),
                  app: app,
                  store: _store,
                  onClose: _closeWeb,
                ),
            ],
          ),
        ],
      ),
    );
  }

  /// The agents and the apps, as the start page lists them.
  List<Widget> _agentsAndApps(List<MiniApp> apps) => [
    SectionLabel(
      label: AppStrings.current.t('home.miniApps'),
      count: '${apps.length}',
    ),
    const SizedBox(height: 12),
    if (apps.isEmpty)
      _emptyCard(context)
    else
      for (final app in apps) _miniAppTile(app),
    const SizedBox(height: 6),
    _licenseButton(),
  ];

  Widget _header(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        const ShellMark(size: 38),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'AGENT SHELL',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.primary,
                  letterSpacing: 1.6,
                ),
              ),
              Text(
                AppStrings.current.t('home.tagline'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
            ],
          ),
        ),
        _LanguageButton(controller: LocaleScope.of(context)),
        const SizedBox(width: 8),
        Tooltip(
          message: AppStrings.current.t('common.add'),
          child: Material(
            color: theme.colorScheme.surface.withValues(alpha: 0.72),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: BorderSide(
                color: theme.colorScheme.outline.withValues(alpha: 0.7),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: _showConnectSheet,
              child: SizedBox(
                width: 44,
                height: 44,
                child: Icon(Icons.add, color: theme.colorScheme.onSurface),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _miniAppTile(MiniApp app) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Dismissible(
        key: ValueKey('mini-app-${app.id}'),
        direction: DismissDirection.endToStart,
        background: const _DeleteSwipeBackground(),
        confirmDismiss: (_) async {
          unawaited(Haptics.warn());
          return true;
        },
        onDismissed: (_) => unawaited(_removeWithUndo(app)),
        child: MiniAppCard(
          app: app,
          onTap: () => _open(app),
          onLongPress: () => _showAppActions(app),
          onRename: () => _rename(app),
          onDelete: () => _delete(app),
          onNewTask: _isAgent(app) ? () => _newTaskIn(app) : null,
        ),
      ),
    );
  }

  Widget _licenseButton() {
    return Align(
      alignment: Alignment.centerLeft,
      child: TextButton.icon(
        onPressed: _showLicenses,
        icon: const Icon(Icons.article_outlined, size: 18),
        label: Text(AppStrings.current.t('home.openSourceLicenses')),
      ),
    );
  }

  Widget _hero(BuildContext context, int count) {
    final theme = Theme.of(context);
    final title = count == 0
        ? AppStrings.current.t('home.heroEmpty')
        : AppStrings.current.t('home.heroFilled');
    final subtitle = count == 0
        ? AppStrings.current.t('home.subtitleEmpty')
        : AppStrings.current.t(
            count == 1 ? 'home.subtitleOne' : 'home.subtitleMany',
            args: {'count': count},
          );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.displaySmall),
        const SizedBox(height: 10),
        Text(
          subtitle,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurface.withValues(alpha: 0.62),
          ),
        ),
      ],
    );
  }

  Widget _emptyCard(BuildContext context) {
    final theme = Theme.of(context);
    return SurfaceCard(
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
      color: theme.colorScheme.primary.withValues(
        alpha: theme.brightness == Brightness.dark ? 0.12 : 0.055,
      ),
      borderColor: theme.colorScheme.primary.withValues(alpha: 0.22),
      child: Column(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                colors: [
                  AppColors.violet.withValues(alpha: 0.22),
                  AppColors.cyan.withValues(alpha: 0.16),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
              shape: BoxShape.circle,
              border: Border.all(
                color: theme.colorScheme.primary.withValues(alpha: 0.25),
              ),
            ),
            child: const Icon(
              Icons.smart_toy_outlined,
              size: 30,
              color: AppColors.violet,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            AppStrings.current.t('home.emptyTitle'),
            style: theme.textTheme.titleLarge,
          ),
          const SizedBox(height: 8),
          Text(
            AppStrings.current.t('home.emptyBody'),
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
          const SizedBox(height: 20),
          GradientButton(
            label: AppStrings.current.t('home.addAgent'),
            icon: Icons.add_rounded,
            onPressed: _showConnectSheet,
          ),
        ],
      ),
    );
  }

  Future<void> _addWeb() async {
    await _add(await showAddWebDialog(context, onScan: _scan));
  }

  Future<void> _addTether() async => _add(await showAddTetherDialog(context));

  Future<void> _addRemoteAcp() async => _add(await showAddAcpDialog(context));

  Future<void> _addZcode() async => _add(await showAddZCodeDialog(context));

  Future<void> _addZcodeChoice() async {
    final s = AppStrings.current;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                  child: Text(
                    s.t('home.chooseZcode'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                ConnectTile(
                  icon: Icons.public_rounded,
                  color: const Color(0xFF52525B),
                  title: s.t('home.zcodeWeb'),
                  subtitle: s.t('home.zcodeWebHint'),
                  onTap: () => Navigator.pop(context, 'web'),
                ),
                ConnectTile(
                  icon: Icons.terminal_rounded,
                  color: const Color(0xFF7C3AED),
                  title: s.t('home.zcodePlugin'),
                  subtitle: s.t('home.zcodePluginHint'),
                  onTap: () => Navigator.pop(context, 'plugin'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'web') {
      await _addZcode();
    } else if (choice == 'plugin') {
      await _add(await showAddBridgeAgentDialog(context, BridgeAgent.zcode));
    }
  }

  Future<void> _addDsh() async {
    final s = AppStrings.current;
    final canLocal = Platform.isMacOS || Platform.isLinux || Platform.isWindows;
    // The bridge plugin is the only way to reach this machine's dsh from
    // another device, so it decides whether there is anything to choose.
    final probe = await BridgeProbe.detect();
    final hasBridge = probe != null && probe.has(BridgeAgent.dsh);
    var localAvailable = false;
    if (canLocal) {
      try {
        final report = await LocalAgents.detect();
        localAvailable = report.byId('dsh')?.available == true;
      } on Object {
        localAvailable = false;
      }
    }
    if (!hasBridge && localAvailable) {
      await _openLocalDsh();
      return;
    }
    if (!mounted) return;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (context) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(context).height * 0.8,
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                  child: Text(
                    s.t('home.chooseDsh'),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (hasBridge)
                  ListTile(
                    leading: const Icon(Icons.lan_outlined),
                    title: Text(s.t('home.dshPlugin')),
                    subtitle: Text(s.t('home.dshPluginHint')),
                    onTap: () => Navigator.pop(context, 'plugin'),
                  ),
                if (localAvailable)
                  ListTile(
                    leading: const Icon(Icons.terminal_rounded),
                    title: Text(s.t('home.dshLocal')),
                    subtitle: Text(s.t('home.dshLocalHint')),
                    onTap: () => Navigator.pop(context, 'local'),
                  ),
                ListTile(
                  leading: const Icon(Icons.hub_outlined),
                  title: Text(s.t('home.dshTether')),
                  subtitle: Text(s.t('home.dshTetherHint')),
                  onTap: () => Navigator.pop(context, 'tether'),
                ),
                ListTile(
                  leading: const Icon(Icons.cloud_outlined),
                  title: Text(s.t('home.dshRemoteAcp')),
                  subtitle: Text(s.t('home.dshRemoteAcpHint')),
                  onTap: () => Navigator.pop(context, 'remote'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || choice == null) return;
    switch (choice) {
      case 'plugin':
        await _add(await showAddBridgeAgentDialog(context, BridgeAgent.dsh));
      case 'local':
        await _openLocalDsh();
      case 'tether':
        await _addTether();
      case 'remote':
        await _add(await showAddDshAcpDialog(context));
    }
  }

  Future<void> _openLocalDsh() async {
    MiniApp? existing;
    for (final app in _store.apps) {
      final spec = app.acp;
      if (app.kind == MiniAppKind.acp &&
          spec?.transport == AcpTransportKind.local &&
          spec?.target == 'dsh') {
        existing = app;
        break;
      }
    }
    final app =
        existing ??
        const MiniApp(
          id: 'local-dsh',
          name: 'dsh',
          kind: MiniAppKind.acp,
          accentHex: '#0F766E',
          acp: AcpSpec(transport: AcpTransportKind.local, target: 'dsh'),
        );
    if (existing == null) await _store.add(app);
    if (mounted) await _open(app);
  }

  Future<void> _showConnectSheet() async {
    final choice = await showConnectSheet(context);
    if (!mounted || choice == null) return;
    switch (choice) {
      case ConnectChoice.zcode:
        await _addZcodeChoice();
      case ConnectChoice.step:
        await _add(await showAddBridgeAgentDialog(context, BridgeAgent.step));
      case ConnectChoice.mcode:
        await _add(await showAddBridgeAgentDialog(context, BridgeAgent.mcode));
      case ConnectChoice.dsh:
        await _addDsh();
      case ConnectChoice.claude:
        await _add(await showAddBridgeAgentDialog(context, BridgeAgent.claude));
      case ConnectChoice.codex:
        await _add(await showAddBridgeAgentDialog(context, BridgeAgent.codex));
      case ConnectChoice.web:
        await _addWeb();
      case ConnectChoice.remoteAcp:
        await _addRemoteAcp();
      case ConnectChoice.localAcp:
        await _addLocalAcp();
    }
  }

  static String? _cleanName(String? value) {
    final trimmed = value?.trim();
    return trimmed == null || trimmed.isEmpty ? null : trimmed;
  }

  static String _agentDescription(LocalAgent agent) {
    final s = AppStrings.current;
    if (agent.id == 'dsh') {
      return agent.available
          ? s.t('local.dshDescription')
          : s.t('local.dshUnavailable');
    }
    if (agent.id == 'kimi') {
      return agent.available
          ? s.t('local.kimiDescription')
          : s.t('local.kimiUnavailable');
    }
    return agent.description;
  }

  static String _defaultWebName(Uri uri) {
    if (uri.host.isNotEmpty) return uri.host;
    return AppStrings.current.t('home.webDefaultName');
  }

  static String _newId() => DateTime.now().microsecondsSinceEpoch.toString();
}

/// Red panel revealed while a mini app card is swiped left.
class _DeleteSwipeBackground extends StatelessWidget {
  const _DeleteSwipeBackground();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 24),
      decoration: BoxDecoration(
        color: theme.colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.delete_outline_rounded,
            color: theme.colorScheme.onErrorContainer,
          ),
          const SizedBox(width: 8),
          Text(
            AppStrings.current.t('common.remove'),
            style: theme.textTheme.labelLarge?.copyWith(
              color: theme.colorScheme.onErrorContainer,
            ),
          ),
        ],
      ),
    );
  }
}

/// Long-press menu for a mini app: the mobile equivalent of hover actions.
class _MiniAppActionsSheet extends StatelessWidget {
  const _MiniAppActionsSheet({required this.app});

  final MiniApp app;

  bool get _isAgent => app.kind == MiniAppKind.acp && app.acp != null;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: AppAvatar(
              name: app.name,
              accent: app.accentHex,
              size: 44,
              iconPath: IconResolver.pathFor(app.iconFile),
            ),
            title: Text(
              app.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
            subtitle: Text(
              MiniAppCard.subtitle(app),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const Divider(height: 12),
          ListTile(
            leading: const Icon(Icons.open_in_new_rounded),
            title: Text(s.t('common.open')),
            onTap: () => Navigator.of(context).pop('open'),
          ),
          if (_isAgent)
            ListTile(
              leading: const Icon(Icons.add_comment_outlined),
              title: Text(s.t('home.newTaskIn')),
              onTap: () => Navigator.of(context).pop('newTask'),
            ),
          ListTile(
            leading: const Icon(Icons.drive_file_rename_outline_rounded),
            title: Text(s.t('common.rename')),
            onTap: () => Navigator.of(context).pop('rename'),
          ),
          ListTile(
            leading: Icon(
              Icons.delete_outline_rounded,
              color: theme.colorScheme.error,
            ),
            title: Text(
              s.t('common.remove'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
            onTap: () => Navigator.of(context).pop('remove'),
          ),
        ],
      ),
    );
  }
}

class _LanguageButton extends StatelessWidget {
  const _LanguageButton({required this.controller});

  final LocaleController controller;

  static String _key(Locale? locale) {
    if (locale == null) return 'system';
    if (locale.languageCode == 'zh') {
      return locale.scriptCode == 'Hant' ? 'zh_Hant' : 'zh';
    }
    return locale.languageCode;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final selected = _key(controller.locale);
    PopupMenuEntry<String> item(String key, String label) {
      return PopupMenuItem<String>(
        value: key,
        child: Row(
          children: [
            SizedBox(
              width: 22,
              child: selected == key
                  ? Icon(
                      Icons.check_rounded,
                      size: 17,
                      color: theme.colorScheme.primary,
                    )
                  : null,
            ),
            const SizedBox(width: 6),
            Text(label),
          ],
        ),
      );
    }

    return PopupMenuButton<String>(
      tooltip: AppStrings.current.t('common.language'),
      offset: const Offset(0, 50),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      onSelected: (value) => controller.setLocale(switch (value) {
        'system' => null,
        'zh' => const Locale('zh'),
        'zh_Hant' => const Locale.fromSubtags(
          languageCode: 'zh',
          scriptCode: 'Hant',
        ),
        _ => const Locale('en'),
      }),
      itemBuilder: (context) => [
        item('system', AppStrings.current.t('common.system')),
        item('zh', AppStrings.current.t('common.simplified')),
        item('zh_Hant', AppStrings.current.t('common.traditional')),
        item('en', AppStrings.current.t('common.english')),
      ],
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: theme.colorScheme.surface.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: theme.colorScheme.outline.withValues(alpha: 0.7),
          ),
        ),
        child: Icon(
          Icons.translate_rounded,
          size: 20,
          color: theme.colorScheme.onSurface,
        ),
      ),
    );
  }
}
