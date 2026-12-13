import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../models/mini_app.dart';
import '../../services/acp_session.dart';
import '../../services/agent_models.dart';
import '../../services/bridge_agents.dart';
import '../../services/transport_security.dart';
import '../../ui/adaptive_input.dart';
import '../../ui/app_widgets.dart';
import '../../ui/haptics.dart';
import '../task_controller.dart';

/// More models than this and there is a field to find one by name.
const searchAbove = 8;

/// Whether there is anything to show or change: an agent that said nothing,
/// or only named settings without a choice, has no settings to speak of.
bool hasSettings(AcpSettings? settings) =>
    settings != null &&
    settings.choices.any(
      (choice) => choice.options.isNotEmpty || choice.value != null,
    );

/// What to call a setting. The ones every session is asked about by the same
/// name are the app's to name; the rest are named as the agent named them.
String settingTitle(AppStrings s, AcpSetting setting) => switch (setting.id) {
  AcpSettingIds.model => s.t('workbench.settingModel'),
  AcpSettingIds.thinking => s.t('workbench.settingThinking'),
  AcpSettingIds.permission => s.t('workbench.settingPermission'),
  AcpSettingIds.mode => s.t('workbench.settingMode'),
  _ => setting.name,
};

/// What a choice is called. How hard to think and what to ask about are
/// named by the app for every agent that has them; the rest as the agent
/// did, and by what they are when it did not.
String choiceName(AppStrings s, AcpSetting setting, String value) {
  final named = setting.options
      .where((option) => option.value == value)
      .firstOrNull
      ?.name;
  return switch ((setting.id, value)) {
    (AcpSettingIds.thinking, 'default') => s.t('workbench.thinkDefault'),
    (AcpSettingIds.thinking, 'off') => s.t('workbench.thinkOff'),
    (AcpSettingIds.thinking, 'minimal') => s.t('workbench.thinkMinimal'),
    (AcpSettingIds.thinking, 'low') => s.t('workbench.thinkLow'),
    (AcpSettingIds.thinking, 'medium') => s.t('workbench.thinkMedium'),
    (AcpSettingIds.thinking, 'high') => s.t('workbench.thinkHigh'),
    (AcpSettingIds.thinking, 'xhigh') => s.t('workbench.thinkXhigh'),
    // ZCode says of some models only whether they think, and calls its top
    // level max.
    (AcpSettingIds.thinking, 'max') => s.t('workbench.thinkMax'),
    (AcpSettingIds.thinking, 'enabled') => s.t('workbench.thinkOn'),
    (AcpSettingIds.thinking, 'disabled') => s.t('workbench.thinkOff'),
    (AcpSettingIds.permission, 'default') => s.t('workbench.askEach'),
    (AcpSettingIds.permission, 'acceptEdits') => s.t(
      'workbench.askAcceptEdits',
    ),
    (AcpSettingIds.permission, 'plan') => s.t('workbench.askPlan'),
    (AcpSettingIds.permission, 'bypassPermissions') => s.t(
      'workbench.askBypass',
    ),
    (AcpSettingIds.permission, 'dontAsk') => s.t('workbench.askRefuse'),
    _ => named ?? value,
  };
}

/// The provider an agent writes a model under, as `provider/model`; null
/// when it is written without one.
String? providerOf(String model) {
  final slash = model.indexOf('/');
  return slash > 0 && slash < model.length - 1
      ? model.substring(0, slash)
      : null;
}

/// A provider written as a key, the way ZCode names the ones added by hand:
/// a row of hex digits and dashes that says nothing to whoever reads it.
final keyedProvider = RegExp(r'^[0-9a-fA-F-]{32,36}$');

/// How a model is named where there is little room: as the agent named it,
/// or, named only by what it is, without the provider in front of it.
String modelName(AcpSetting setting, String value) {
  for (final option in setting.options) {
    if (option.value != value) continue;
    // Named only by what it is: the provider is said beside it.
    if (option.name != value) return option.name;
    break;
  }
  final provider = providerOf(value);
  return provider == null ? value : value.substring(provider.length + 1);
}

