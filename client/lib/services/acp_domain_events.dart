import 'acp_session.dart';

/// Protocol-independent events consumed by the workbench.
///
/// ACP v1 has no message IDs and streams text chunks. ACP v2 adds stable
/// message/tool/terminal IDs and full-replacement snapshots. The domain model
/// keeps both shapes without forcing v1 agents to invent identifiers.
abstract class AcpDomainEvent {
  const AcpDomainEvent();
}

enum AcpDomainMessageRole { user, agent, thought, session }

class AcpDomainMessageUpsert extends AcpDomainEvent {
  const AcpDomainMessageUpsert({
    required this.role,
    required this.content,
    required this.contentProvided,
    this.sessionId,
    this.messageId,
    this.meta,
    this.senderSessionId,
    this.recipientSessionId,
    this.senderMessageId,
    this.recipientMessageId,
  });

  final AcpDomainMessageRole role;
  final List<Map<String, dynamic>> content;

  /// False means the update did not carry `content`; true includes explicit
  /// null/empty replacements.
  final bool contentProvided;
  final String? sessionId;
  final String? messageId;
  final Map<String, dynamic>? meta;
  final String? senderSessionId;
  final String? recipientSessionId;
  final String? senderMessageId;
  final String? recipientMessageId;
}

class AcpDomainMessageChunk extends AcpDomainEvent {
  const AcpDomainMessageChunk({
    required this.role,
    required this.content,
    this.sessionId,
    this.messageId,
    this.meta,
  });

  final AcpDomainMessageRole role;
  final Map<String, dynamic> content;
  final String? sessionId;
  final String? messageId;
  final Map<String, dynamic>? meta;
}

enum AcpDomainSessionState { idle, running, requiresAction, unknown }

class AcpDomainStateUpdate extends AcpDomainEvent {
  const AcpDomainStateUpdate({
    required this.state,
    required this.rawState,
    this.sessionId,
    this.stopReason,
    this.background,
    this.meta,
  });

  final AcpDomainSessionState state;
  final String rawState;
  final String? sessionId;
  final String? stopReason;

  /// Null means the agent did not report background work. An empty list is an
  /// explicit report that no background work remains.
  final List<Map<String, dynamic>>? background;
  final Map<String, dynamic>? meta;
}

/// A structured file change. V1 supplies old/new text; v2 supplies `changes`
/// and may additionally supply a unified `patch`.
class AcpDomainDiff {
  const AcpDomainDiff({
    required this.raw,
    this.path,
    this.oldText,
    this.newText,
    this.changes,
    this.patch,
  });

  final Map<String, dynamic> raw;
  final String? path;
  final String? oldText;
  final String? newText;
  final List<Map<String, dynamic>>? changes;
  final String? patch;
}

class AcpDomainToolCallUpdate extends AcpDomainEvent {
  const AcpDomainToolCallUpdate({
    required this.toolCallId,
    required this.contentProvided,
    required this.diffs,
    this.sessionId,
    this.name,
    this.title,
    this.kind,
    this.status,
    this.content,
    this.locations,
    this.rawInput,
    this.rawOutput,
    this.capabilities,
    this.partial = false,
    this.meta,
    this.raw,
  });

  final String? sessionId;
  final String toolCallId;
  final String? name;
  final String? title;
  final String? kind;
  final String? status;
  final List<Map<String, dynamic>>? content;
  final bool contentProvided;
  final List<Map<String, dynamic>>? locations;
  final Object? rawInput;
  final Object? rawOutput;
  final Map<String, dynamic>? capabilities;
  final List<AcpDomainDiff> diffs;

  /// V1 partial updates omit fields instead of sending explicit nulls.
  final bool partial;
  final Map<String, dynamic>? meta;
  final Map<String, dynamic>? raw;
}

class AcpDomainToolContentChunk extends AcpDomainEvent {
  const AcpDomainToolContentChunk({
    required this.toolCallId,
    required this.content,
    this.sessionId,
    this.meta,
  });

  final String? sessionId;
  final String toolCallId;
  final Map<String, dynamic> content;
  final Map<String, dynamic>? meta;
}

class AcpDomainTerminalUpdate extends AcpDomainEvent {
  const AcpDomainTerminalUpdate({
    required this.terminalId,
    required this.outputProvided,
    required this.exitStatusProvided,
    this.sessionId,
    this.command,
    this.cwd,
    this.output,
    this.exitStatus,
    this.size,
    this.capabilities,
    this.meta,
    this.raw = const {},
  });

  final String? sessionId;
  final String terminalId;
  final String? command;
  final String? cwd;
  final List<int>? output;
  final bool outputProvided;
  final Map<String, dynamic>? exitStatus;
  final bool exitStatusProvided;
  final Map<String, dynamic>? size;
  final Map<String, dynamic>? capabilities;
  final Map<String, dynamic>? meta;
  final Map<String, dynamic> raw;
}

class AcpDomainTerminalOutputChunk extends AcpDomainEvent {
  const AcpDomainTerminalOutputChunk({
    required this.terminalId,
    required this.data,
    this.sessionId,
    this.meta,
  });

