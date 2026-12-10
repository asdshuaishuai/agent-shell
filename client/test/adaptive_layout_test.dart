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
}
