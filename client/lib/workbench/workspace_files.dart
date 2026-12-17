import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/mini_app.dart';
import '../services/bridge_agents.dart';
import '../services/workspace_files.dart';

/// A workspace an agent works in, and the agent whose bridge reads its files.
class WorkspaceFolder {
  const WorkspaceFolder({required this.app, required this.cwd});

  final MiniApp app;

  /// Where the workspace is, on the machine the agent runs on.
  final String cwd;

  /// The bridge that reads the folder, and the agent it asks for there. Null
  /// for an agent no bridge serves.
  ({String target, String agent})? get bridge {
    final spec = app.acp;
    final bridge = BridgeAgent.forTransport(spec?.transport);
    if (spec == null || bridge == null) return null;
    return (target: spec.target, agent: bridge.id);
  }

  @override
  bool operator ==(Object other) =>
      other is WorkspaceFolder && other.app.id == app.id && other.cwd == cwd;

  @override
  int get hashCode => Object.hash(app.id, cwd);

  @override
  String toString() => '${app.name}:$cwd';
}

/// What one workspace's folders hold, as far as they were read.
class _Folder {
  /// The entries of each folder that was read, by path from the workspace.
  final entries = <String, List<WorkspaceFileEntry>>{};

  /// What kept a folder from being read, by path.
  final problems = <String, WorkspaceFilesProblem>{};
  final reading = <String>{};

  /// The text of the files that were read, by path, the oldest first.
  final texts = <String, WorkspaceFileText>{};
  final textProblems = <String, WorkspaceFilesProblem>{};
  final readingTexts = <String>{};
}

/// The files of the workspaces in view, as far as they were read.
///
/// A folder is asked for once and remembered until the user asks again; while
/// it is being read, whoever asks waits on the one request. The text of a
/// file is kept the same way, a few files back, and a workspace nobody has
/// looked at for a while is let go of.
class WorkspaceFilesStore extends ChangeNotifier {
  WorkspaceFilesStore({this.keepTexts = 12, this.keepFolders = 8});

  /// How many files' text is kept, and how many workspaces' folders.
  final int keepTexts;
  final int keepFolders;

  final Map<WorkspaceFolder, _Folder> _folders = {};
  final Map<(WorkspaceFolder, String), Future<void>> _pending = {};
  bool _disposed = false;

  /// What the folder at [path] holds; null until it was read.
  List<WorkspaceFileEntry>? entriesOf(WorkspaceFolder folder, String path) =>
      _folders[folder]?.entries[path];

  /// What kept the folder at [path] from being read; null if nothing did.
  WorkspaceFilesProblem? problemOf(WorkspaceFolder folder, String path) =>
      _folders[folder]?.problems[path];

  bool reading(WorkspaceFolder folder, String path) =>
      _folders[folder]?.reading.contains(path) ?? false;

  /// Reads the folder at [path], unless it was read and not asked about again.
  Future<void> open(WorkspaceFolder folder, String path) {
    final known = _folders[folder];
    if (known?.entries.containsKey(path) ?? false) return Future.value();
    return _list(folder, path);
  }

  /// Reads the folders of [folder] again: those that stand open, and those
  /// that were refused last time. Cached file text is dropped as well, so an
  /// open file reloads after the agent changes the workspace.
  Future<void> refresh(WorkspaceFolder folder) {
    final state = _folders[folder];
    final paths = <String>{...?state?.entries.keys, ...?state?.problems.keys};
    state?.entries.clear();
    state?.problems.clear();
    state?.texts.clear();
    state?.textProblems.clear();
    _notify();
    return Future.wait([
      if (paths.isEmpty || state == null) _list(folder, ''),
      for (final path in paths) _list(folder, path),
    ]);
  }

  /// The workspaces something was read of.
  Iterable<WorkspaceFolder> get folders => _folders.keys.toList();

  /// Lets go of a workspace that is gone from the workbench.
  void forget(WorkspaceFolder folder) {
    if (_folders.remove(folder) != null) _notify();
  }