  final String? sessionId;
  final String terminalId;
  final List<int> data;
  final Map<String, dynamic>? meta;
}

class AcpDomainPlanUpdate extends AcpDomainEvent {
  const AcpDomainPlanUpdate({
    required this.type,
    this.sessionId,
    this.planId,
    this.entries,
    this.markdown,
    this.path,
    this.meta,
  });

  final String? sessionId;

  /// Null for the single implicit v1 plan.
  final String? planId;
  final String type;
  final List<AcpPlanEntry>? entries;
  final String? markdown;
  final String? path;
  final Map<String, dynamic>? meta;
}

class AcpDomainPlanRemoved extends AcpDomainEvent {
  const AcpDomainPlanRemoved({required this.planId, this.sessionId, this.meta});

  final String? sessionId;
  final String planId;
  final Map<String, dynamic>? meta;
}

class AcpDomainPermissionRequest extends AcpDomainEvent {
  const AcpDomainPermissionRequest({
    required this.id,
    required this.title,
    required this.options,
    this.sessionId,
    this.toolName,
    this.description,
    this.subject,
  });

  final String id;
  final String? sessionId;
  final String title;
  final String? toolName;
  final String? description;
  final Map<String, dynamic>? subject;
  final List<AcpPermissionOption> options;
}

class AcpDomainPermissionClosed extends AcpDomainEvent {
  const AcpDomainPermissionClosed(this.id);

  final String id;
}

class AcpDomainSessionInfoUpdate extends AcpDomainEvent {
  const AcpDomainSessionInfoUpdate({
    required this.sessionId,
    required this.raw,
    this.title,
    this.updatedAt,
    this.meta,
  });

  final String sessionId;
  final Map<String, dynamic> raw;
  final String? title;
  final String? updatedAt;
  final Map<String, dynamic>? meta;
}

class AcpDomainSubagentUpdate extends AcpDomainEvent {
  const AcpDomainSubagentUpdate({
    required this.parentSessionId,
    required this.childSessionId,
    required this.raw,
    this.title,
    this.description,
    this.capabilities,
    this.state,
    this.cwd,
    this.additionalDirectories,
    this.meta,
  });

  final String parentSessionId;
  final String childSessionId;
  final Map<String, dynamic> raw;
  final String? title;
  final String? description;
  final Map<String, dynamic>? capabilities;
  final Map<String, dynamic>? state;
  final String? cwd;
  final List<String>? additionalDirectories;
  final Map<String, dynamic>? meta;

  String? get normalizedState {
    final value = state?['state'];
    return value is String ? normalizeAcpStatus(value) : null;
  }
}

class AcpDomainReplayComplete extends AcpDomainEvent {
  const AcpDomainReplayComplete(this.sessionId);

  final String sessionId;
}

class AcpDomainPromptAccepted extends AcpDomainEvent {
  const AcpDomainPromptAccepted(this.messageId);

  final String? messageId;
}

class AcpDomainConnected extends AcpDomainEvent {
  const AcpDomainConnected(this.sessionId);

  final String sessionId;
}

class AcpDomainDisconnected extends AcpDomainEvent {
  const AcpDomainDisconnected();
}

class AcpDomainFailure extends AcpDomainEvent {
  const AcpDomainFailure(this.message);

  final String message;
}

class AcpDomainSettings extends AcpDomainEvent {
  const AcpDomainSettings(this.settings);

  final AcpSettings settings;
}

class AcpDomainUsage extends AcpDomainEvent {
  const AcpDomainUsage({required this.used, required this.size});

  final int used;
  final int size;
}

class AcpDomainTurnUsage extends AcpDomainEvent {
  const AcpDomainTurnUsage({
    required this.inputTokens,
    required this.outputTokens,
    required this.totalTokens,
    this.cachedReadTokens,
    this.cachedWriteTokens,
    this.thoughtTokens,
  });

  final int inputTokens;
  final int outputTokens;
  final int totalTokens;
  final int? cachedReadTokens;
  final int? cachedWriteTokens;
  final int? thoughtTokens;
}

class AcpDomainA2ui extends AcpDomainEvent {
  const AcpDomainA2ui(this.messages);

  final List<Map<String, dynamic>> messages;
}

class AcpDomainNotice extends AcpDomainEvent {
  const AcpDomainNotice(this.message);

  final String message;
}

/// Updates that do not yet have a dedicated workbench representation. Keeping
/// the original event makes the mapper forward-compatible with new ACP updates.
class AcpDomainPassthrough extends AcpDomainEvent {
  const AcpDomainPassthrough(this.event);

  final AcpEvent event;
}

/// ACP wire statuses use snake_case while the existing workbench uses
/// lowerCamelCase. Normalize at the protocol boundary.
String normalizeAcpStatus(String value) => switch (value) {
  'in_progress' => 'inProgress',
  'requires_action' => 'requiresAction',
  'waiting_for_approval' => 'waitingForApproval',
  _ => value,
};
