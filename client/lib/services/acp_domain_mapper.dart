import 'acp_domain_events.dart';
import 'acp_session.dart';
import 'acp_v2_events.dart';

/// Converts protocol events into the model shared by ACP v1, ACP v2 and the
/// workbench. Unknown events remain available to adapters that understand them.
AcpDomainEvent mapAcpDomainEvent(AcpEvent event) {
  switch (event) {
    case AcpConnected():
      return AcpDomainConnected(event.sessionId);
    case AcpDisconnected():
      return const AcpDomainDisconnected();
    case AcpTextChunk():
      return AcpDomainMessageChunk(
        role: AcpDomainMessageRole.agent,
        content: {'type': 'text', 'text': event.text},
      );
    case AcpUserText():
      return AcpDomainMessageChunk(
        role: AcpDomainMessageRole.user,
        content: {'type': 'text', 'text': event.text},
      );
    case AcpThoughtChunk():
      return AcpDomainMessageChunk(
        role: AcpDomainMessageRole.thought,
        content: {'type': 'text', 'text': event.text},
      );
    case AcpImage():
      return AcpDomainMessageChunk(
        role: AcpDomainMessageRole.agent,
        content: _imageContent(event),
      );
    case AcpResource():
      return AcpDomainMessageChunk(
        role: AcpDomainMessageRole.agent,
        content: _resourceContent(event),
      );
    case AcpToolCall():
      return _mapV1ToolCall(event);
    case AcpPlan():
      return AcpDomainPlanUpdate(
        type: 'items',
        entries: _normalizeEntries(event.entries),
      );
    case AcpTurnUsage():
      return AcpDomainTurnUsage(
        inputTokens: event.inputTokens,
        outputTokens: event.outputTokens,
        totalTokens: event.totalTokens,
        cachedReadTokens: event.cachedReadTokens,
        cachedWriteTokens: event.cachedWriteTokens,
        thoughtTokens: event.thoughtTokens,
      );
    case AcpA2ui():
      return AcpDomainA2ui(event.messages);
    case AcpUsage():
      return AcpDomainUsage(used: event.used, size: event.size);
    case AcpNotice():
      return AcpDomainNotice(event.message);
    case AcpPermissionRequest():
      return AcpDomainPermissionRequest(
        id: event.id,
        title: event.toolName,
        toolName: event.toolName,
        options: event.options,
      );
    case AcpTurnEnd():
      return const AcpDomainStateUpdate(
        state: AcpDomainSessionState.idle,
        rawState: 'idle',
      );
    case AcpPermissionClosed():
      return AcpDomainPermissionClosed(event.id);
    case AcpSettings():
      return AcpDomainSettings(event);
    case AcpFailure():
      return AcpDomainFailure(event.message);
    case AcpMessageUpsert():
      return AcpDomainMessageUpsert(
        sessionId: event.sessionId,
        messageId: event.messageId,
        role: _messageRole(event.role),
        content: event.content,
        contentProvided: event.contentProvided,
        meta: event.meta,
        senderSessionId: event.senderSessionId,
        recipientSessionId: event.recipientSessionId,
        senderMessageId: event.senderMessageId,
        recipientMessageId: event.recipientMessageId,
      );
    case AcpMessageChunk():
      return AcpDomainMessageChunk(
        sessionId: event.sessionId,
        messageId: event.messageId,
        role: _messageRole(event.role),
        content: event.content,
        meta: event.meta,
      );
    case AcpStateUpdate():
      return AcpDomainStateUpdate(
        sessionId: event.sessionId,
        state: _sessionState(event.state),
        rawState: event.state,
        stopReason: event.stopReason,
        background: event.background,
        meta: event.meta,
      );
    case AcpToolCallUpsert():
      return _mapV2ToolCall(event);
    case AcpToolCallContentChunk():
      return AcpDomainToolContentChunk(
        sessionId: event.sessionId,
        toolCallId: event.toolCallId,
        content: event.content,
        meta: event.meta,
      );
    case AcpTerminalUpdate():
      return AcpDomainTerminalUpdate(
        sessionId: event.sessionId,
        terminalId: event.terminalId,
        command: event.command,
        cwd: event.cwd,
        output: event.output,
        outputProvided: event.outputProvided,
        exitStatus: event.exitStatus,
        exitStatusProvided: event.exitStatusProvided,
        size: event.size,
        capabilities: event.capabilities,
        meta: event.meta,
        raw: event.raw,
      );
    case AcpTerminalOutputChunk():
      return AcpDomainTerminalOutputChunk(
        sessionId: event.sessionId,
        terminalId: event.terminalId,
        data: event.data,
        meta: event.meta,
      );
    case AcpPlanUpdate():
      return AcpDomainPlanUpdate(
        sessionId: event.sessionId,
        planId: event.planId,
        type: event.type,
        entries: event.entries == null
            ? null
            : _normalizeEntries(event.entries!),
        markdown: event.markdown,
        path: event.path,
        meta: event.meta,
      );
    case AcpPlanRemoved():
      return AcpDomainPlanRemoved(
        sessionId: event.sessionId,
        planId: event.planId,
        meta: event.meta,
      );
    case AcpSessionInfoUpdate():
      return AcpDomainSessionInfoUpdate(
        sessionId: event.sessionId,
        raw: event.raw,
        title: event.title,
        updatedAt: event.updatedAt,
        meta: event.meta,
      );
    case AcpReplayComplete():
      return AcpDomainReplayComplete(event.sessionId);
    case AcpSubagentUpdate():
      return AcpDomainSubagentUpdate(
        parentSessionId: event.parentSessionId,
        childSessionId: event.childSessionId,
        raw: event.raw,
        title: event.title,
        description: event.description,
        capabilities: event.capabilities,
        state: event.state,
        cwd: event.cwd,
        additionalDirectories: event.additionalDirectories,
        meta: event.meta,
      );
    case AcpPromptAccepted():
      return AcpDomainPromptAccepted(event.messageId);
    case AcpV2PermissionRequest():
      return AcpDomainPermissionRequest(
        id: event.id,
        sessionId: event.sessionId,
        title: event.title,
        description: event.description,
        subject: event.subject,
        options: event.options,
      );
    default:
      return AcpDomainPassthrough(event);
  }
}