/// The model in effect, as the chip under the composer and the status bar
/// say it; null while the agent has not said, or has none to choose.
String? modelLabel(AcpSettings? settings) {
  final setting = settings?[AcpSettingIds.model];
  final value = setting?.value;
  if (setting == null || value == null || value.isEmpty) return null;
  return modelName(setting, value);
}

/// Where the task's agent is reached, as its address was saved: without the
/// token that may have been in it once. Null for an agent that runs on this
/// device, which has no address.
String? connectionAddress(MiniApp app) {
  final spec = app.acp;
  if (spec == null || spec.transport == AcpTransportKind.local) return null;
  final uri = Uri.tryParse(spec.target);
  if (uri == null || uri.host.isEmpty) return spec.target;
  if (!uri.queryParameters.containsKey('token')) return uri.toString();
  final kept = {
    for (final entry in uri.queryParameters.entries)
      if (entry.key != 'token') entry.key: entry.value,
  };
  // The same address without it: an empty query would be shown as a lone
  // question mark.
  return Uri(
    scheme: uri.scheme,
    userInfo: uri.userInfo,
    host: uri.host,
    port: uri.hasPort ? uri.port : null,
    path: uri.path,
    query: kept.isEmpty ? null : Uri(queryParameters: kept).query,
    fragment: uri.hasFragment ? uri.fragment : null,
  ).toString();
}

/// The id the bridge of the task's agent knows it by; null for an agent that
/// is not served by one.
String? bridgeAgentId(MiniApp app) =>
    BridgeAgent.forTransport(app.acp?.transport)?.id;

/// Shows the settings of a task on their own: at the bottom of a phone, in
/// the middle of the window elsewhere, above whatever opened it.
Future<void> showTaskSettingsSheet(
  BuildContext context,
  TaskController controller,
) {
  final s = AppStrings.current;
  final size = MediaQuery.sizeOf(context);
  Widget content(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Row(
        children: [
          const Icon(Icons.tune_rounded, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              s.t('workbench.settingsTitle'),
              style: Theme.of(context).textTheme.titleLarge,
            ),
          ),
          IconButton(
            tooltip: s.t('common.close'),
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close_rounded, size: 20),
          ),
        ],
      ),
      const SizedBox(height: 4),
      // With every model of an agent in it, the list would run off the
      // screen: it scrolls inside its share of the window.
      Flexible(
        child: TaskSettingsView(
          controller: controller,
          maxHeight: size.height * 0.7,
        ),
      ),
    ],
  );

  if (useInputSheet(context)) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: content(sheetContext),
        ),
      ),
    );
  }

  return showDialog<void>(
    context: context,
    builder: (dialogContext) => Dialog(
      constraints: const BoxConstraints(minWidth: 300, maxWidth: 520),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 12, 16),
        child: content(dialogContext),
      ),
    ),
  );
}

/// The settings of a task, as its agent offers them: how it is reached,
/// which model it runs on and where that model is served, how hard it
/// thinks, what it asks about, and whatever else it lets the user choose.
///
/// A choice made while nothing runs is marked as going with the next
/// message; one the agent is being asked for now is shown as changing. What
/// the agent would not do is said in the conversation, by the task.
class TaskSettingsView extends StatefulWidget {
  const TaskSettingsView({super.key, required this.controller, this.maxHeight});

  final TaskController controller;

  /// The most the list takes, where it sits in something that is not its
  /// own to size. Null where it fills whatever it is given.
  final double? maxHeight;

  @override
  State<TaskSettingsView> createState() => _TaskSettingsViewState();
}

class _TaskSettingsViewState extends State<TaskSettingsView> {
  /// Where the agent's models are served from, as its bridge said.
  AgentModelEndpoints _endpoints = AgentModelEndpoints.empty;

