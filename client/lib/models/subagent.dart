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
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  static SubagentStatus statusFrom(String? status) => switch (status) {
    'completed' => SubagentStatus.completed,
    'failed' || 'error' => SubagentStatus.failed,
    'inProgress' || 'running' => SubagentStatus.running,
    _ => SubagentStatus.pending,
  };
}
