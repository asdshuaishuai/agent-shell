import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'l10n/app_strings.dart';
import 'l10n/locale_controller.dart';
import 'models/mini_app.dart';
import 'pages/home_page.dart';
import 'services/icon_resolver.dart';
import 'services/live_activity_service.dart';
import 'ui/app_theme.dart';
import 'workbench/demo/demo_workbench.dart';
import 'workbench/workbench_page.dart';

const _initialAcp = String.fromEnvironment('INITIAL_ACP');
const _initialAcpSilent = bool.fromEnvironment('INITIAL_ACP_SILENT');
const _initialStep = String.fromEnvironment('INITIAL_STEP');
const _initialPrompt = String.fromEnvironment('INITIAL_PROMPT');
const _initialBridge = String.fromEnvironment('INITIAL_BRIDGE');
const _initialBridgeAgent = String.fromEnvironment(
  'INITIAL_BRIDGE_AGENT',
  defaultValue: 'zcode',
);
const _captureScreenshot = bool.fromEnvironment('CAPTURE_SCREENSHOT');
const _captureDelaySeconds = int.fromEnvironment(
  'CAPTURE_DELAY_SECONDS',
  defaultValue: 9,
);
final _screenshotKey = GlobalKey();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final localeController = LocaleController();
  await localeController.load();
  await IconResolver.init();
  runApp(
    RepaintBoundary(
      key: _screenshotKey,
      child: AgentShellApp(
        localeController: localeController,
        demo: demoWorkbench
            ? DemoOptions.fromEnvironment(Platform.environment)
            : null,
      ),
    ),
  );
  // Clear any approval Live Activity left over from a previous launch. This
  // runs after the first frame so the native plugin channel is attached.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(LiveActivityService.clearApproval());
  });
  if (_captureScreenshot) {
    // Dev-only: render the app to a PNG without macOS screen-recording
    // permission. Used by the desktop workspace-layout check.
    unawaited(
      Future<void>.delayed(Duration(seconds: _captureDelaySeconds), () async {
        final boundary =
            _screenshotKey.currentContext?.findRenderObject()
                as RenderRepaintBoundary?;
        if (boundary == null) return;
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        if (data == null) return;
        await File('/tmp/agent_shell_desktop.png')
            .writeAsBytes(data.buffer.asUint8List());
      }),
    );
  }
}

class AgentShellApp extends StatelessWidget {
  const AgentShellApp({super.key, required this.localeController, this.demo});

  final LocaleController localeController;

  /// Set when the workbench starts with fixed data in it, see [DemoWorkbench].
  final DemoOptions? demo;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: localeController,
      builder: (context, _) => MaterialApp(
        title: 'Agent Shell',
        debugShowCheckedModeBanner: false,
        theme: buildAppTheme(Brightness.light),
        darkTheme: buildAppTheme(Brightness.dark),
        themeMode: demo?.themeMode ?? ThemeMode.system,
        locale: demo?.locale ?? localeController.locale,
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
        localeResolutionCallback: (locale, supported) {
          if (locale == null) return supported.first;
          for (final candidate in supported) {
            if (candidate.languageCode == locale.languageCode) {
              if (locale.languageCode != 'zh') return candidate;
              final traditional =
                  locale.scriptCode == 'Hant' ||
                  locale.countryCode == 'TW' ||
                  locale.countryCode == 'HK' ||
                  locale.countryCode == 'MO';
              if (traditional == (candidate.scriptCode == 'Hant')) {
                return candidate;
              }
            }
          }
          return supported.first;
        },
        builder: (context, child) {
          AppStrings.current = AppStrings.of(context);
          return LocaleScope(
            controller: localeController,
            child: child ?? const SizedBox.shrink(),
          );
        },
        home: demo != null
            ? DemoWorkbench(options: demo!)
            : _initialBridge.isNotEmpty
            ? WorkbenchPage(
                app: MiniApp(
                  id: 'initial-bridge',
                  name: switch (_initialBridgeAgent) {
                    'step' => 'StepCode',
                    'mcode' => 'MiniMax Code',
                    'dsh' => 'DeepSeek Harness',
                    'claude' => 'Claude Code',
                    'codex' => 'Codex',
                    _ => 'ZCode',
                  },
                  kind: MiniAppKind.acp,
                  accentHex: '#52525B',
                  acp: AcpSpec(
                    transport: switch (_initialBridgeAgent) {
                      'step' => AcpTransportKind.step,
                      'mcode' => AcpTransportKind.mcode,
                      'dsh' => AcpTransportKind.dsh,
                      'claude' => AcpTransportKind.claude,
                      'codex' => AcpTransportKind.codex,
                      _ => AcpTransportKind.zcode,
                    },
                    target: _initialBridge,
                  ),
                ),
                initialPrompt: _initialPrompt.isEmpty ? null : _initialPrompt,
              )
            : _initialStep.isNotEmpty
            ? WorkbenchPage(
                app: MiniApp(
                  id: 'initial-step',
                  name: 'StepCode',
                  kind: MiniAppKind.acp,
                  accentHex: '#D97706',
                  acp: AcpSpec(
                    transport: AcpTransportKind.step,
                    target: _initialStep,
                  ),
                ),
                initialPrompt: _initialPrompt.isEmpty ? null : _initialPrompt,
              )
            : _initialAcp.isEmpty
            ? const HomePage()
            : Builder(
                builder: (context) {
                  final strings = AppStrings.of(context);
                  return WorkbenchPage(
                    app: MiniApp(
                      id: 'initial-acp',
                      name: strings.t('acp.demoName'),
                      kind: MiniAppKind.acp,
                      accentHex: '#7C3AED',
                      acp: AcpSpec(
                        transport: AcpTransportKind.websocket,
                        target: _initialAcp,
                      ),
                    ),
                    initialPrompt: _initialAcpSilent
                        ? null
                        : strings.t('acp.demoPrompt'),
                  );
                },
              ),
      ),
    );
  }
}
