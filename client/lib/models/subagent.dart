enum SubagentStatus { pending, running, completed, failed }

/// One delegated child agent, derived from an ACP tool call.
///
/// ACP has no dedicated subagent event, so the tracker keeps the tool call id
/// and the useful fields agents put in `rawInput` / `rawOutput`.
class SubagentInfo {
  const SubagentInfo({
    required this.id,
    required this.title,
    required this.status,
    this.description,
    this.prompt,
    this.output,
    this.model,
    this.agentType,
    this.kind,
    this.sessionId,
    this.state,
    this.cwd,
    this.additionalDirectories,
    this.capabilities,
    this.updatedAt,
  });

  final String id;
  final String title;
  final SubagentStatus status;
  final String? description;
  final String? prompt;
  final String? output;
  final String? model;
  final String? agentType;
  final String? kind;
  final String? sessionId;
  final Map<String, dynamic>? state;
  final String? cwd;
  final List<String>? additionalDirectories;
  final Map<String, dynamic>? capabilities;
  final DateTime? updatedAt;

  SubagentInfo copyWith({
    String? title,
    SubagentStatus? status,
    String? description,
    String? prompt,
    String? output,
    String? model,
    String? agentType,
    String? kind,
    String? sessionId,
    Map<String, dynamic>? state,
    String? cwd,
    List<String>? additionalDirectories,
    Map<String, dynamic>? capabilities,
    DateTime? updatedAt,
  }) {
    return SubagentInfo(
      id: id,
      title: title ?? this.title,
      status: status ?? this.status,
      description: description ?? this.description,
      prompt: prompt ?? this.prompt,
      output: output ?? this.output,
      model: model ?? this.model,
      agentType: agentType ?? this.agentType,
      kind: kind ?? this.kind,
      sessionId: sessionId ?? this.sessionId,
      state: state ?? this.state,
      cwd: cwd ?? this.cwd,
      additionalDirectories:
          additionalDirectories ?? this.additionalDirectories,
      capabilities: capabilities ?? this.capabilities,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static SubagentStatus statusFrom(String? status) => switch (status) {
    'completed' => SubagentStatus.completed,
    'failed' || 'error' => SubagentStatus.failed,
    'inProgress' || 'in_progress' || 'running' => SubagentStatus.running,
    _ => SubagentStatus.pending,
  };
}
