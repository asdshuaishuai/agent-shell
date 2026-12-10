import 'dart:io';

import 'package:path/path.dart' as p;

import '../l10n/app_strings.dart';

class NodeRuntime {
  const NodeRuntime({
    required this.path,
    required this.version,
    required this.binDir,
  });

  final String path;
  final String version;
  final String binDir;
}

class LocalAgent {
  const LocalAgent({
    required this.id,
    required this.name,
    required this.description,
    required this.available,
    this.executable,
    this.args = const [],
    this.version,
  });

  final String id;
  final String name;
  final String description;
  final bool available;
  final String? executable;
  final List<String> args;
  final String? version;
}

class LocalAgentsReport {
  const LocalAgentsReport({required this.agents, this.node, this.dshBin});

  final List<LocalAgent> agents;
  final NodeRuntime? node;
  final String? dshBin;

  LocalAgent? byId(String id) {
    for (final agent in agents) {
      if (agent.id == id) return agent;
    }
    return null;
  }

  bool get dshAvailable =>
      byId('dsh')?.available == true && node != null && dshBin != null;
}

class LocalAgents {
  static Future<LocalAgentsReport> detect() async {
    final str = AppStrings.current;
    final node = await _findNode();
    final dshBin = _findDshBin();
    final agents = <LocalAgent>[];

    if (node != null && dshBin != null) {
      agents.add(
        LocalAgent(
          id: 'dsh',
          name: str.t('local.dshName'),
          description: str.t('local.dshDescription'),
          available: true,
          executable: node.path,
          args: [dshBin, '--profile', 'acp'],
          version: 'dsh + Node ${node.version}',
        ),
      );
    } else {
      agents.add(
        LocalAgent(
          id: 'dsh',
          name: str.t('local.dshName'),
          description: str.t('local.dshUnavailable'),
          available: false,
        ),
      );
    }

    final home = Platform.environment['HOME'];
    final mcodeBin =
        await _which('mcode') ??
        (home != null && File('$home/.minimax-code/bin/mcode').existsSync()
            ? '$home/.minimax-code/bin/mcode'
            : null);
    agents.add(
      LocalAgent(
        id: 'mcode',
        name: str.t('local.mcodeName'),
        description: mcodeBin != null
            ? str.t('local.mcodeDescription')
            : str.t('local.mcodeUnavailable'),
        available: mcodeBin != null,
        executable: mcodeBin,
        args: const ['acp'],
      ),
    );

    // Claude Code and Codex expose ACP through the same adapter packages the
    // bridge uses. On macOS these can be spawned directly, so a local target
    // doesn't need the bridge at all.
    final npx = node == null ? null : await _which('npx');
    void addNpxAgent({
      required String id,
      required String name,
      required String availableText,
      required String missingText,
      required String package,
    }) {
      agents.add(
        LocalAgent(
          id: id,
          name: name,
          description: npx != null ? availableText : missingText,
          available: npx != null,
          executable: npx,
          args: ['-y', package],
        ),
      );
    }

    addNpxAgent(
      id: 'claude',
      name: str.t('local.claudeName'),
      availableText: str.t('local.claudeDescription'),
      missingText: str.t('local.claudeUnavailable'),
      package: '@agentclientprotocol/claude-agent-acp@0.115.1',
    );
    addNpxAgent(
      id: 'codex',
      name: str.t('local.codexName'),
      availableText: str.t('local.codexDescription'),
      missingText: str.t('local.codexUnavailable'),
      package: '@agentclientprotocol/codex-acp@2.13.0',
    );

    final kimi = await _which('kimi');
    agents.add(
      LocalAgent(
        id: 'kimi',
        name: str.t('local.kimiName'),
        description: kimi != null
            ? str.t('local.kimiDescription')
            : str.t('local.kimiUnavailable'),
        available: kimi != null,
        executable: kimi,
        args: const ['acp'],
      ),
    );

    return LocalAgentsReport(agents: agents, node: node, dshBin: dshBin);
  }

  /// Resolves a local ACP target to an executable + args.
  static Future<(String, List<String>)?> resolveLocal(
    String target,
    List<String> args, {
    String? cwd,
  }) async {
    final report = await detect();
    final agent = report.byId(target);
    if (agent != null) {
      if (!agent.available || agent.executable == null) return null;
      return (agent.executable!, agent.args);
    }
    final direct = File(target);
    if (await direct.exists()) {
      return (target, args);
    }
    return null;
  }

  static Future<Map<String, String>> processEnvironment() async {
    final node = await _findNode();
    final env = Map<String, String>.from(Platform.environment);
    env['NO_COLOR'] = '1';
    if (node != null) {
      final oldPath = env['PATH'] ?? '';
      env['PATH'] = oldPath.isEmpty
          ? node.binDir
          : '${node.binDir}${Platform.isWindows ? ';' : ':'}$oldPath';
    }
    return env;
  }

