import 'package:agent_shell_mvp/l10n/app_strings.dart';
import 'package:agent_shell_mvp/services/acp_session.dart';
import 'package:agent_shell_mvp/workbench/chrome/command_palette.dart';
import 'package:agent_shell_mvp/workbench/chrome/sidebar.dart';
import 'package:agent_shell_mvp/workbench/panes/output_pane.dart';
import 'package:agent_shell_mvp/workbench/views/conversation_view.dart';
import 'package:agent_shell_mvp/workbench/views/composer.dart';
import 'package:agent_shell_mvp/workbench/views/file_change_view.dart';
import 'package:agent_shell_mvp/workbench/workbench_page.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_agent_session.dart';
import 'support/workbench_harness.dart';

/// The stand-in for the agent, which tells when it was let go.
class _Session extends FakeAgentSession {
  bool closed = false;

  @override
  Future<void> dispose() {
    closed = true;
    return super.dispose();
  }
}

/// The keys of the workbench, as a desktop hears them, and the palette they
/// open. (A test is not on a Mac, so the modifier is Control.)
void main() {
  setUp(prepareWorkbenchTest);
  tearDown(endWorkbenchTest);

  late List<_Session> sessions;
  setUp(() {
    sessions = [];
    WorkbenchPage.debugSessionFactory = (app, target) async {
      final session = _Session();
      sessions.add(session);
      return session;
    };
  });

  Future<void> settle(WidgetTester tester) async {
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
  }

  /// A key with the workbench's modifier held.
  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(key);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pump();
  }

  Finder offered(String text) => find.descendant(
    of: find.byType(CommandPalette),
    matching: find.text(text),
  );

  Finder paletteField() => find.descendant(
    of: find.byType(CommandPalette),
    matching: find.byType(TextField),
  );

  testWidgets('the palette opens from its key, finds a command and runs it', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
    await settle(tester);

    // The strip offers the palette to whoever has no keyboard for it.
    await tester.tap(find.byTooltip(AppStrings.current.t('workbench.palette')));
    await tester.pumpAndSettle();
    expect(find.byType(CommandPalette), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CommandPalette), findsNothing);

    await press(tester, LogicalKeyboardKey.keyK);
    await tester.pumpAndSettle();
    expect(find.byType(CommandPalette), findsOneWidget);
    expect(offered('New task'), findsOneWidget);
    expect(offered('Home'), findsOneWidget);
    // What is typed in the palette is not typed into the task.
    expect(offered(AppStrings.current.t('workbench.paletteHint')), findsOne);
    // While the palette is up it owns the keyboard: the workbench's own keys
    // wait.
    await press(tester, LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();
    expect(find.byType(OutputPane), findsNothing);

    // The words typed are each found; the list is only what matches.
    await tester.enterText(paletteField(), 'usage');
    await tester.pumpAndSettle();
    expect(offered('New task'), findsNothing);
    expect(offered('Usage'), findsOneWidget);

    // Escape leaves without doing anything.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(CommandPalette), findsNothing);
    expect(find.text(AppStrings.current.t('usage.note')), findsNothing);

    await press(tester, LogicalKeyboardKey.keyK);
    await tester.pumpAndSettle();
    await tester.enterText(paletteField(), 'usage');
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(CommandPalette), findsNothing);
    // The side panel stands open on the usage.
    expect(find.text(AppStrings.current.t('usage.note')), findsOneWidget);
  });

  testWidgets('the keys toggle the bars and go to a tab by its number', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
    await settle(tester);

    await press(tester, LogicalKeyboardKey.keyB);
    await tester.pumpAndSettle();
    expect(find.byType(WorkbenchSidebar), findsNothing);
    await press(tester, LogicalKeyboardKey.keyB);
    await tester.pumpAndSettle();
    expect(find.byType(WorkbenchSidebar), findsOneWidget);

    expect(find.byType(OutputPane), findsNothing);
    await press(tester, LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();
    expect(find.byType(OutputPane), findsOneWidget);
    await press(tester, LogicalKeyboardKey.keyJ);
    await tester.pumpAndSettle();
    expect(find.byType(OutputPane), findsNothing);

    // Two tasks; what was typed in the second stays there.
    await tester.tap(find.byTooltip('New task'));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'second draft');
    await tester.pump();
    String draft() =>
        tester.widget<TextField>(find.byType(TextField)).controller!.text;

    await press(tester, LogicalKeyboardKey.digit1);
    await settle(tester);
    expect(draft(), isEmpty);
    await press(tester, LogicalKeyboardKey.digit2);
    await settle(tester);
    expect(draft(), 'second draft');
    expect(tester.takeException(), isNull);
  });

  testWidgets('the keys are still heard once a tap let go of the focus', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
    await settle(tester);
    await tester.enterText(find.byType(TextField), 'a draft');
    await tester.pump();

    // Tapping the transcript, beside what it offers, puts the keyboard away.
    await tester.tapAt(
      tester.getTopLeft(find.byType(ConversationView)) + const Offset(60, 60),
    );
    await tester.pumpAndSettle();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).focusNode.hasFocus,
      isFalse,
    );

    await press(tester, LogicalKeyboardKey.keyK);
    await tester.pumpAndSettle();
    expect(find.byType(CommandPalette), findsOneWidget);
  });

  testWidgets(
    'the palette is as tall as its rows, and scrolls when they are not',
    (tester) async {
      // The shortest window the workbench has, and three ways to get lost in.
      await openWorkbench(tester, app: stepApp(), size: const Size(1440, 640));
      await settle(tester);
      await tester.tap(find.byTooltip('New task'));
      await settle(tester);
      await tester.tap(find.byTooltip('New task'));
      await settle(tester);

      // Where the list is scrolled to. (The field above it scrolls too.)
      final list = find
          .descendant(
            of: find.byType(CommandPalette),
            matching: find.byType(Scrollable),
          )
          .last;
      ScrollPosition where() => tester.state<ScrollableState>(list).position;

      // Whether the end of the list fades out.
      bool fading() =>
          tester.widget<ShaderMask>(find.byType(ShaderMask)).blendMode ==
          BlendMode.dstIn;

      await press(tester, LogicalKeyboardKey.keyK);
      await tester.pumpAndSettle();
      // The rows run past the list; the end of it fades rather than being cut.
      expect(where().maxScrollExtent, greaterThan(0));
      expect(fading(), isTrue);

      // Narrowed to what fits, the end is shown whole.
      await tester.enterText(paletteField(), 'new task');
      await tester.pumpAndSettle();
      expect(fading(), isFalse);
      expect(where().maxScrollExtent, 0);
      expect(offered('Close task'), findsNothing);

      // The keys pick each row in turn, and the list follows them to the last.
      final count = tester
          .widget<CommandPalette>(find.byType(CommandPalette))
          .commands
          .where((command) => command.run != null)
          .length;
      await tester.enterText(paletteField(), '');
      await tester.pumpAndSettle();
      for (var i = 1; i < count; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        // The row is picked in one frame, and the list moves to it in the next.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(where().pixels, where().maxScrollExtent);
      // At the end nothing is below, and the list stays where it is.
      expect(fading(), isFalse);

      // Enter does what the row picked says: here, the way to the last tab.
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.byType(CommandPalette), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('a focus let go past the workbench is brought back', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
    await settle(tester);

    // Nothing is focused in particular: the workbench itself holds the focus.
    // Letting that go hands it on to the scope around the workbench.
    final workbench = FocusManager.instance.primaryFocus!;
    workbench.unfocus();
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus, same(workbench));

    await press(tester, LogicalKeyboardKey.keyK);
    await tester.pumpAndSettle();
    expect(find.byType(CommandPalette), findsOneWidget);
  });

  testWidgets('a key shows the task used before beside, and lets it go', (
    tester,
  ) async {
    await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
    await settle(tester);
    await tester.tap(find.byTooltip('New task'));
    await settle(tester);

    Future<void> beside() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.backslash);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.altLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();
    }

    await beside();
    expect(find.byType(TaskComposer), findsNWidgets(2));

    // The palette offers the same, and says what it would do from here.
    await press(tester, LogicalKeyboardKey.keyK);
    await tester.pumpAndSettle();
    expect(offered('Stop showing beside'), findsOneWidget);
    expect(offered('Show beside'), findsNothing);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await beside();
    expect(find.byType(TaskComposer), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the key that closes acts on what is in front', (tester) async {
    await openWorkbench(tester, app: stepApp(), size: const Size(1440, 900));
    await settle(tester);
    sessions.single.emit(
      const AcpToolCall(
        toolCallId: 'edit-1',
        title: 'Edit lib/a.dart',
        status: 'completed',
        kind: 'edit',
        diffs: [
          AcpDiff(path: 'lib/a.dart', oldText: 'before', newText: 'after'),
        ],
      ),
    );
    await settle(tester);
    await tester.tap(find.byTooltip('Show output and changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Changes'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Open diff'));
    await tester.pumpAndSettle();
    expect(find.byType(FileDiffView), findsOneWidget);

    // A change goes without a word: nothing is lost but the view of it.
    await press(tester, LogicalKeyboardKey.keyW);
    await tester.pumpAndSettle();
    expect(find.byType(FileDiffView), findsNothing);
    expect(sessions, hasLength(1));

    // A task that is running is asked about first.
    await tester.enterText(find.byType(TextField), 'hi');
    await tester.pump();
    await tester.tap(find.byIcon(Icons.arrow_upward_rounded));
    await tester.pump(const Duration(milliseconds: 400));
    await press(tester, LogicalKeyboardKey.keyW);
    await tester.pump(const Duration(milliseconds: 500));
    expect(
      find.text(AppStrings.current.t('workbench.closeTitle')),
      findsOneWidget,
    );
    await tester.tap(find.text(AppStrings.current.t('common.cancel')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(sessions.single.closed, isFalse);

    // The workbench has the keyboard back once the asking is over.
    await press(tester, LogicalKeyboardKey.keyK);
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byType(CommandPalette), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
