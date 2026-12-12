import 'dart:io';
import 'dart:ui' as ui;

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/l10n/locale_controller.dart';
import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/pages/home_page.dart';
import 'package:agent_shell_mvp/services/bridge_agents.dart';
import 'package:agent_shell_mvp/workbench/recent_tasks.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/workbench/demo/demo_workbench.dart';
import 'package:agent_shell_mvp/workbench/panes/files_pane.dart';
import 'package:agent_shell_mvp/workbench/panes/settings_pane.dart';
import 'package:agent_shell_mvp/workbench/shell/compact_workbench_shell.dart';
import 'package:agent_shell_mvp/workbench/shell/wide_workbench_shell.dart';
import 'package:agent_shell_mvp/workbench/views/file_change_view.dart';
import 'package:agent_shell_mvp/workbench/views/file_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Renders the workbench with the fixed data of the demo, to look the layouts
/// over where no screen can be reached: a phone's panel, its files, its
/// full-screen diff and its drawer, the settings of a task on a desk and on a
/// phone, a tablet held either way, and the start page. A desk is drawn here
/// too, in the type a test keeps.
///
/// It asserts nothing, and runs only when asked:
///
///     flutter test tool/demo_shots/demo_shots_test.dart
///
/// The pictures land in `/tmp/agent-shell-shots/tests`, with real type where
/// the machine has it (the Roboto of the Flutter SDK, Arial Unicode for
/// Chinese, Menlo for code); without those a test draws every glyph as a box.
/// The shadows are drawn as a device draws them too, blurred.
/// What a device draws around the app, its status bar and its home indicator,
/// is not in the pictures; only the padding it leaves is.
void main() {
  // The shadows a device draws, not the hard edge a test puts in their place.
  _ShotBinding();
  final out = Directory('/tmp/agent-shell-shots/tests');
  final shotKey = GlobalKey();

  setUpAll(() async {
    await _loadFonts();
    out.createSync(recursive: true);
  });

  /// Opens the demo in a window of [size] points, [scale] pixels to a point,
  /// with [padding] left to what the device draws around the app. With
  /// [withOverlays] the picture takes in what the app draws over the page.
  Future<void> open(
    WidgetTester tester,
    DemoOptions options,
    Size size, {
    double scale = 1,
    FakeViewPadding padding = const FakeViewPadding(),
    bool withOverlays = false,
  }) async {
    tester.view.physicalSize = size * scale;
    tester.view.devicePixelRatio = scale;
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    addTearDown(tester.view.reset);
    final app = MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      themeMode: options.themeMode,
      locale: options.locale,
      supportedLocales: const [
        Locale('en'),
        Locale('zh'),
        Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        AppStrings.current = AppStrings.of(context);
        return child!;
      },
      home: withOverlays
          ? DemoWorkbench(options: options)
          : RepaintBoundary(
              key: shotKey,
              child: DemoWorkbench(options: options),
            ),
    );
    await tester.pumpWidget(
      withOverlays ? RepaintBoundary(key: shotKey, child: app) : app,
    );
  }

  /// Brings the fixed data in. It arrives on timers, one after another, so
  /// the clock is moved a step at a time until the last of it has landed.
  Future<void> play(WidgetTester tester) async {
    for (var i = 0; i < 90; i++) {
      await tester.pump(const Duration(milliseconds: 250));
    }
    // A task behind is still writing: the clock goes on, nothing settles.
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// Lets an animation finish where nothing keeps animating.
  Future<void> rest(WidgetTester tester, [int frames = 6]) async {
    for (var i = 0; i < frames; i++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
  }

  Future<void> shoot(WidgetTester tester, String name, double scale) async {
    await tester.runAsync(() async {
      final boundary =
          shotKey.currentContext!.findRenderObject() as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: scale);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      await File('${out.path}/$name.png')
          .writeAsBytes(data!.buffer.asUint8List(), flush: true);
    });
  }

  /// A phone with the fixed data in it, ready for a gesture.
  Future<void> phone(
    WidgetTester tester, {
    DemoOptions options = const DemoOptions(),
    Size size = const Size(390, 844),
    bool withOverlays = false,
  }) async {
    await open(tester, options, size, scale: 2, withOverlays: withOverlays);
    await play(tester);
    expect(find.byType(CompactWorkbenchShell), findsOneWidget);
  }

  Finder tooltip(String key) => find.byTooltip(AppStrings.current.t(key));

  testWidgets('a desktop, 1440 by 900', (tester) async {
    await open(tester, const DemoOptions(), const Size(1440, 900));
    await play(tester);
    expect(find.byType(WideWorkbenchShell), findsOneWidget);
    await shoot(tester, 'desktop-1440-light-en', 1);
  });

  testWidgets('a desktop, dark, in Chinese', (tester) async {
    await open(
      tester,
      const DemoOptions(dark: true, locale: Locale('zh')),
      const Size(1440, 900),
    );
    await play(tester);
    await shoot(tester, 'desktop-1440-dark-zh', 1);
  });

  testWidgets('a wide desktop with a task beside the one in front', (
    tester,
  ) async {
    await open(
      tester,
      const DemoOptions(split: 'task'),
      const Size(1600, 1000),
    );
    await play(tester);
    await shoot(tester, 'desktop-split-1600-light-en', 1);
  });

  testWidgets(
    'a wide desktop with the files of the workspace, one of them beside',
    (tester) async {
      await open(
        tester,
        const DemoOptions(files: 'beside'),
        const Size(1600, 1000),
      );
      await play(tester);
      expect(find.byType(FileView), findsOneWidget);
      await shoot(tester, 'desktop-files-1600-light-en', 1);
    },
  );

  testWidgets('a desktop with the settings of the task in front', (
    tester,
  ) async {
    await open(tester, const DemoOptions(aux: 'model'), const Size(1440, 900));
    await play(tester);
    expect(find.byType(SettingsPane), findsOneWidget);
    await shoot(tester, 'desktop-settings-1440-light-en', 1);

    await open(
      tester,
      const DemoOptions(aux: 'model', dark: true, locale: Locale('zh')),
      const Size(1440, 900),
    );
    await play(tester);
    await shoot(tester, 'desktop-settings-1440-dark-zh', 1);
  });

  testWidgets('a small desk gets the settings as a dialog', (tester) async {
    await open(
      tester,
      const DemoOptions(),
      const Size(1100, 760),
      withOverlays: true,
    );
    await play(tester);
    await tester.tap(find.byKey(const ValueKey('composer-model-chip')));
    await rest(tester, 12);
    await shoot(tester, 'desktop-settings-1100-light-en', 1);
  });

  testWidgets('a tablet held upright', (tester) async {
    await open(
      tester,
      const DemoOptions(),
      const Size(820, 1180),
      padding: const FakeViewPadding(top: 24, bottom: 20),
    );
    await play(tester);
    expect(find.byType(CompactWorkbenchShell), findsOneWidget);
    await shoot(tester, 'tablet-portrait-light-en', 1);
  });

  testWidgets('a desktop at its smallest, 900 by 640', (tester) async {
    await open(
      tester,
      const DemoOptions(aux: 'closed', bottom: 'closed'),
      const Size(900, 640),
    );
    await play(tester);
    await shoot(tester, 'desktop-900-light-en', 1);
  });

  testWidgets('a tablet held sideways, with what the device draws around it', (
    tester,
  ) async {
    await open(
      tester,
      const DemoOptions(),
      const Size(1180, 820),
      padding: const FakeViewPadding(top: 24, bottom: 20),
    );
    await play(tester);
    expect(find.byType(WideWorkbenchShell), findsOneWidget);
    await shoot(tester, 'tablet-landscape-light-en', 1);
  });

  testWidgets('a phone in its conversation', (tester) async {
    await phone(tester);
    await shoot(tester, 'phone-talk-light-en', 2);
  });

  testWidgets('a phone with the panel at each of its heights', (tester) async {
    await phone(tester);
    await tester.tap(tooltip('workspace.changes'));
    await rest(tester);
    await shoot(tester, 'phone-panel-half-light-en', 2);

    await tester.tap(tooltip('workbench.collapsePanel'));
    await rest(tester);
    await shoot(tester, 'phone-panel-full-light-en', 2);

    await tester.tap(tooltip('subagent.list'));
    await rest(tester);
    await shoot(tester, 'phone-panel-subagents-light-en', 2);

    await tester.tap(tooltip('workbench.output'));
    await rest(tester);
    await shoot(tester, 'phone-panel-output-light-en', 2);
  });

  testWidgets('a phone showing a change over everything but the composer', (
    tester,
  ) async {
    await phone(tester);
    await tester.tap(tooltip('workspace.changes'));
    await rest(tester);
    await tester.tap(tooltip('workbench.openDiff'));
    await rest(tester);
    expect(find.byType(FileDiffView), findsOneWidget);
    await shoot(tester, 'phone-diff-light-en', 2);
  });

  testWidgets('a phone with the settings of its task, over the conversation', (
    tester,
  ) async {
    await phone(tester, withOverlays: true);
    await tester.tap(find.byKey(const ValueKey('composer-model-chip')));
    await rest(tester, 12);
    await shoot(tester, 'phone-settings-light-en', 2);
  });

  testWidgets('a phone with the files of the workspace, and one of them', (
    tester,
  ) async {
    await phone(tester);
    await tester.tap(tooltip('workbench.files'));
    await rest(tester);
    // The whole way up: the tree needs the room.
    await tester.tap(tooltip('workbench.collapsePanel'));
    await rest(tester);
    await shoot(tester, 'phone-files-light-en', 2);

    Finder inTree(String text) =>
        find.descendant(of: find.byType(FilesPane), matching: find.text(text));
    for (final folder in const ['client', 'lib', 'workbench']) {
      await tester.tap(inTree(folder));
      await rest(tester);
    }
    await tester.tap(inTree('workbench_controller.dart'));
    await rest(tester, 12);
    expect(find.byType(FileView), findsOneWidget);
    await shoot(tester, 'phone-file-light-en', 2);
  });

  testWidgets('a phone with its drawer open', (tester) async {
    await phone(tester);
    await tester.tap(tooltip('workbench.menu'));
    await rest(tester, 10);
    await shoot(tester, 'phone-drawer-light-en', 2);
  });

  testWidgets('a phone, dark, in Chinese', (tester) async {
    await phone(
      tester,
      options: const DemoOptions(dark: true, locale: Locale('zh')),
    );
    await tester.tap(tooltip('workspace.plan'));
    await rest(tester);
    await shoot(tester, 'phone-panel-plan-dark-zh', 2);
  });

  testWidgets('a small phone, 320 by 568', (tester) async {
    await phone(tester, size: const Size(320, 568));
    await shoot(tester, 'phone-small-talk-light-en', 2);
    await tester.tap(tooltip('workspace.changes'));
    await rest(tester);
    await shoot(tester, 'phone-small-panel-light-en', 2);
  });

  // -- The start page --------------------------------------------------------

  /// The start page as someone who has been at work sees it: three agents,
  /// a web app, and three tasks left open. The page takes them as fixed
  /// data, so nothing is read from what this machine kept.
  Future<void> startPage(
    WidgetTester tester, {
    required Size size,
    Brightness brightness = Brightness.light,
    Locale? locale,
    double scale = 1,
    bool firstRun = false,
  }) async {
    tester.view.physicalSize = size * scale;
    tester.view.devicePixelRatio = scale;
    addTearDown(tester.view.reset);
    // As the device the size is of would draw it: with a pointer, or a finger.
    debugDefaultTargetPlatformOverride = scale == 1
        ? TargetPlatform.macOS
        : TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    MiniApp agent(BridgeAgent of) => MiniApp(
      id: of.id,
      name: of.defaultName,
      kind: MiniAppKind.acp,
      accentHex: of.accentHex,
      acp: AcpSpec(
        transport: of.transport,
        target: 'ws://127.0.0.1:8799${of.path}',
      ),
    );
    const docs = MiniApp(
      id: 'docs',
      name: 'Agent Shell docs',
      kind: MiniAppKind.web,
      accentHex: '#4F46E5',
      web: WebSpec(
        transport: WebTransportKind.direct,
        url: 'https://asdshuaishuai.github.io/agent-shell/',
      ),
    );
    final now = DateTime.now();
    const left = [
      ('step', 'StepCode', 'agent-shell', 'Add a panel above the composer', 12),
      (
        'claude',
        'Claude Code',
        'agent-shell',
        'Review how the bridge token is kept',
        190,
      ),
      ('mcode', 'MiniMax Code', 'deeporca', 'Fix the mobile nav overlap', 1560),
    ];
    HomePage.debugApps = firstRun
        ? const []
        : [
            for (final of in [
              BridgeAgent.step,
              BridgeAgent.mcode,
              BridgeAgent.claude,
            ])
              agent(of),
            docs,
          ];
    HomePage.debugRecent = RecentTasksStore.inMemory([
      if (!firstRun)
        for (final (index, (id, name, folder, title, minutes)) in left.indexed)
          RecentTask(
            agentId: id,
            agentName: name,
            cwd: '/Users/dev/$folder',
            workspaceName: folder,
            sessionId: 's-${index + 1}',
            title: title,
            lastUsed: now.subtract(Duration(minutes: minutes)),
          ),
    ]);

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: _theme(Brightness.light),
        darkTheme: _theme(Brightness.dark),
        themeMode: brightness == Brightness.dark
            ? ThemeMode.dark
            : ThemeMode.light,
        locale: locale,
        supportedLocales: const [
          Locale('en'),
          Locale('zh'),
          Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
        ],
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        builder: (context, child) {
          AppStrings.current = AppStrings.of(context);
          return child!;
        },
        home: RepaintBoundary(
          key: shotKey,
          child: LocaleScope(
            controller: LocaleController(),
            child: const HomePage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // The icons of the agents are decoded off the clock a test keeps.
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 500)),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the start page, 1440 by 900', (tester) async {
    await startPage(tester, size: const Size(1440, 900));
    await shoot(tester, 'start-1440-light-en', 1);
  });

  testWidgets('the start page, 1180 by 800', (tester) async {
    await startPage(tester, size: const Size(1180, 800));
    await shoot(tester, 'start-1180-light-en', 1);
  });

  testWidgets('the start page at its smallest, 900 by 640', (tester) async {
    await startPage(tester, size: const Size(900, 640));
    await shoot(tester, 'start-900-light-en', 1);
  });

  testWidgets('the start page on a phone', (tester) async {
    await startPage(tester, size: const Size(390, 844), scale: 2);
    await shoot(tester, 'start-phone-light-en', 2);
  });

  testWidgets('the start page in the dark, in Chinese', (tester) async {
    await startPage(
      tester,
      size: const Size(1440, 900),
      brightness: Brightness.dark,
      locale: const Locale('zh'),
    );
    await shoot(tester, 'start-1440-dark-zh', 1);
  });

  testWidgets('the start page before anything was added', (tester) async {
    await startPage(tester, size: const Size(1440, 900), firstRun: true);
    await shoot(tester, 'start-first-run-1440-light-en', 1);
  });
}

