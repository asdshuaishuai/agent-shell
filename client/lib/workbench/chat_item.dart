import 'package:a2ui_core/a2ui_core.dart';
import 'package:a2ui_flutter/a2ui_flutter.dart';

import '../services/acp_domain_events.dart';
import '../services/acp_session.dart';

/// What one entry of a conversation is.
enum ChatItemKind {
  user,
  agent,
  thought,
  system,
  notice,
  tool,
  plan,
  a2ui,
  permission,
  error,
  image,
  resource,
  terminal,
  background,
}

/// One entry of a task's transcript.
///
/// An entry is updated in place while the agent streams into it and while a
/// tool call is completed, so the transcript keeps its identity.
class ChatItem {
  ChatItem({
    required this.kind,
    this.text = '',
    this.toolId,
    this.title,
    this.status,
    this.toolKind,
    this.rawInput,
    this.rawOutput,
    this.diffs = const [],
    this.toolTexts = const [],
    this.plan = const [],
    this.images = const [],
    this.resources = const [],
    this.surface,
    this.permission,
    this.domainPermission,
    this.image,
    this.resource,
    this.messageId,
    this.messageContent,
    this.planId,
    this.structuredDiffs = const [],
    this.toolContent,
    this.terminalId,
    this.terminalCommand,
    this.terminalCwd,
    this.terminalOutput,
    this.terminalExitStatus,
    this.terminalSize,
    this.terminalCapabilities,
    this.terminalMeta,
    this.background = const [],
  });

  final ChatItemKind kind;
  int revision = 0;
  String text;
  final String? toolId;
  String? title;
  String? status;
  String? toolKind;
  Object? rawInput;
  Object? rawOutput;
  List<AcpDiff> diffs;
  List<String> toolTexts;
  List<AcpPlanEntry> plan;
  List<AcpImage> images;
  List<AcpResource> resources;
  final SurfaceModel<ComponentImplementation>? surface;
  final AcpPermissionRequest? permission;
  final AcpDomainPermissionRequest? domainPermission;
  final AcpImage? image;
  final AcpResource? resource;
  String? messageId;
  List<Map<String, dynamic>>? messageContent;
  final String? planId;
  List<AcpDomainDiff> structuredDiffs;
  List<Map<String, dynamic>>? toolContent;
  final String? terminalId;
  String? terminalCommand;
  String? terminalCwd;
  List<int>? terminalOutput;
  Map<String, dynamic>? terminalExitStatus;
  Map<String, dynamic>? terminalSize;
  Map<String, dynamic>? terminalCapabilities;
  Map<String, dynamic>? terminalMeta;
  List<Map<String, dynamic>> background;
  String? resolvedOption;
  bool resolvingPermission = false;

  /// The agent ended [permission] before the user answered it.
  bool permissionClosed = false;

  /// Marks the entry as changed for views that cache rendered widgets.
  void touch() => revision++;

  factory ChatItem.user(String text) =>
      ChatItem(kind: ChatItemKind.user, text: text);

  factory ChatItem.agent(String text) =>
      ChatItem(kind: ChatItemKind.agent, text: text);

  factory ChatItem.thought(String text) =>
      ChatItem(kind: ChatItemKind.thought, text: text);

  factory ChatItem.system(String text) =>
      ChatItem(kind: ChatItemKind.system, text: text);

  factory ChatItem.notice(String text) =>
      ChatItem(kind: ChatItemKind.notice, text: text);

  factory ChatItem.error(String text) =>
      ChatItem(kind: ChatItemKind.error, text: text);

  factory ChatItem.tool(AcpToolCall event) => ChatItem(
    kind: ChatItemKind.tool,
    toolId: event.toolCallId,
    title: event.title,
    status: event.status,
    toolKind: event.kind,
    rawInput: event.rawInput,
    rawOutput: event.rawOutput,
    diffs: event.diffs,
    toolTexts: event.texts,
    images: event.images,
    resources: event.resources,
  );

  /// How a tool call is named on screen: its title, or for work handed to a
  /// subagent that work, since agents title every such call the same.
  String? get toolTitle {
    final title = this.title;
    final kind = toolKind?.toLowerCase();
    if (kind != 'task' &&
        kind != 'agent' &&
        kind != 'subagent' &&
        kind != 'delegate') {
      return title;
    }
    final input = rawInput;
    final description = input is Map ? input['description'] : null;
    if (description is! String || description.trim().isEmpty) return title;
    return '$title: ${description.trim()}';
  }

  factory ChatItem.plan(List<AcpPlanEntry> entries) =>
      ChatItem(kind: ChatItemKind.plan, plan: entries);

  factory ChatItem.a2ui(SurfaceModel<ComponentImplementation> surface) =>
      ChatItem(kind: ChatItemKind.a2ui, surface: surface);

  factory ChatItem.permission(AcpPermissionRequest request) =>
      ChatItem(kind: ChatItemKind.permission, permission: request);

  factory ChatItem.domainPermission(AcpDomainPermissionRequest request) =>
      ChatItem(
        kind: ChatItemKind.permission,
        permission: AcpPermissionRequest(
          id: request.id,
          toolName: request.title,
          options: request.options,
        ),
        domainPermission: request,
      );

  factory ChatItem.image(AcpImage image) =>
      ChatItem(kind: ChatItemKind.image, image: image);

  factory ChatItem.resource(AcpResource resource) =>
      ChatItem(kind: ChatItemKind.resource, resource: resource);

  factory ChatItem.terminal(String terminalId) =>
      ChatItem(kind: ChatItemKind.terminal, terminalId: terminalId);

  factory ChatItem.background(List<Map<String, dynamic>> background) =>
      ChatItem(kind: ChatItemKind.background, background: background);
}

AcpImage? acpImageFromContent(Map<String, dynamic> content) {
  if (content['type'] != 'image' ||
      content['data'] is! String ||
      content['mimeType'] is! String) {
    return null;
  }
  return AcpImage(
    data: content['data'] as String,
    mimeType: content['mimeType'] as String,
    uri: content['uri'] is String ? content['uri'] as String : null,
  );
}

AcpResource? acpResourceFromContent(Map<String, dynamic> content) {
  if (content['type'] != 'resource_link' ||
      content['name'] is! String ||
      content['uri'] is! String) {
    return null;
  }
  return AcpResource(
    name: content['name'] as String,
    uri: content['uri'] as String,
    mimeType: content['mimeType'] is String
        ? content['mimeType'] as String
        : null,
    description: content['description'] is String
        ? content['description'] as String
        : null,
    size: content['size'] is int ? content['size'] as int : null,
  );
}

/// Text one entry holds; binary payloads and image data are not counted.
int chatItemChars(ChatItem item) {
  var chars = item.text.length + (item.title?.length ?? 0);
  for (final text in item.toolTexts) {
    chars += text.length;
  }
  for (final diff in item.diffs) {
    chars += (diff.oldText?.length ?? 0) + diff.newText.length;
  }
  for (final diff in item.structuredDiffs) {
    chars += diff.patch?.length ?? 0;
  }
  chars += item.terminalCommand?.length ?? 0;
  chars += item.terminalCwd?.length ?? 0;
  chars += item.terminalOutput?.length ?? 0;
  if (item.rawInput case final String input) chars += input.length;
  if (item.rawOutput case final String output) chars += output.length;
  return chars;
}
