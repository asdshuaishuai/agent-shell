import 'dart:async';

import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/services/agent_models.dart';
import 'package:agent_shell_mvp/workbench/chrome/commands.dart';
import 'package:agent_shell_mvp/workbench/chrome/status_bar.dart';
import 'package:agent_shell_mvp/workbench/task_registry.dart';
import 'package:agent_shell_mvp/workbench/views/task_settings_view.dart';
import 'package:agent_shell_mvp/workbench/workbench_controller.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// A desk, with the bar beside the conversation.
const desk = Size(1440, 900);

/// A desk too narrow for that bar: the settings open on their own.
const smallDesk = Size(1100, 760);

/// A phone.
const phone = Size(390, 844);

final chip = find.byKey(const ValueKey('composer-model-chip'));
final thinkingChip = find.byKey(const ValueKey('composer-thinking-chip'));
final approvalChip = find.byKey(const ValueKey('composer-permission-chip'));
final view = find.byType(TaskSettingsView);
Finder rowOf(String model) => find.byKey(ValueKey('settings-model-$model'));
Finder choice(String id, String value) =>
    find.byKey(ValueKey('settings-$id-$value'));

/// A setting with the choices [values], [value] being the one in effect.
AcpSetting settingOf(
  String id,
  List<String> values, {
  String? value,
  bool pending = false,
  Map<String, String> names = const {},
  Map<String, String> notes = const {},
}) => AcpSetting(
  id: id,
  name: id,
  value: value ?? values.first,
  pending: pending,
  options: [
    for (final option in values)
      AcpSettingOption(
        value: option,
        name: names[option] ?? option,
        description: notes[option],
      ),
  ],
);

/// The two models of the tests, as StepCode names them.
const xing = 'teleai/xing';
const llama = 'local/llama';

/// What an agent that has a say in everything offers.
AcpSettings fullSettings({bool pending = false}) => AcpSettings([
  settingOf(
    AcpSettingIds.model,
    [xing, llama],
    names: const {xing: 'Xing 4.1 Preview', llama: 'Llama 3.1'},
    pending: pending,
  ),
  settingOf(AcpSettingIds.thinking, ['default', 'low', 'high']),
  settingOf(AcpSettingIds.permission, [
    'default',
    'acceptEdits',
    'plan',
    'bypassPermissions',
    'dontAsk',
  ]),
  settingOf('effort', ['low', 'high'], names: const {'low': 'Low'}),
]);

/// A session that has not answered a change until the test lets it.
class HoldingSession extends FakeAgentSession {
  final gate = Completer<void>();

  /// The changes asked for so far.
  var asked = 0;