/// The binding of a test, with the shadows a device draws. A test leaves the
/// shadows out and draws a hard edge where each would be, which makes a
/// picture say of a floating button that it has a dark ring.
class _ShotBinding extends AutomatedTestWidgetsFlutterBinding {
  @override
  bool get disableShadows => false;
}

ThemeData _theme(Brightness brightness) {
  // What the theme leaves open is drawn in Roboto by a phone, and in Roboto
  // it is drawn here; Chinese falls back to Arial Unicode.
  final theme = buildAppTheme(brightness);
  const fallback = ['ShotCJK'];
  return theme.copyWith(
    textTheme: theme.textTheme.apply(
      fontFamily: 'Roboto',
      fontFamilyFallback: fallback,
    ),
    primaryTextTheme: theme.primaryTextTheme.apply(
      fontFamily: 'Roboto',
      fontFamilyFallback: fallback,
    ),
    // A button names the system font of a desktop outright, past what the
    // theme says, and that font is Roboto here: it is said so, with where
    // its Chinese is.
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        textStyle: const TextStyle(
          fontFamily: '.AppleSystemUIFont',
          fontFamilyFallback: fallback,
        ),
      ),
    ),
  );
}

/// Real type for the pictures, from wherever the machine keeps it: the
/// Roboto and the icons of the Flutter SDK, Arial Unicode for Chinese on a
/// Mac, Menlo for code. Each is left out when it is not there.
Future<void> _loadFonts() async {
  Future<ByteData> bytes(String path) async =>
      ByteData.sublistView(File(path).readAsBytesSync());

  Future<void> load(String family, List<String> paths) async {
    final loader = FontLoader(family);
    for (final path in paths) {
      if (File(path).existsSync()) loader.addFont(bytes(path));
    }
    await loader.load();
  }

  final sdk = Platform.environment['FLUTTER_ROOT'];
  if (sdk != null) {
    final dir = '$sdk/bin/cache/artifacts/material_fonts';
    final roboto = [
      for (final name in const [
        'Roboto-Regular.ttf',
        'Roboto-Medium.ttf',
        'Roboto-Bold.ttf',
      ])
        '$dir/$name',
    ];
    // A desktop names the system font for what it draws itself, buttons
    // first of all: Roboto stands in for it as it does for a phone.
    for (final family in ['Roboto', '.AppleSystemUIFont']) {
      await load(family, roboto);
    }
    await load('MaterialIcons', ['$dir/MaterialIcons-Regular.otf']);
  }
  await load('ShotCJK', const [
    '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
  ]);
  await load('monospace', const ['/System/Library/Fonts/Menlo.ttc']);
}
