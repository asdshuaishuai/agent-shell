import 'package:agent_shell_mvp/ui/app_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';

/// Three tabs, one with a long name: in a row of 300 points the long one is
/// cut in an equal share, and the three fit whole.
const tabs = [
  PanelTab(id: 'plan', label: 'Plan', icon: Icons.map_outlined, count: 4),
  PanelTab(id: 'usage', label: 'Usage', icon: Icons.bolt_outlined),
  PanelTab(
    id: 'subagents',
    label: 'Subagents',
    icon: Icons.groups_outlined,
    count: 3,
  ),
];

/// The four of a phone's panel, too many for their names in 300 points.
const four = [
  ...tabs,
  PanelTab(id: 'more', label: 'More', icon: Icons.more_horiz),
];

void main() {
  /// Whether the name of the tab [label] is drawn whole.
  bool whole(WidgetTester tester, String label) =>
      !tester.renderObject<RenderParagraph>(find.text(label)).didExceedMaxLines;

  /// How wide the tab named [label] is, by the name it says when hovered.
  double widthOf(WidgetTester tester, String label) => tester
      .getSize(
        find.descendant(
          of: find.byTooltip(label),
          matching: find.byType(InkWell),
        ),
      )
      .width;

  Future<void> open(
    WidgetTester tester,
    double room,
    List<PanelTab> tabs,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: room,
              child: PanelTabs(
                tabs: tabs,
                selectedId: 'plan',
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('an equal share that cuts no name is what each tab takes', (
    tester,
  ) async {
    await open(tester, 600, tabs);
    expect(widthOf(tester, 'Usage'), 200);
    expect(whole(tester, 'Subagents'), isTrue);
  });

  testWidgets('a long name among short ones takes what they leave', (
    tester,
  ) async {
    await open(tester, 300, tabs);
    expect(whole(tester, 'Subagents'), isTrue);
    expect(whole(tester, 'Plan'), isTrue);
    expect(whole(tester, 'Usage'), isTrue);
    expect(
      widthOf(tester, 'Plan') +
          widthOf(tester, 'Usage') +
          widthOf(tester, 'Subagents'),
      300,
    );
    expect(widthOf(tester, 'Subagents'), greaterThan(widthOf(tester, 'Usage')));
  });

  testWidgets('names that fit no way are cut as before', (tester) async {
    await open(tester, 260, tabs);
    expect(whole(tester, 'Subagents'), isFalse);
    expect(widthOf(tester, 'Subagents'), 260 / 3);
  });

  testWidgets('four tabs in a narrow row show icons, sharing alike', (
    tester,
  ) async {
    await open(tester, 300, four);
    expect(find.text('Subagents'), findsNothing);
    for (final tab in four) {
      expect(widthOf(tester, tab.label), 75);
    }
  });
}
