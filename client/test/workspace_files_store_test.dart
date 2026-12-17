import 'dart:async';

import 'package:agent_shell_mvp/models/mini_app.dart';
import 'package:agent_shell_mvp/services/workspace_files.dart';
import 'package:agent_shell_mvp/workbench/workspace_files.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/workbench_harness.dart';

/// What the workspaces in view hold, as far as it was read: each folder is
/// asked for once, what could not be read says why, and nothing piles up.
void main() {
  final step = stepApp();
  final one = WorkspaceFolder(app: step, cwd: '/w/one');
  final two = WorkspaceFolder(app: step, cwd: '/w/two');

  /// What the bridge answers for a folder nothing else was said of.
  Future<List<WorkspaceFileEntry>> asyncEntries(
    String cwd,
    String path,
  ) async => [WorkspaceFileEntry(name: 'lib', kind: WorkspaceFileKind.dir)];

  /// Every request, as it was made.
  late List<String> asked;

  /// What the bridge would answer, by path; a function that throws stands
  /// for a refusal.
  late Map<
    String,
    Future<List<WorkspaceFileEntry>> Function(String cwd, String path)
  >
  listings;

  setUp(() {
    asked = [];
    listings = {};
    WorkspaceFilesClient.debugList =
        (target, {required agent, required cwd, required path}) async {
          asked.add('$cwd:$path');
          return (listings['$cwd:$path'] ?? asyncEntries)(cwd, path);
        };
    WorkspaceFilesClient.debugRead =
        (target, {required agent, required cwd, required path}) async {
          asked.add('$cwd:read:$path');
          return WorkspaceFileText(path: path, size: 4, content: 'text');
        };
  });

  tearDown(() {
    WorkspaceFilesClient.debugList = null;
    WorkspaceFilesClient.debugRead = null;
  });

  WorkspaceFilesStore store({int keepTexts = 12, int keepFolders = 8}) {
    final made = WorkspaceFilesStore(
      keepTexts: keepTexts,
      keepFolders: keepFolders,
    );
    addTearDown(made.dispose);
    return made;
  }

  test(
    'a folder is asked for once, however many ask, and while it is read',
    () async {
      final files = store();
      final answer = Completer<List<WorkspaceFileEntry>>();
      listings['/w/one:'] = (cwd, path) => answer.future;

      final first = files.open(one, '');
      final second = files.open(one, '');
      expect(asked, ['/w/one:'], reason: 'one request for the folder');
      expect(files.reading(one, ''), isTrue);
      expect(files.entriesOf(one, ''), isNull);
      expect(files.problemOf(one, ''), isNull);

      answer.complete([
        const WorkspaceFileEntry(name: 'lib', kind: WorkspaceFileKind.dir),
        const WorkspaceFileEntry(
          name: 'main.dart',
          kind: WorkspaceFileKind.file,
          size: 28,
        ),
      ]);
      await Future.wait([first, second]);

      expect(files.reading(one, ''), isFalse);
      expect(files.entriesOf(one, '')?.map((entry) => entry.name), [
        'lib',
        'main.dart',
      ]);
      await files.open(one, '');
      await files.open(one, '');
      expect(asked, ['/w/one:'], reason: 'what was read stands');
    },
  );

  test(
    'what kept a folder from being read is said, and asking again asks',
    () async {
      final files = store();
      listings['/w/one:'] = (cwd, path) async =>
          throw const WorkspaceFilesException(
            WorkspaceFilesProblem.notWorkspace,
          );
      await files.open(one, '');
      expect(files.problemOf(one, ''), WorkspaceFilesProblem.notWorkspace);
      expect(files.entriesOf(one, ''), isNull);

      // Said again, the bridge answers.
      listings['/w/one:'] = (cwd, path) async => [];
      await files.open(one, '');
      expect(asked, ['/w/one:', '/w/one:']);
      expect(files.problemOf(one, ''), isNull);
      expect(files.entriesOf(one, ''), isEmpty);

      // Anything else that goes wrong is said as a failure, not thrown.
      listings['/w/one:lib'] = (cwd, path) async =>
          throw StateError('socket gone');
      await files.open(one, 'lib');
      expect(files.problemOf(one, 'lib'), WorkspaceFilesProblem.failed);
    },
  );

  test(
    'reading again forgets what was known, of the folders that are open',
    () async {
      final files = store();
      var lib = [
        const WorkspaceFileEntry(name: 'a.dart', kind: WorkspaceFileKind.file),
      ];
      listings['/w/one:lib'] = (cwd, path) async => lib;
      await files.open(one, '');
      await files.open(one, 'lib');
      expect(files.entriesOf(one, 'lib')?.single.name, 'a.dart');
      await files.read(one, 'lib/a.dart');
      expect(files.textOf(one, 'lib/a.dart'), isNotNull);

      lib = [
        const WorkspaceFileEntry(name: 'b.dart', kind: WorkspaceFileKind.file),
      ];
      await files.refresh(one);
      expect(asked.sublist(3), ['/w/one:', '/w/one:lib']);
      expect(files.entriesOf(one, 'lib')?.single.name, 'b.dart');
      expect(
        files.textOf(one, 'lib/a.dart'),
        isNull,
        reason: 'an open file reloads after the workspace changes',
      );

      // A workspace that was let go of is read from its own folder.
      files.forget(one);
      expect(files.folders, isEmpty);
      await files.refresh(one);
      expect(asked.sublist(5), ['/w/one:']);
    },
  );

  test(
    'the text of a file is kept a few files back, and read again on request',
    () async {
      final files = store(keepTexts: 2);
      await files.read(one, 'a.dart');
      await files.read(one, 'b.dart');
      await files.read(one, 'c.dart');
      expect(
        files.textOf(one, 'a.dart'),
        isNull,
        reason: 'the oldest gives way',
      );
      expect(files.textOf(one, 'b.dart'), isNotNull);
      expect(files.textOf(one, 'c.dart'), isNotNull);

      await files.read(one, 'c.dart');
      expect(asked.where((ask) => ask.endsWith('read:c.dart')), hasLength(1));
      await files.read(one, 'c.dart', again: true);
      expect(asked.where((ask) => ask.endsWith('read:c.dart')), hasLength(2));
    },
  );

  test('what could not be read is said of the file', () async {
    final files = store();
    WorkspaceFilesClient.debugRead =
        (target, {required agent, required cwd, required path}) async =>
            throw const WorkspaceFilesException(WorkspaceFilesProblem.notFound);
    await files.read(one, 'gone.dart');
    expect(
      files.problemOfText(one, 'gone.dart'),
      WorkspaceFilesProblem.notFound,
    );
    expect(files.textOf(one, 'gone.dart'), isNull);
  });

  test('a workspace of an agent no bridge serves is not asked about', () async {
    final files = store();
    const web = MiniApp(
      id: 'notes',
      name: 'Notes',
      kind: MiniAppKind.web,
      accentHex: '#000000',
    );
    final unServed = WorkspaceFolder(app: web, cwd: '/w/notes');
    expect(unServed.bridge, isNull);
    await files.open(unServed, '');
    await files.read(unServed, 'a.txt');
    expect(asked, isEmpty);
  });

  test(
    'the workspace looked at last is the one kept when there are too many',
    () async {
      final files = store(keepFolders: 1);
      await files.open(one, '');
      await files.open(two, '');
      expect(files.folders, [two]);
      expect(files.entriesOf(one, ''), isNull);
    },
  );

  test('a workspace is told apart by its agent and its folder', () {
    const other = MiniApp(
      id: 'claude',
      name: 'Claude Code',
      kind: MiniAppKind.acp,
      accentHex: '#D97706',
      acp: AcpSpec(transport: AcpTransportKind.claude, target: 'claude'),
    );
    expect(WorkspaceFolder(app: step, cwd: '/w/one'), one);
    expect(WorkspaceFolder(app: other, cwd: '/w/one'), isNot(one));
    expect(WorkspaceFolder(app: step, cwd: '/w/two'), isNot(one));
    expect(one.bridge, (target: 'ws://127.0.0.1:8799/step', agent: 'step'));
  });
}
