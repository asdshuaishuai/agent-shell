import 'acp_session.dart';

enum AcpMessageRole { user, agent, thought, session }

/// A v2 message upsert. [contentProvided] distinguishes an omitted content
/// field from an explicit null or empty replacement.
class AcpMessageUpsert extends AcpEvent {
  const AcpMessageUpsert({
    required this.sessionId,
    required this.messageId,
    required this.role,
    required this.content,
    required this.contentProvided,
    this.meta,
    this.senderSessionId,
    this.recipientSessionId,
    this.senderMessageId,
    this.recipientMessageId,
  });

  final String sessionId;
  final String messageId;
  final AcpMessageRole role;
  final List<Map<String, dynamic>> content;
  final bool contentProvided;
  final Map<String, dynamic>? meta;
  final String? senderSessionId;
  final String? recipientSessionId;
  final String? senderMessageId;
  final String? recipientMessageId;
}

class AcpMessageChunk extends AcpEvent {
  const AcpMessageChunk({
    required this.sessionId,
    required this.messageId,
    required this.role,
    required this.content,
    this.meta,
  });

  final String sessionId;
  final String messageId;
  final AcpMessageRole role;
  final Map<String, dynamic> content;
  final Map<String, dynamic>? meta;
}

class AcpStateUpdate extends AcpEvent {
  const AcpStateUpdate({
    required this.sessionId,
    required this.state,
    this.stopReason,
    this.background,
    this.meta,
  });

  final String sessionId;
  final String state;

  /// Null means the agent did not report a stop reason.
  final String? stopReason;

  /// Null means background work was not reported; an empty list means the
  /// agent reported that no background work is running.
  final List<Map<String, dynamic>>? background;
  final Map<String, dynamic>? meta;
}

class AcpToolCallUpsert extends AcpEvent {
  const AcpToolCallUpsert({
    required this.sessionId,
    required this.toolCallId,
    required this.raw,
    this.name,
    this.title,
    this.kind,
    this.status,
    this.content,
    this.contentProvided = false,
    this.locations,
    this.rawInput,
    this.rawOutput,
    this.capabilities,
    this.meta,
  });

  final String sessionId;
  final String toolCallId;
  final Map<String, dynamic> raw;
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
  final Map<String, dynamic>? meta;
}

class AcpToolCallContentChunk extends AcpEvent {
  const AcpToolCallContentChunk({
    required this.sessionId,
    required this.toolCallId,
    required this.content,
    this.meta,
  });

  final String sessionId;
  final String toolCallId;
  final Map<String, dynamic> content;
  final Map<String, dynamic>? meta;
}

class AcpTerminalUpdate extends AcpEvent {
  const AcpTerminalUpdate({
    required this.sessionId,
    required this.terminalId,
    required this.raw,
    this.command,
    this.cwd,
    this.output,
    this.outputProvided = false,
    this.exitStatus,
    this.exitStatusProvided = false,
    this.size,
    this.capabilities,
    this.meta,
  });

  final String sessionId;
  final String terminalId;
  final Map<String, dynamic> raw;
  final String? command;
  final String? cwd;

  /// A replacement snapshot, decoded from the independently base64-encoded
  /// `output.data` field. Null with [outputProvided] true clears the snapshot.
  final List<int>? output;
  final bool outputProvided;
  final Map<String, dynamic>? exitStatus;
  final bool exitStatusProvided;
  final Map<String, dynamic>? size;
  final Map<String, dynamic>? capabilities;
  final Map<String, dynamic>? meta;
}

class AcpTerminalOutputChunk extends AcpEvent {
  const AcpTerminalOutputChunk({
    required this.sessionId,
    required this.terminalId,
    required this.data,
    this.meta,
  });

  final String sessionId;
  final String terminalId;
  final List<int> data;
  final Map<String, dynamic>? meta;
}

class AcpPlanUpdate extends AcpEvent {
  const AcpPlanUpdate({
    required this.sessionId,
    required this.planId,
    required this.type,
    this.entries,
    this.markdown,
    this.path,
    this.meta,
  });

  final String sessionId;
  final String planId;
  final String type;
  final List<AcpPlanEntry>? entries;
  final String? markdown;
  final String? path;
  final Map<String, dynamic>? meta;
}

class AcpPlanRemoved extends AcpEvent {
  const AcpPlanRemoved({
    required this.sessionId,
    required this.planId,
    this.meta,
  });

  final String sessionId;
  final String planId;
  final Map<String, dynamic>? meta;
}

class AcpSessionInfoUpdate extends AcpEvent {
  const AcpSessionInfoUpdate({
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

class AcpReplayComplete extends AcpEvent {
  const AcpReplayComplete(this.sessionId);

  final String sessionId;
}

class AcpSubagentUpdate extends AcpEvent {
  const AcpSubagentUpdate({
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
}

class AcpAvailableCommandsUpdate extends AcpEvent {
  const AcpAvailableCommandsUpdate({
    required this.sessionId,
    required this.commands,
    this.meta,
  });

  final String sessionId;
  final List<Map<String, dynamic>> commands;
  final Map<String, dynamic>? meta;
}

class AcpCompactionUpdate extends AcpEvent {
  const AcpCompactionUpdate({
    required this.sessionId,
    required this.compactionId,
    required this.raw,
  });

  final String sessionId;
  final String compactionId;
  final Map<String, dynamic> raw;
}

class AcpCompactionSummaryChunk extends AcpEvent {
  const AcpCompactionSummaryChunk({
    required this.sessionId,
    required this.compactionId,
    required this.content,
  });

  final String sessionId;
  final String compactionId;
  final Map<String, dynamic> content;
}

class AcpAuthStatusUpdate extends AcpEvent {
  const AcpAuthStatusUpdate(this.raw);

  final Map<String, dynamic> raw;
}

class AcpPromptAccepted extends AcpEvent {
  const AcpPromptAccepted(this.messageId);

  /// Preview agents have returned both a message ID and an empty result. The
  /// adapter accepts both shapes and exposes the ID when one was returned.
  final String? messageId;
}

class AcpV2PermissionRequest extends AcpEvent {
  const AcpV2PermissionRequest({
    required this.id,
    required this.sessionId,
    required this.title,
    required this.options,
    this.description,
    this.subject,
  });

  final String id;
  final String sessionId;
  final String title;
  final String? description;
  final Map<String, dynamic>? subject;
  final List<AcpPermissionOption> options;
}

class AcpV2UnknownUpdate extends AcpEvent {
  const AcpV2UnknownUpdate({required this.sessionId, required this.raw});

  final String sessionId;
  final Map<String, dynamic> raw;
}

class AcpV2SessionInfo {
  const AcpV2SessionInfo({
    required this.sessionId,
    required this.cwd,
    this.additionalDirectories = const [],
    this.title,
    this.updatedAt,
    this.meta,
  });

  final String sessionId;
  final String cwd;
  final List<String> additionalDirectories;
  final String? title;
  final String? updatedAt;
  final Map<String, dynamic>? meta;
}

class AcpV2SessionList {
  const AcpV2SessionList({required this.sessions, this.nextCursor});

  final List<AcpV2SessionInfo> sessions;
  final String? nextCursor;
}

class AcpV2AuthMethod {
  const AcpV2AuthMethod({
    required this.methodId,
    required this.name,
    required this.type,
    this.description,
    this.raw,
  });

  final String methodId;
  final String name;
  final String type;
  final String? description;
  final Map<String, dynamic>? raw;
}