  /// What the user typed to find a model among many, in lower case.
  String _query = '';

  @override
  void initState() {
    super.initState();
    unawaited(_readEndpoints());
  }

  /// Asks the bridge where the models are served from. An agent whose bridge
  /// does not say keeps its models without an endpoint, which is no failure.
  Future<void> _readEndpoints() async {
    final app = widget.controller.app;
    final target = app.acp?.target;
    final agent = bridgeAgentId(app);
    if (target == null || agent == null) return;
    final endpoints = await AgentModelClient.fetch(target, agent: agent);
    if (!mounted) return;
    setState(() => _endpoints = endpoints);
  }

  Future<void> _choose(AcpSetting setting, String value) async {
    if (setting.value == value || setting.changing) return;
    final s = AppStrings.current;
    // Running tools without being asked is the one choice that takes the
    // user out of the loop: it is never made by a slip.
    final unasked =
        setting.id == AcpSettingIds.permission && value == 'bypassPermissions';
    if (unasked) {
      final agreed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(s.t('workbench.settingsBypassTitle')),
          content: Text(s.t('workbench.settingsBypassBody')),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: Text(s.t('common.cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(s.t('workbench.settingsBypassAction')),
            ),
          ],
        ),
      );
      if (agreed != true || !mounted) return;
    }
    unawaited(Haptics.tap());
    await widget.controller.setSetting(setting.id, value);
  }

  Future<void> _copy(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(AppStrings.current.t('workbench.settingsCopied')),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    final s = AppStrings.current;
    final settings = widget.controller.settings;
    // The ones every session is asked about first, in the same order; then
    // whatever else this agent offers, as it lists them. A setting with
    // neither a value nor a choice is not one yet.
    final shown = [
      for (final id in AcpSettingIds.wellKnown)
        if (settings?[id] case final setting?)
          if (setting.options.isNotEmpty || setting.value != null) setting,
      for (final setting in settings?.choices ?? const <AcpSetting>[])
        if (!AcpSettingIds.wellKnown.contains(setting.id)) setting,
    ];
    final firstOther = shown.indexWhere(
      (setting) => !AcpSettingIds.wellKnown.contains(setting.id),
    );
    final theme = Theme.of(context);
    final list = ListView(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
      children: [
        _connection(context),
        for (final (index, setting) in shown.indexed) ...[
          const SizedBox(height: 14),
          if (index == firstOther) ...[
            _heading(context, s.t('workbench.settingsOther')),
            const SizedBox(height: 8),
          ],
          _setting(context, setting),
        ],
        if (!hasSettings(settings)) ...[
          const SizedBox(height: 14),
          Text(
            s.t('workbench.settingsNone'),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ],
      ],
    );
    final maxHeight = widget.maxHeight;
    return maxHeight == null
        ? list
        : ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: list,
          );
  }

  /// How the task is connected: to which agent, where, and in which session.
  Widget _connection(BuildContext context) {
    final s = AppStrings.current;
    final controller = widget.controller;
    final spec = controller.app.acp;
    final address = connectionAddress(controller.app);
    final onThisDevice = address != null
        ? TransportSecurity.isLoopbackHost(Uri.parse(address).host)
        : false;
    final selection = controller.selection;
    final session = controller.session?.sessionId ?? selection?.sessionId;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _heading(context, s.t('workbench.settingsConnection')),
        const SizedBox(height: 6),
        _line(context, s.t('workbench.settingsAgent'), controller.app.name),
        if (spec != null)
          _line(
            context,
            s.t('workbench.settingsAddress'),
            // An address is said as it is; that it is this device's is a
            // line of its own under it.
            address ?? s.t('workbench.settingsLocal'),
            key: const ValueKey('settings-address'),
            detail: address != null && onThisDevice
                ? s.t('workbench.settingsLocal')
                : null,
          ),
        _line(
          context,
          s.t('workbench.settingsWorkspace'),
          selection?.workspaceName ?? spec?.cwd ?? '—',
        ),
        _line(
          context,
          s.t('workbench.settingsSession'),
          session ?? '—',
          trailing: session == null
              ? null
              : IconButton(
                  tooltip: s.t('common.copy'),
                  visualDensity: VisualDensity.compact,
                  // A pointer needs less room under it than a finger.
                  constraints: BoxConstraints.tightFor(
                    width: isTouchLayout(context) ? 40 : 26,
                    height: isTouchLayout(context) ? 40 : 26,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: () => unawaited(_copy(session)),
                  icon: const Icon(Icons.copy_rounded, size: 15),
                ),
        ),
      ],
    );
  }

  Widget _heading(BuildContext context, String text, {String? hint}) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        text.toUpperCase(),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.5),
          letterSpacing: 1.2,
        ),
      ),
      if (hint != null)
        Padding(
          padding: const EdgeInsets.only(top: 3),
          child: Text(
            hint,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurface
                  .withValues(alpha: 0.55),
              height: 1.35,
            ),
          ),
        ),
    ],
  );

  /// One thing about the connection: what it is, and a line more under it
  /// where there is one.
  Widget _line(
    BuildContext context,
    String label,
    String value, {
    Key? key,
    String? detail,
    Widget? trailing,
  }) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurface.withValues(alpha: 0.6);
    final faint = theme.colorScheme.onSurface.withValues(alpha: 0.45);
    return Padding(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: detail == null && trailing != null
            ? CrossAxisAlignment.center
            : CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 84,
            child: Padding(
              padding: const EdgeInsets.only(top: 1),
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  value,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                if (detail != null)
                  Text(
                    detail,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: faint),
                  ),
              ],
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  /// One setting: its title, a line on what it is where that is not evident,
  /// and its choices. A model is a row each, with where it is served; the
  /// rest are chips, which is all the room they need.
  Widget _setting(BuildContext context, AcpSetting setting) {
    final s = AppStrings.current;
    final hint = switch (setting.id) {
      AcpSettingIds.thinking => s.t('workbench.settingsThinkingHint'),
      AcpSettingIds.permission => s.t('workbench.settingsPermissionHint'),
      _ => setting.description,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: _heading(context, settingTitle(s, setting), hint: hint),
            ),
            if (setting.pending)
              _tag(
                context,
                s.t('workbench.settingsNextTurn'),
                key: ValueKey('settings-pending-${setting.id}'),
              ),
            if (setting.changing)
              const Padding(
                padding: EdgeInsets.only(left: 8),
                child: SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        if (setting.options.isEmpty)
          Text(
            choiceName(s, setting, setting.value ?? ''),
            style: Theme.of(context).textTheme.bodySmall,
          )
        else if (setting.id == AcpSettingIds.model)
          _models(context, setting)
        else
          _chips(context, setting),
      ],
    );
  }

  Widget _tag(BuildContext context, String text, {Key? key}) {
    final theme = Theme.of(context);
    return Container(
      key: key,
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(99),
      ),
      child: Text(
        text,
        style: theme.textTheme.labelSmall?.copyWith(
          color: theme.colorScheme.primary,
        ),
      ),
    );
  }

  /// The models to choose from, each with where it is served; found by name
  /// when there are too many to look through.
  Widget _models(BuildContext context, AcpSetting setting) {
    final s = AppStrings.current;
    final muted = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.55);
    final options = [
      for (final option in setting.options)
        if (_query.isEmpty ||
            option.name.toLowerCase().contains(_query) ||
            option.value.toLowerCase().contains(_query))
          option,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (setting.options.length > searchAbove) ...[
          TextField(
            key: const ValueKey('settings-model-search'),
            onChanged: (text) =>
                setState(() => _query = text.trim().toLowerCase()),
            decoration: InputDecoration(
              hintText: s.t('workbench.settingsSearch'),
              isDense: true,
              prefixIcon: const Icon(Icons.search_rounded, size: 18),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 34,
                minHeight: 34,
              ),
              border: const OutlineInputBorder(),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 8,
              ),
            ),
          ),
          const SizedBox(height: 6),
        ],
        for (final option in options)
          _modelRow(context, setting, option, muted: muted),
        if (options.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              s.t('workbench.settingsNoMatch'),
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: muted),
            ),
          ),
      ],
    );
  }

  Widget _modelRow(
    BuildContext context,
    AcpSetting setting,
    AcpSettingOption option, {
    required Color muted,
  }) {
    final theme = Theme.of(context);
    final current = setting.value == option.value;
    final served = _endpoints.ofModel(option.value);
    // Who serves it, if that is not already in its name. A provider written
    // as a key rather than a name (ZCode names its own providers by id) is
    // not one to show: what the agent said of the model goes in its place.
    final provider = served?.id ?? providerOf(option.value);
    final opaque = provider != null && keyedProvider.hasMatch(provider);
    final servedBy = switch (opaque) {
      true when option.description?.trim().isNotEmpty == true =>
        option.description!.trim(),
      true => null,
      false => provider,
    };
    // And where, as the bridge said: never with anything that lets a
    // request in, which is why the bridge leaves that out.
    final endpoint = served?.baseUrl;
    // Said by where it is served, the provider is not said again beside it.
    final namedThere =
        endpoint != null &&
        provider != null &&
        Uri.tryParse(endpoint)?.host.contains(provider) == true;
    return ListTile(
      key: ValueKey('settings-model-${option.value}'),
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.symmetric(horizontal: 6),
      leading: Icon(
        current ? Icons.check_circle_rounded : Icons.circle_outlined,
        size: 18,
        color: current
            ? theme.colorScheme.primary
            : theme.colorScheme.onSurface.withValues(alpha: 0.35),
      ),
      title: Text(
        option.name,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall?.copyWith(
          color: current ? theme.colorScheme.primary : null,
          fontWeight: current ? FontWeight.w600 : null,
        ),
      ),
      subtitle: endpoint == null
          ? null
          : Text(
              endpoint,
              // The endpoint is the point of the line: it is never cut.
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: muted,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
      trailing: servedBy == null || namedThere
          ? null
          // No more than its share of the row, whatever the name is called:
          // a ListTile whose trailing fills the row lays nothing out.
          : LayoutBuilder(
              builder: (context, room) => ConstrainedBox(
                constraints: BoxConstraints(maxWidth: room.maxWidth * 0.4),
                child: Text(
                  servedBy,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: muted,
                    fontStyle: FontStyle.italic,
                  ),
                ),
              ),
            ),
      onTap: current || setting.changing
          ? null
          : () => unawaited(_choose(setting, option.value)),
    );
  }

  /// The choices of a setting as chips, under the headings the agent files
  /// them under when it files them.
  Widget _chips(BuildContext context, AcpSetting setting) {
    final s = AppStrings.current;
    final groups = <String?, List<AcpSettingOption>>{};
    for (final option in setting.options) {
      groups.putIfAbsent(option.group, () => []).add(option);
    }
    final tapTarget = isTouchLayout(context)
        ? MaterialTapTargetSize.padded
        : MaterialTapTargetSize.shrinkWrap;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in groups.entries) ...[
          if (entry.key case final group?)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Text(
                group,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurface
                      .withValues(alpha: 0.55),
                ),
              ),
            ),
          Wrap(
            spacing: 6,
            runSpacing: 2,
            children: [
              for (final option in entry.value)
                ChoiceChip(
                  key: ValueKey('settings-${setting.id}-${option.value}'),
                  label: Text(choiceName(s, setting, option.value)),
                  tooltip: option.description,
                  selected: setting.value == option.value,
                  materialTapTargetSize: tapTarget,
                  onSelected: setting.changing
                      ? null
                      : (_) => unawaited(_choose(setting, option.value)),
                ),
            ],
          ),
        ],
      ],
    );
  }
}