extension AgentSessionDomainEvents on AgentSession {
  Stream<AcpDomainEvent> get domainEvents => events.map(mapAcpDomainEvent);

  List<AcpDomainEvent> takeEarlyDomainEvents() => [
    for (final event in takeEarlyEvents()) mapAcpDomainEvent(event),
  ];
}

AcpDomainMessageRole _messageRole(AcpMessageRole role) => switch (role) {
  AcpMessageRole.user => AcpDomainMessageRole.user,
  AcpMessageRole.agent => AcpDomainMessageRole.agent,
  AcpMessageRole.thought => AcpDomainMessageRole.thought,
  AcpMessageRole.session => AcpDomainMessageRole.session,
};

AcpDomainSessionState _sessionState(String state) => switch (state) {
  'idle' => AcpDomainSessionState.idle,
  'running' => AcpDomainSessionState.running,
  'requires_action' || 'requiresAction' => AcpDomainSessionState.requiresAction,
  _ => AcpDomainSessionState.unknown,
};

List<AcpPlanEntry> _normalizeEntries(List<AcpPlanEntry> entries) => [
  for (final entry in entries)
    AcpPlanEntry(
      content: entry.content,
      status: normalizeAcpStatus(entry.status),
      priority: entry.priority,
    ),
];

Map<String, dynamic> _imageContent(AcpImage image) => {
  'type': 'image',
  'data': image.data,
  'mimeType': image.mimeType,
  if (image.uri != null) 'uri': image.uri,
};

Map<String, dynamic> _resourceContent(AcpResource resource) => {
  'type': 'resource_link',
  'name': resource.name,
  'uri': resource.uri,
  if (resource.mimeType != null) 'mimeType': resource.mimeType,
  if (resource.description != null) 'description': resource.description,
  if (resource.size != null) 'size': resource.size,
};

AcpDomainToolCallUpdate _mapV1ToolCall(AcpToolCall event) {
  final content = <Map<String, dynamic>>[
    for (final diff in event.diffs)
      {
        'type': 'diff',
        'path': diff.path,
        if (diff.oldText != null) 'oldText': diff.oldText,
        'newText': diff.newText,
      },
    for (final text in event.texts)
      {
        'type': 'content',
        'content': {'type': 'text', 'text': text},
      },
    for (final image in event.images)
      {'type': 'content', 'content': _imageContent(image)},
    for (final resource in event.resources)
      {'type': 'content', 'content': _resourceContent(resource)},
  ];
  final hasContent = event.contentProvided || content.isNotEmpty;
  return AcpDomainToolCallUpdate(
    sessionId: null,
    toolCallId: event.toolCallId,
    title: event.partial && event.title.isEmpty ? null : event.title,
    kind: event.kind,
    status: event.status.isEmpty ? null : normalizeAcpStatus(event.status),
    content: hasContent ? content : null,
    contentProvided: hasContent,
    rawInput: event.rawInput,
    rawOutput: event.rawOutput,
    diffs: [
      for (final diff in event.diffs)
        AcpDomainDiff(
          raw: {
            'type': 'diff',
            'path': diff.path,
            if (diff.oldText != null) 'oldText': diff.oldText,
            'newText': diff.newText,
          },
          path: diff.path,
          oldText: diff.oldText,
          newText: diff.newText,
        ),
    ],
    partial: event.partial,
    raw: {
      'toolCallId': event.toolCallId,
      'title': event.title,
      'status': event.status,
      if (event.kind != null) 'kind': event.kind,
      if (event.rawInput != null) 'rawInput': event.rawInput,
      if (event.rawOutput != null) 'rawOutput': event.rawOutput,
    },
  );
}

AcpDomainToolCallUpdate _mapV2ToolCall(AcpToolCallUpsert event) {
  final content = event.content;
  return AcpDomainToolCallUpdate(
    sessionId: event.sessionId,
    toolCallId: event.toolCallId,
    name: event.name,
    title: event.title,
    kind: event.kind,
    status: event.status == null ? null : normalizeAcpStatus(event.status!),
    content: content,
    contentProvided: event.contentProvided,
    locations: event.locations,
    rawInput: event.rawInput,
    rawOutput: event.rawOutput,
    capabilities: event.capabilities,
    diffs: [
      for (final item in content ?? const <Map<String, dynamic>>[])
        if (item['type'] == 'diff') acpDomainDiffFromMap(item),
    ],
    meta: event.meta,
    raw: event.raw,
  );
}

AcpDomainDiff acpDomainDiffFromMap(Map<String, dynamic> raw) {
  final changes = raw['changes'];
  final normalizedChanges = changes is List
      ? [
          for (final change in changes)
            if (change is Map) Map<String, dynamic>.from(change),
        ]
      : null;
  final firstPath = normalizedChanges?.firstOrNull?['path'];
  return AcpDomainDiff(
    raw: raw,
    path: _string(raw['path']) ?? _string(firstPath),
    oldText: _string(raw['oldText']),
    newText: _string(raw['newText']),
    changes: normalizedChanges,
    patch: _string(raw['patch']),
  );
}

String? _string(Object? value) => value is String ? value : null;