  static Future<NodeRuntime?> _findNode() async {
    final candidates = <String>{};

    final which = await _which('node');
    if (which != null) candidates.add(which);

    final home = Platform.environment['HOME'];
    if (home != null) {
      for (final nodeDir in _nvmNodeDirs()) {
        candidates.add(p.join(nodeDir, 'bin', 'node'));
      }
      candidates.add('$home/.local/bin/node');
    }
    candidates.addAll(const ['/opt/homebrew/bin/node', '/usr/local/bin/node']);

    final runtimes = <NodeRuntime>[];
    for (final path in candidates) {
      if (!await File(path).exists()) continue;
      final version = await _run(path, const ['-v']);
      if (version == null) continue;
      final parsed = _parseVersion(version);
      if (parsed == null) continue;
      runtimes.add(
        NodeRuntime(
          path: path,
          version: version.trim(),
          binDir: p.dirname(path),
        ),
      );
    }
    if (runtimes.isEmpty) return null;

    runtimes.sort((a, b) {
      final av = _parseVersion(a.version)!;
      final bv = _parseVersion(b.version)!;
      return _compare(av, bv);
    });
    for (final runtime in runtimes) {
      if (_isSupported(runtime.version)) return runtime;
    }
    return null;
  }

  static String? _findDshBin() {
    final candidates = <String>[];
    final home = Platform.environment['HOME'];
    if (home != null) {
      for (final nodeDir in _nvmNodeDirs()) {
        candidates.add(
          p.join(
            nodeDir,
            'lib',
            'node_modules',
            '@deepseek-ai',
            'dsh',
            'lib',
            'bin.js',
          ),
        );
      }
      candidates.add(
        p.join(
          home,
          '.npm-global',
          'lib',
          'node_modules',
          '@deepseek-ai',
          'dsh',
          'lib',
          'bin.js',
        ),
      );
    }
    candidates.addAll(const [
      '/opt/homebrew/lib/node_modules/@deepseek-ai/dsh/lib/bin.js',
      '/usr/local/lib/node_modules/@deepseek-ai/dsh/lib/bin.js',
    ]);
    for (final path in candidates) {
      if (File(path).existsSync()) return path;
    }
    return null;
  }

  static Future<String?> _which(String name) async {
    try {
      final result = await Process.run('which', [name], runInShell: true);
      if (result.exitCode != 0) return null;
      final path = (result.stdout as String).trim();
      return path.isEmpty ? null : path;
    } on Object {
      // iOS has no Process support, and some platforms have no `which`.
      return null;
    }
  }

  static Future<String?> _run(String executable, List<String> args) async {
    try {
      final result = await Process.run(
        executable,
        args,
        runInShell: false,
      ).timeout(const Duration(seconds: 5));
      if (result.exitCode != 0) return null;
      return (result.stdout as String).trim();
    } on Object {
      return null;
    }
  }

  /// The installed nvm node directories, newest-looking first.
  static List<String> _nvmNodeDirs() {
    final home = Platform.environment['HOME'];
    if (home == null) return const [];
    final root = Directory(p.join(home, '.nvm', 'versions', 'node'));
    if (!root.existsSync()) return const [];
    final List<String> dirs;
    try {
      dirs = root
          .listSync()
          .whereType<Directory>()
          .map((dir) => dir.path)
          .where(
            (path) => RegExp(r'v\d+\.\d+\.\d+$').hasMatch(p.basename(path)),
          )
          .toList();
    } on Object {
      return const [];
    }
    dirs.sort((a, b) {
      final av = _parseVersion(p.basename(a)) ?? const [0, 0, 0];
      final bv = _parseVersion(p.basename(b)) ?? const [0, 0, 0];
      return _compare(av, bv);
    });
    return dirs;
  }

  static List<int>? _parseVersion(String value) {
    final match = RegExp(r'v?(\d+)\.(\d+)\.(\d+)').firstMatch(value);
    if (match == null) return null;
    return [
      int.parse(match.group(1)!),
      int.parse(match.group(2)!),
      int.parse(match.group(3)!),
    ];
  }

  static bool _isSupported(String value) {
    final parsed = _parseVersion(value);
    if (parsed == null) return false;
    final major = parsed[0];
    final minor = parsed[1];
    return major > 24 || (major == 24 && minor >= 9);
  }

  static int _compare(List<int> a, List<int> b) {
    for (var i = 0; i < 3; i++) {
      final diff = b[i] - a[i];
      if (diff != 0) return diff;
    }
    return 0;
  }
}
