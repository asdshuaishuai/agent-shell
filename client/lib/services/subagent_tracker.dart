import '../models/subagent.dart';
import 'acp_domain_events.dart';
import 'acp_session.dart';

/// Turns ACP tool calls that represent delegated work into a small,
/// UI-ready subagent timeline.
///
/// ACP has no standard subagent event. Claude Code / Codex / dsh all expose
/// delegation as a tool call (`Task`, `Agent`, `delegate`, ...), so detection
/// stays here instead of leaking heuristics into the page or the widgets.
class SubagentTracker {
  static const _maxEntries = 50;
  final Map<String, SubagentInfo> _byId = {};
  List<SubagentInfo>? _sorted;

  List<SubagentInfo> get items => _sorted ??= _computeItems();

  List<SubagentInfo> _computeItems() {
    final values = _byId.values.toList(growable: false);
    values.sort((a, b) {
      final byStatus = _rank(a.status).compareTo(_rank(b.status));
      if (byStatus != 0) return byStatus;
      return (b.updatedAt ?? DateTime(0)).compareTo(a.updatedAt ?? DateTime(0));
    });
    return values;
  }

  bool contains(String toolCallId) => _byId.containsKey(toolCallId);

  void clear() {
    _byId.clear();
    _sorted = null;
  }

  /// Returns true when this call changed a tracked subagent.
  bool apply(AcpToolCall call) {
    final input = _asMap(call.rawInput);
    final previous = _byId[call.toolCallId];
    // A status-only ToolCallUpdate may omit kind/rawInput; keep tracking it
    // once the original call identified this id as a subagent.
    if (previous == null && !_looksLikeSubagent(call, input)) return false;

    final output = _outputText(call);
    final description = _string(input?['description']);
    final agentType =
        _string(input?['subagent_type']) ??
        _string(input?['subagentType']) ??
        _string(input?['agent_type']) ??
        _string(input?['agentType']);
    final prompt = _string(input?['prompt']) ?? _string(input?['task']);
    final model = _string(input?['model']) ?? _string(input?['modelId']);
    final title =
        description ??
        agentType ??
        previous?.title ??
        (call.title.trim().isEmpty ? 'Subagent' : call.title.trim());
    final update = SubagentInfo(
      id: call.toolCallId,
      title: title,
      status: call.status.isEmpty
          ? previous?.status ?? SubagentStatus.pending
          : SubagentInfo.statusFrom(call.status),
      description: description,
      prompt: prompt,
      output: output,
      model: model,
      agentType: agentType,
      kind: call.kind,
      updatedAt: DateTime.now(),
    );
    _byId[call.toolCallId] = previous == null
        ? update
        : previous.copyWith(
            title: update.title,
            status: update.status,
            description: update.description,
            prompt: update.prompt,
            output: update.output,
            model: update.model,
            agentType: update.agentType,
            kind: update.kind ?? previous.kind,
            updatedAt: update.updatedAt,
          );
    _sorted = null;
    _prune();
    return true;
  }

  /// Applies an ACP v2 child-session announcement or patch. Omitted fields
  /// keep their stored value; explicit null clears the reported value.
  bool applySession(AcpDomainSubagentUpdate update) {
    final previous = _byId[update.childSessionId];
    final raw = update.raw;
    final state = raw.containsKey('state') ? update.state : previous?.state;
    final title = raw.containsKey('title')
        ? update.title ?? 'Subagent'
        : previous?.title ?? 'Subagent';
    _byId[update.childSessionId] = SubagentInfo(
      id: update.childSessionId,
      title: title,
      status: raw.containsKey('state')
          ? _sessionStatus(state)
          : previous?.status ?? SubagentStatus.pending,
      description: raw.containsKey('description')
          ? update.description
          : previous?.description,
      prompt: previous?.prompt,
      output: previous?.output,
      model: previous?.model,
      agentType: previous?.agentType,
      kind: previous?.kind,
      sessionId: update.childSessionId,
      state: state,
      cwd: raw.containsKey('cwd') ? update.cwd : previous?.cwd,
      additionalDirectories: raw.containsKey('additionalDirectories')
          ? update.additionalDirectories
          : previous?.additionalDirectories,
      capabilities: raw.containsKey('capabilities')
          ? update.capabilities
          : previous?.capabilities,
      updatedAt: DateTime.now(),
    );
    _sorted = null;
    _prune();
    return true;
  }

  static SubagentStatus _sessionStatus(Map<String, dynamic>? state) {
    if (state?['stopReason'] == 'error') return SubagentStatus.failed;
    return switch (state?['state']) {
      'running' => SubagentStatus.running,
      'idle' => SubagentStatus.completed,
      _ => SubagentStatus.pending,
    };
  }

  void _prune() {
    if (_byId.length <= _maxEntries) return;
    final candidates = _byId.values.toList()
      ..sort((a, b) {
        final runningA = a.status == SubagentStatus.running ? 1 : 0;
        final runningB = b.status == SubagentStatus.running ? 1 : 0;
        if (runningA != runningB) return runningA.compareTo(runningB);
        return (a.updatedAt ?? DateTime(0)).compareTo(
          b.updatedAt ?? DateTime(0),
        );
      });
    for (final item in candidates) {
      if (_byId.length <= _maxEntries) break;
      _byId.remove(item.id);
    }
  }

  static int _rank(SubagentStatus status) => switch (status) {
    SubagentStatus.running => 0,
    SubagentStatus.pending => 1,
    SubagentStatus.failed => 2,
    SubagentStatus.completed => 3,
  };

  static bool _looksLikeSubagent(
    AcpToolCall call,
    Map<String, dynamic>? input,
  ) {
    final kind = (call.kind ?? '').toLowerCase();
    if (kind == 'task' ||
        kind == 'agent' ||
        kind == 'subagent' ||
        kind == 'delegate') {
      return true;
    }
    if (input != null &&
        (input.containsKey('subagent_type') ||
            input.containsKey('subagentType') ||
            input.containsKey('agent_type') ||
            input.containsKey('agentType'))) {
      return true;
    }
    final title = call.title.toLowerCase();
    final delegateTitle =
        title.contains('subagent') ||
        title.contains('delegate') ||
        title.contains('agent');
    if (delegateTitle &&
        input != null &&
        (input.containsKey('prompt') || input.containsKey('description'))) {
      return true;
    }
    return false;
  }

  static Map<String, dynamic>? _asMap(Object? value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return value.cast<String, dynamic>();
    return null;
  }

  static String? _string(Object? value) {
    if (value is String) {
      final text = value.trim();
      return text.isEmpty ? null : text;
    }
    return null;
  }

  static String? _outputText(AcpToolCall call) {
    if (call.texts.isNotEmpty) return call.texts.join('\n\n');
    final raw = call.rawOutput;
    if (raw is String) {
      final text = raw.trim();
      return text.isEmpty ? null : text;
    }
    if (raw is Map) {
      for (final key in ['text', 'result', 'output', 'content', 'message']) {
        final value = raw[key];
        if (value is String && value.trim().isNotEmpty) return value.trim();
      }
    }
    return null;
  }
}
