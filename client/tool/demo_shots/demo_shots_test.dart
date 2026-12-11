import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/ui/app_theme.dart';
import 'package:agent_shell_mvp/workbench/demo/demo_workbench.dart';
import 'package:agent_shell_mvp/workbench/shell/compact_workbench_shell.dart';
import 'package:agent_shell_mvp/workbench/shell/wide_workbench_shell.dart';
import 'package:agent_shell_mvp/workbench/views/file_change_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';

/// Renders the workbench with the fixed data of the demo, to look the layouts
/// over where no screen can be reached: a phone's panel, its full-screen
/// diff and its drawer, and a tablet held sideways.
///
/// It asserts nothing, and runs only when asked:
///
///     flutter test tool/demo_shots/demo_shots_test.dart
///
/// The pictures land in `/tmp/agent-shell-shots/tests`, with real type where
/// the machine has it (the Roboto of the Flutter SDK, Arial Unicode for
/// Chinese, Menlo for code); without those a test draws every glyph as a box.
/// What a device draws around the app, its status bar and its home indicator,
/// is not in the pictures; only the padding it leaves is.
void main() {
  final out = Directory('/tmp/agent-shell-shots/tests');
  final shotKey = GlobalKey();

  setUpAll(() async {
    await _loadFonts();
    out.createSync(recursive: true);
  });

  /// Opens the demo in a window of [size] points, [scale] pixels to a point,
  /// with [padding] left to what the device draws around the app.
  Future<void> open(
    WidgetTester tester,
    DemoOptions options,
    Size size, {
    double scale = 1,
    FakeViewPadding padding = const FakeViewPadding(),
  }) async {
    tester.view.physicalSize = size * scale;
    tester.view.devicePixelRatio = scale;
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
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
        home: RepaintBoundary(
          key: shotKey,
          child: DemoWorkbench(options: options),
        ),
      ),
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
  }) async {
    await open(tester, options, size, scale: 2);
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
    await load('Roboto', [
      for (final name in const [
        'Roboto-Regular.ttf',
        'Roboto-Medium.ttf',
        'Roboto-Bold.ttf',
      ])
        '$dir/$name',
    ]);
    await load('MaterialIcons', ['$dir/MaterialIcons-Regular.otf']);
  }
  await load('ShotCJK', const [
    '/System/Library/Fonts/Supplemental/Arial Unicode.ttf',
  ]);
  await load('monospace', const ['/System/Library/Fonts/Menlo.ttc']);
}
