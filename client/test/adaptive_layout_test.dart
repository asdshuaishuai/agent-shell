import 'dart:ui';

import 'package:agent_shell_mvp/ui/adaptive_layout.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('phones never use the workspace split', () {
    expect(useWorkspaceSplit(const Size(402, 874)), isFalse);
    expect(useWorkspaceSplit(const Size(874, 402)), isFalse);
  });

  test('tablets split only in landscape', () {
    expect(useWorkspaceSplit(const Size(1032, 1366)), isFalse);
    expect(useWorkspaceSplit(const Size(1366, 1032)), isTrue);
    expect(useWorkspaceSplit(const Size(744, 1133)), isFalse);
    expect(useWorkspaceSplit(const Size(1133, 744)), isTrue);
  });

  test('unfolded foldables split when wide and landscape', () {
    expect(useWorkspaceSplit(const Size(700, 600)), isTrue);
    expect(useWorkspaceSplit(const Size(600, 700)), isFalse);
  });

  test('the bars of the workbench appear as the window grows', () {
    // A small desktop window: activity bar, sidebar and conversation.
    expect(useAuxiliaryBar(const Size(900, 640)), isFalse);
    expect(useSideBySide(const Size(900, 640)), isFalse);
    // The plan / usage bar joins, two conversations do not fit yet.
    expect(useAuxiliaryBar(const Size(1180, 800)), isTrue);
    expect(useSideBySide(const Size(1180, 800)), isFalse);
    expect(
      useAuxiliaryBar(const Size(1366, 1024)),
      isTrue,
      reason: 'iPad landscape',
    );
    expect(useSideBySide(const Size(1440, 900)), isTrue);
  });

  test('beside two conversations the plan bar needs a wider window still', () {
    // Two side by side fit; the plan bar does not fit beside them, and gives
    // way: the plan can float, and the panel under them takes the rest.
    expect(useSideBySide(const Size(1440, 900)), isTrue);
    expect(useAuxiliaryBar(const Size(1440, 900), split: true), isFalse);
    expect(useAuxiliaryBar(const Size(1539, 900), split: true), isFalse);
    expect(useAuxiliaryBar(const Size(1540, 900), split: true), isTrue);
    // With one conversation in front it is as before.
    expect(useAuxiliaryBar(const Size(1440, 900)), isTrue);
    // Never on a phone, or on a tablet in portrait.
    expect(useAuxiliaryBar(const Size(874, 402), split: true), isFalse);
    expect(useAuxiliaryBar(const Size(1200, 1600), split: true), isFalse);
  });

  test('a phone never gets the bars, whatever its orientation', () {
    expect(useAuxiliaryBar(const Size(874, 402)), isFalse);
    expect(useAuxiliaryBar(const Size(390, 844)), isFalse);
    expect(useSideBySide(const Size(874, 402)), isFalse);
    // A tablet in portrait uses the phone workbench.
    expect(useAuxiliaryBar(const Size(1032, 1366)), isFalse);
  });
}
