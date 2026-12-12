import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/agent_models.dart';
import 'package:agent_shell_mvp/services/agent_workspaces.dart';
import 'package:agent_shell_mvp/services/bridge_credentials.dart';
import 'package:agent_shell_mvp/services/secure_store.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/workbench/workbench_actions.dart';
import 'package:agent_shell_mvp/workbench/layout_store.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// StepCode as a mini app, pointed at a bridge that is never there: the
/// catalog read fails at once, and the task starts without a workspace.
MiniApp stepApp() => const MiniApp(
  id: 'step',
  name: 'StepCode',
  kind: MiniAppKind.acp,
  accentHex: '#7C3AED',
  acp: AcpSpec(
    transport: AcpTransportKind.step,
    target: 'ws://127.0.0.1:8799/step',
  ),
);

/// What every workbench test needs: English strings, a place for secrets,
/// and no token file of the machine running it.
void prepareWorkbenchTest() {
  AppStrings.current = AppStrings.forLocale(const Locale('en'));
  secureStoreForTesting = MemorySecureStore();
  BridgeCredentials.debugTokenFile = '/nonexistent/bridge-token';
  WorkbenchPage.debugLayoutStore = LayoutStore.inMemory();
}

/// The page's part, doing nothing: for tests of what calls it.
WorkbenchActions quietActions() => WorkbenchActions(
  newTask: (_) async {},
  pickWorkspace: (_) async {},
  select: (_, _) async {},
  openTask: (_) {},
  closeTask: (_) async {},
  retry: (_) async {},
  updateToken: (_) async {},
  showSubagent: (_, _) {},
  showAllSubagents: (_) {},
  showUsage: () {},
  showSettings: (_) {},
  showPalette: () {},
  showWaiting: () {},
  goHome: () {},
);

void endWorkbenchTest() {
  AgentModelClient.debugFetch = null;
  secureStoreForTesting = null;
  BridgeCredentials.debugTokenFile = null;
  WorkbenchPage.debugSessionFactory = null;
  WorkbenchPage.debugLayoutStore = null;
  AgentWorkspaceClient.debugFetch = null;
}

/// Opens the workbench for [app] in a window of [size]. What stands in for
/// the agent is the test's: set [WorkbenchPage.debugSessionFactory] first.
Future<void> openWorkbench(
  WidgetTester tester, {
  required MiniApp app,
  Size? size,
  Brightness brightness = Brightness.light,
  List<MiniApp> agents = const [],
  double textScale = 1,
  Widget? home,
}) async {
  if (size != null) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }
  final child = home ?? WorkbenchPage(app: app, agents: agents);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(brightness),
      builder: textScale == 1
          ? null
          : (context, widget) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: widget!,
            ),
      home: child,
    ),
  );
}