  Future<void> _list(WorkspaceFolder folder, String path) {
    final running = _pending[(folder, path)];
    if (running != null) return running;
    final bridge = folder.bridge;
    if (bridge == null) return Future.value();
    final future = _listing(folder, path, bridge);
    _pending[(folder, path)] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_pending[(folder, path)], future)) {
          _pending.remove((folder, path));
        }
      }),
    );
    return future;
  }

  Future<void> _listing(
    WorkspaceFolder folder,
    String path,
    ({String target, String agent}) bridge,
  ) async {
    final state = _touch(folder);
    state.reading.add(path);
    state.problems.remove(path);
    _notify();
    try {
      final entries = await WorkspaceFilesClient.list(
        bridge.target,
        agent: bridge.agent,
        cwd: folder.cwd,
        path: path,
      );
      if (_disposed) return;
      state.entries[path] = entries;
    } on WorkspaceFilesException catch (error) {
      if (_disposed) return;
      // What was read before stands; only a folder with nothing to show
      // says what kept it.
      state.problems[path] = error.problem;
    } on Object {
      if (_disposed) return;
      state.problems[path] = WorkspaceFilesProblem.failed;
    } finally {
      state.reading.remove(path);
      _notify();
    }
  }

  /// The text of the file at [path]; null until it was read.
  WorkspaceFileText? textOf(WorkspaceFolder folder, String path) =>
      _folders[folder]?.texts[path];

  WorkspaceFilesProblem? problemOfText(WorkspaceFolder folder, String path) =>
      _folders[folder]?.textProblems[path];

  bool readingText(WorkspaceFolder folder, String path) =>
      _folders[folder]?.readingTexts.contains(path) ?? false;

  /// Reads the file at [path] unless its text is at hand; with [again], even
  /// then, since the file may have changed.
  Future<void> read(WorkspaceFolder folder, String path, {bool again = false}) {
    if (!again && (_folders[folder]?.texts.containsKey(path) ?? false)) {
      return Future.value();
    }
    return _read(folder, path);
  }

  Future<void> _read(WorkspaceFolder folder, String path) {
    final running = _pending[(folder, 'file:$path')];
    if (running != null) return running;
    final bridge = folder.bridge;
    if (bridge == null) {
      return Future.value();
    }
    final future = _reading(folder, path, bridge);
    _pending[(folder, 'file:$path')] = future;
    unawaited(
      future.whenComplete(() {
        if (identical(_pending[(folder, 'file:$path')], future)) {
          _pending.remove((folder, 'file:$path'));
        }
      }),
    );
    return future;
  }

  Future<void> _reading(
    WorkspaceFolder folder,
    String path,
    ({String target, String agent}) bridge,
  ) async {
    final state = _touch(folder);
    state.readingTexts.add(path);
    state.textProblems.remove(path);
    state.texts.remove(path);
    _notify();
    try {
      final text = await WorkspaceFilesClient.read(
        bridge.target,
        agent: bridge.agent,
        cwd: folder.cwd,
        path: path,
      );
      if (_disposed) return;
      state.texts[path] = text;
      while (state.texts.length > keepTexts) {
        state.texts.remove(state.texts.keys.first);
      }
    } on WorkspaceFilesException catch (error) {
      if (_disposed) return;
      state.textProblems[path] = error.problem;
    } on Object {
      if (_disposed) return;
      state.textProblems[path] = WorkspaceFilesProblem.failed;
    } finally {
      state.readingTexts.remove(path);
      _notify();
    }
  }

  /// The workspace's own state, put last among the ones kept: the first ones
  /// are let go of once there are too many.
  _Folder _touch(WorkspaceFolder folder) {
    final kept = _folders.remove(folder);
    final state = kept ?? _Folder();
    _folders[folder] = state;
    while (_folders.length > keepFolders) {
      final oldest = _folders.keys.first;
      final state = _folders[oldest];
      // One that is being read right now is not dropped under the request.
      if (state == null ||
          state.reading.isNotEmpty ||
          state.readingTexts.isNotEmpty) {
        break;
      }
      _folders.remove(oldest);
    }
    return state;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