  @override
  Future<void> setSetting(String id, String value) {
    asked += 1;
    return gate.future.then((_) => super.setSetting(id, value));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Says [key] in the language of the tests, as the interface does.
  String t(String key) => AppStrings.current.t(key);

  setUp(() {
    prepareWorkbenchTest();
    // No bridge to ask in a test: an agent's models have no endpoint until
    // a test says whose they are.
    AgentModelClient.debugFetch = (target, {required agent}) async => null;
  });
  tearDown(endWorkbenchTest);

  /// Opens the workbench on a task of [session].
  Future<void> open(
    WidgetTester tester,
    FakeAgentSession session, {
    Size size = desk,
  }) async {
    WorkbenchPage.debugSessionFactory = (app, target) async => session;
    await openWorkbench(tester, app: stepApp(), size: size);
    await tester.pumpAndSettle();
  }

  /// Lets what a tap set in motion reach the task and come back.
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.pump();
    }
  }

  group('on a desk', () {
    testWidgets('the composer says which model is in effect', (tester) async {
      await open(tester, FakeAgentSession()..settings = fullSettings());

      expect(chip, findsOneWidget);
      expect(
        find.descendant(of: chip, matching: find.text('Xing 4.1 Preview')),
        findsOneWidget,
      );
      // With room to spare, how hard it thinks and what it asks about too.
      expect(thinkingChip, findsOneWidget);
      expect(approvalChip, findsOneWidget);
      expect(
        find.descendant(of: thinkingChip, matching: find.text('Default')),
        findsOneWidget,
      );
      expect(
        find.descendant(of: approvalChip, matching: find.text('Ask each time')),
        findsOneWidget,
      );
    });

    testWidgets('the status bar names the model, between where and who', (
      tester,
    ) async {
      await open(tester, FakeAgentSession()..settings = fullSettings());

      final bar = find.byType(WorkbenchStatusBar);
      expect(
        find.descendant(of: bar, matching: find.text('Xing 4.1 Preview')),
        findsOneWidget,
      );
      // Where the task works, the model, then the agent.
      final where = tester.getCenter(
        find.descendant(of: bar, matching: find.text('127.0.0.1:8799')),
      );
      final model = tester.getCenter(
        find.descendant(of: bar, matching: find.text('Xing 4.1 Preview')),
      );
      final agent = tester.getCenter(
        find.descendant(of: bar, matching: find.text('StepCode')),
      );
      expect(where.dx, lessThan(model.dx));
      expect(model.dx, lessThan(agent.dx));
    });

    testWidgets('the chip opens the settings beside the conversation', (
      tester,
    ) async {
      final session = FakeAgentSession()..settings = fullSettings();
      await open(tester, session);

      await tester.tap(chip);
      await tester.pumpAndSettle();

      expect(view, findsOneWidget);
      // How it is connected, and to where: this device, by its address.
      expect(find.textContaining('On this device'), findsOneWidget);
      expect(find.textContaining('ws://127.0.0.1:8799/step'), findsOneWidget);
      expect(find.text('Xing 4.1 Preview'), findsWidgets);
      expect(rowOf(llama), findsOneWidget);
      // What else the agent has a say in.
      expect(choice(AcpSettingIds.thinking, 'high'), findsOneWidget);
      expect(choice(AcpSettingIds.permission, 'plan'), findsOneWidget);
      // What the agent adds of its own is further down the panel.
      await tester.drag(view, const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(
        find.text(t('workbench.settingsOther').toUpperCase()),
        findsOneWidget,
      );
      expect(choice('effort', 'low'), findsOneWidget);
      await tester.drag(view, const Offset(0, 500));
      await tester.pumpAndSettle();

      await tester.tap(rowOf(llama));
      await settle(tester);

      expect(session.settingCalls, [(id: 'model', value: llama)]);
      // Said at once, where it was chosen and under the composer.
      expect(
        find.descendant(of: chip, matching: find.text('Llama 3.1')),
        findsOneWidget,
      );
    });

    testWidgets('the button beside the panel tabs shows the settings', (
      tester,
    ) async {
      await open(tester, FakeAgentSession()..settings = fullSettings());

      expect(view, findsNothing);
      await tester.tap(find.byTooltip(t('workbench.settingsTitle')));
      await tester.pumpAndSettle();
      expect(view, findsOneWidget);
    });

    testWidgets('the status bar opens the settings too', (tester) async {
      await open(tester, FakeAgentSession()..settings = fullSettings());

      await tester.tap(
        find.descendant(
          of: find.byType(WorkbenchStatusBar),
          matching: find.text('Xing 4.1 Preview'),
        ),
      );
      await tester.pumpAndSettle();
      expect(view, findsOneWidget);
    });

    testWidgets('modes and a thought level are shown as ZCode names them', (
      tester,
    ) async {
      // ZCode names a model by the id of its provider, a mode by a sentence,
      // and some models' thought only by whether they think.
      const longCat = '22b69d1b-d04d-4531-8067-ab7070aaff24/LongCat-2.5';
      const flash = 'e342f49e-5cc3-442d-9893-d2169b221d72/deepseek-flash';
      final session = FakeAgentSession()
        ..settings = AcpSettings([
          settingOf(
            AcpSettingIds.model,
            [longCat, flash],
            names: const {longCat: 'LongCat-2.5', flash: 'deepseek-flash'},
            notes: const {longCat: 'longcat', flash: 'MiniMax'},
          ),
          settingOf(
            AcpSettingIds.mode,
            ['build', 'guarded', 'plan', 'yolo'],
            names: const {
              'build': 'Ask before changes',
              'guarded': 'Autonomous mode',
              'plan': 'Plan mode',
              'yolo': 'Full access',
            },
          ),
          settingOf(AcpSettingIds.thinking, [
            'disabled',
            'enabled',
          ], value: 'enabled'),
        ]);
      await open(tester, session);

      expect(
        find.descendant(of: chip, matching: find.text('LongCat-2.5')),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: thinkingChip,
          matching: find.text(t('workbench.thinkOn')),
        ),
        findsOneWidget,
      );
      // Nothing to ask about is on offer, so nothing says so.
      expect(approvalChip, findsNothing);

      await tester.tap(chip);
      await tester.pumpAndSettle();
      // A provider named by a key is not shown: the row says who serves it
      // as the agent did.
      expect(find.textContaining('22b69d1b'), findsNothing);
      expect(
        find.descendant(of: rowOf(longCat), matching: find.text('longcat')),
        findsOneWidget,
      );
      // The mode is the app's to title, and ZCode's to name.
      expect(
        find.text(t('workbench.settingMode').toUpperCase()),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: choice(AcpSettingIds.mode, 'plan'),
          matching: find.text('Plan mode'),
        ),
        findsOneWidget,
      );
      await tester.tap(choice(AcpSettingIds.mode, 'plan'));
      await settle(tester);
      expect(session.settingCalls, [(id: AcpSettingIds.mode, value: 'plan')]);

      final levels = settingOf(AcpSettingIds.thinking, [
        'disabled',
        'low',
        'max',
      ]);
      expect(
        choiceName(AppStrings.current, levels, 'max'),
        t('workbench.thinkMax'),
      );
      expect(
        choiceName(AppStrings.current, levels, 'disabled'),
        t('workbench.thinkOff'),
      );
    });

    testWidgets('running tools without asking is agreed to first', (
      tester,
    ) async {
      final session = FakeAgentSession()..settings = fullSettings();
      await open(tester, session);
      await tester.tap(chip);
      await tester.pumpAndSettle();

      await tester.tap(choice(AcpSettingIds.permission, 'bypassPermissions'));
      await tester.pumpAndSettle();
      expect(find.text(t('workbench.settingsBypassTitle')), findsOneWidget);
      expect(session.settingCalls, isEmpty);

      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(t('common.cancel')),
        ),
      );
      await tester.pumpAndSettle();
      expect(session.settingCalls, isEmpty);

      await tester.tap(choice(AcpSettingIds.permission, 'bypassPermissions'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text(t('workbench.settingsBypassAction')),
        ),
      );
      await settle(tester);
      expect(session.settingCalls, [
        (id: AcpSettingIds.permission, value: 'bypassPermissions'),
      ]);
    });

    testWidgets(
      'a choice made while nothing runs is said to wait for a message',
      (tester) async {
        final session = FakeAgentSession()
          ..settings = fullSettings(pending: true);
        await open(tester, session);

        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('settings-pending-model')),
          findsOneWidget,
        );
      },
    );

    testWidgets('a change the agent has not answered is shown as on its way', (
      tester,
    ) async {
      final session = HoldingSession()..settings = fullSettings();
      await open(tester, session);
      await tester.tap(chip);
      await tester.pumpAndSettle();

      await tester.tap(rowOf(llama));
      // One frame to ask, then the agent's answer is what is waited for.
      await tester.pump();
      await tester.pump();
      expect(session.asked, 1);
      expect(
        find.descendant(
          of: view,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsOneWidget,
      );
      // While it is on its way nothing else is asked of the same setting.
      expect(tester.widget<ListTile>(rowOf(xing)).onTap, isNull);

      session.gate.complete();
      await settle(tester);
      expect(
        find.descendant(
          of: view,
          matching: find.byType(CircularProgressIndicator),
        ),
        findsNothing,
      );
      expect(
        find.descendant(of: chip, matching: find.text('Llama 3.1')),
        findsOneWidget,
      );
    });

    testWidgets('many models are found by name', (tester) async {
      final many = [for (var i = 0; i < 12; i++) 'm/model-$i'];
      final session = FakeAgentSession()
        ..settings = AcpSettings([settingOf(AcpSettingIds.model, many)]);
      await open(tester, session);
      await tester.tap(chip);
      await tester.pumpAndSettle();

      final search = find.byKey(const ValueKey('settings-model-search'));
      expect(search, findsOneWidget);
      expect(rowOf('m/model-11'), findsOneWidget);

      await tester.enterText(search, 'model-1');
      await tester.pumpAndSettle();
      expect(rowOf('m/model-1'), findsOneWidget);
      expect(rowOf('m/model-11'), findsOneWidget);
      expect(rowOf('m/model-2'), findsNothing);

      await tester.enterText(search, 'no such model');
      await tester.pumpAndSettle();
      expect(find.text(t('workbench.settingsNoMatch')), findsOneWidget);
    });

    testWidgets('where each model is served is said beside it', (tester) async {
      AgentModelClient.debugFetch = (target, {required agent}) async =>
          AgentModelEndpoints.parse({
            'providers': [
              {
                'id': 'teleai',
                'baseUrl': 'https://api-maas.teleai.com.cn/v1',
                'models': ['xing'],
              },
            ],
          });
      await open(tester, FakeAgentSession()..settings = fullSettings());
      await tester.tap(chip);
      await tester.pumpAndSettle();

      // The endpoint whole: it is what the line is for.
      expect(find.text('https://api-maas.teleai.com.cn/v1'), findsOneWidget);
      // Said by where it is served, the provider is not said again.
      expect(find.text('teleai'), findsNothing);
      // Said without an endpoint, a model is named by its provider only.
      expect(find.text('local'), findsOneWidget);
    });

    testWidgets('a provider its endpoint does not name is said beside it', (
      tester,
    ) async {
      AgentModelClient.debugFetch = (target, {required agent}) async =>
          AgentModelEndpoints.parse({
            'providers': [
              {
                'id': 'proxy',
                'baseUrl': 'https://gateway.example/v1',
                'models': [xing],
              },
            ],
          });
      await open(tester, FakeAgentSession()..settings = fullSettings());
      await tester.tap(chip);
      await tester.pumpAndSettle();

      expect(find.text('https://gateway.example/v1'), findsOneWidget);
      expect(find.text('proxy'), findsOneWidget);
    });

    testWidgets(
      'an agent with nothing to choose says nothing, and hides no way in',
      (tester) async {
        await open(tester, FakeAgentSession());

        expect(chip, findsNothing);
        expect(
          find.descendant(
            of: find.byType(WorkbenchStatusBar),
            matching: find.byIcon(Icons.memory_rounded),
          ),
          findsNothing,
        );
        // The panel is still there, and says the agent has nothing to change.
        await tester.tap(find.byTooltip(t('workbench.settingsTitle')));
        await tester.pumpAndSettle();
        expect(view, findsOneWidget);
        expect(find.text(t('workbench.settingsNone')), findsOneWidget);
      },
    );

    testWidgets('without the bar beside it, the settings open in the middle', (
      tester,
    ) async {
      final session = FakeAgentSession()..settings = fullSettings();
      await open(tester, session, size: smallDesk);

      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(view, findsOneWidget);
      expect(find.text(t('workbench.settingsTitle')), findsOneWidget);

      await tester.tap(rowOf(llama));
      await settle(tester);
      expect(session.settingCalls, [(id: 'model', value: llama)]);
    });
  });

  group('on a phone', () {
    testWidgets(
      'the model is under the composer, and its settings in a sheet',
      (tester) async {
        final session = FakeAgentSession()..settings = fullSettings();
        await open(tester, session, size: phone);

        expect(chip, findsOneWidget);
        // No room for more than the one thing that must be said.
        expect(thinkingChip, findsNothing);
        expect(approvalChip, findsNothing);

        await tester.tap(chip);
        await tester.pumpAndSettle();
        expect(find.byType(BottomSheet), findsOneWidget);
        expect(view, findsOneWidget);
        expect(rowOf(llama), findsOneWidget);

        await tester.tap(rowOf(llama));
        await settle(tester);
        expect(session.settingCalls, [(id: 'model', value: llama)]);

        await tester.tap(
          find.descendant(
            of: find.byType(BottomSheet),
            matching: find.byTooltip(t('common.close')),
          ),
        );
        await tester.pumpAndSettle();
        expect(view, findsNothing);
        expect(
          find.descendant(of: chip, matching: find.text('Llama 3.1')),
          findsOneWidget,
        );
      },
    );

    testWidgets('the menu over the task has the settings, when there are any', (
      tester,
    ) async {
      await open(
        tester,
        FakeAgentSession()..settings = fullSettings(),
        size: phone,
      );

      await tester.tap(find.byTooltip(t('common.more')));
      await tester.pumpAndSettle();
      expect(find.text(t('workbench.settingsTitle')), findsOneWidget);
      await tester.tap(find.text(t('workbench.settingsTitle')));
      await tester.pumpAndSettle();
      expect(view, findsOneWidget);
    });

    testWidgets('without anything to change, the menu does not offer it', (
      tester,
    ) async {
      await open(tester, FakeAgentSession(), size: phone);

      expect(chip, findsNothing);
      await tester.tap(find.byTooltip(t('common.more')));
      await tester.pumpAndSettle();
      expect(find.text(t('workbench.settingsTitle')), findsNothing);
    });
  });

  group('as a command', () {
    late WorkbenchController workbench;
    late FakeAgentSession session;

    setUp(() {
      session = FakeAgentSession()..settings = fullSettings();
      workbench = WorkbenchController(
        agents: [stepApp()],
        registry: TaskRegistry(sessionFactory: (app, target) async => session),
      );
    });
    tearDown(() async {
      await workbench.close();
      workbench.dispose();
    });

    /// Opens a task, and waits for its session.
    Future<void> open() async {
      final entry = await workbench.registry.open(stepApp());
      for (var i = 0; i < 100 && entry.controller.session == null; i++) {
        await Future<void>.delayed(Duration.zero);
      }
    }

    List<String> ids(Size size) => [
      for (final command in workbenchCommands(
        workbench,
        quietActions(),
        size: size,
      ))
        command.id,
    ];

    test(
      'the palette offers the settings, named by the model in effect',
      () async {
        await open();
        final commands = workbenchCommands(
          workbench,
          quietActions(),
          size: desk,
        );
        final command = commands.firstWhere(
          (command) => command.id == 'task-settings',
        );
        expect(command.label, t('workbench.settingsTitle'));
        expect(command.group, WorkbenchCommandGroup.task);
        expect(command.detail, 'Xing 4.1 Preview');
      },
    );

    test('without anything to change there is no such command', () async {
      session.settings = null;
      await open();
      for (final size in [desk, smallDesk, phone]) {
        expect(ids(size), isNot(contains('task-settings')));
      }
    });
  });
}
