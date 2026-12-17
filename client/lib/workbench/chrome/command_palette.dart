import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/app_strings.dart';
import '../../ui/app_widgets.dart';
import '../../ui/design_tokens.dart';
import '../panes/pane_empty.dart';
import 'commands.dart';

/// Opens the palette: every command the workbench has, found by name. What
/// is chosen runs once the palette is gone, so it starts from a clean screen.
Future<void> showCommandPalette(
  BuildContext context,
  List<WorkbenchCommand> commands,
) => showDialog<void>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: 0.18),
  builder: (_) => CommandPalette(commands: commands),
);

/// The palette itself: a line to type in, and under it what matches.
class CommandPalette extends StatefulWidget {
  const CommandPalette({super.key, required this.commands});

  final List<WorkbenchCommand> commands;

  @override
  State<CommandPalette> createState() => _CommandPaletteState();
}

class _CommandPaletteState extends State<CommandPalette> {
  final _query = TextEditingController();
  final _scroll = ScrollController();

  /// Where each row is, to bring the one the keys pick into view.
  final _rows = <String, GlobalKey>{};

  int _selected = 0;

  /// Set while rows are below what the list shows.
  bool _moreBelow = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_readTheEnd);
  }

  @override
  void dispose() {
    _scroll.dispose();
    _query.dispose();
    super.dispose();
  }

  List<WorkbenchCommand> _shown() {
    final query = _query.text.trim().toLowerCase();
    return [
      for (final command in widget.commands)
        if (command.run != null && (query.isEmpty || _matches(command, query)))
          command,
    ];
  }

  /// The words typed are each found in the name, in any order, or in what
  /// tells the command apart.
  static bool _matches(WorkbenchCommand command, String query) {
    final haystack = '${command.label} ${command.detail ?? ''}'.toLowerCase();
    return query.split(RegExp(r'\s+')).every(haystack.contains);
  }

  /// Whether rows are out of sight below the list: read once the list has
  /// been laid out, and after every scroll.
  void _readTheEnd() {
    if (!_scroll.hasClients) return;
    final position = _scroll.position;
    final more = position.pixels < position.maxScrollExtent - 0.5;
    if (more != _moreBelow) setState(() => _moreBelow = more);
  }

  void _move(int step) {
    setState(() {
      final count = _shown().length;
      if (count > 0) _selected = (_selected + step + count) % count;
    });
    // Once the row is drawn as the one picked.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final shown = _shown();
      if (shown.isEmpty) return;
      final row = _rows[shown[_selected].id]?.currentContext;
      if (row != null) {
        Scrollable.ensureVisible(
          row,
          alignment: 0.5,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  void _choose(WorkbenchCommand? command) {
    Navigator.of(context).pop();
    command?.run?.call();
  }

  /// The list, with its last rows fading out while more are below them: a
  /// row cut in half reads as a fault, a fade as a way on.
  ///
  /// The mask stays put, fading or not. Taken away when nothing is below, it
  /// would take the list with it, and the place the list was scrolled to; so
  /// then it only keeps the list as it is.
  Widget _theEnd(Widget child) => ShaderMask(
    shaderCallback: (bounds) => LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: const [Colors.white, Colors.white, Colors.transparent],
      stops: [0, (1 - 36 / bounds.height).clamp(0.0, 1.0), 1],
    ).createShader(bounds),
    blendMode: _moreBelow ? BlendMode.dstIn : BlendMode.dst,
    child: child,
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final shown = _shown();
    final selected = shown.isEmpty ? 0 : _selected.clamp(0, shown.length - 1);
    final quiet = theme.colorScheme.onSurface.withValues(alpha: 0.5);

    // A caption wherever the commands change group.
    final rows = <Widget>[];
    WorkbenchCommandGroup? group;
    for (final (index, command) in shown.indexed) {
      if (command.group != group) {
        group = command.group;
        rows.add(
          PaneCaption(
            label: s.t(switch (group) {
              WorkbenchCommandGroup.task => 'workbench.cmdGroupTask',
              WorkbenchCommandGroup.view => 'workbench.cmdGroupView',
              WorkbenchCommandGroup.go => 'workbench.cmdGroupGo',
            }),
          ),
        );
      }
      rows.add(
        _CommandRow(
          key: _rows.putIfAbsent(command.id, GlobalKey.new),
          command: command,
          selected: index == selected,
          onTap: () => _choose(command),
        ),
      );
    }

    return Dialog(
      alignment: Alignment.topCenter,
      insetPadding: const EdgeInsets.only(
        top: 64,
        bottom: 24,
        left: 24,
        right: 24,
      ),
      backgroundColor: panelColor(context),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadii.card),
        side: BorderSide(color: hairlineColor(context)),
      ),
      clipBehavior: Clip.antiAlias,
      elevation: 18,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 600),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Nearer to the field than the keys a text field has of its own,
            // which claim the arrows and Enter: these are asked first.
            Shortcuts(
              shortcuts: const {
                SingleActivator(LogicalKeyboardKey.arrowDown): _Pick(1),
                SingleActivator(LogicalKeyboardKey.arrowUp): _Pick(-1),
                SingleActivator(LogicalKeyboardKey.escape): _Leave(),
                SingleActivator(LogicalKeyboardKey.enter): _Run(),
                SingleActivator(LogicalKeyboardKey.numpadEnter): _Run(),
              },
              child: Actions(
                actions: {
                  _Pick: CallbackAction<_Pick>(
                    onInvoke: (intent) {
                      _move(intent.step);
                      return null;
                    },
                  ),
                  _Run: CallbackAction<_Run>(
                    onInvoke: (_) {
                      _choose(selected < shown.length ? shown[selected] : null);
                      return null;
                    },
                  ),
                  _Leave: CallbackAction<_Leave>(
                    onInvoke: (_) {
                      _choose(null);
                      return null;
                    },
                  ),
                },
                child: TextField(
                  controller: _query,
                  autofocus: true,
                  onChanged: (_) => setState(() => _selected = 0),
                  style: theme.textTheme.bodyLarge,
                  decoration: InputDecoration(
                    hintText: s.t('workbench.paletteHint'),
                    hintStyle: theme.textTheme.bodyLarge?.copyWith(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
                    ),
                    filled: false,
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                  ),
                ),
              ),
            ),
            Divider(height: 1, color: hairlineColor(context)),
            // As tall as the rows are, and no taller than the window leaves.
            Flexible(
              child: NotificationListener<ScrollMetricsNotification>(
                onNotification: (_) {
                  _readTheEnd();
                  return false;
                },
                child: _theEnd(
                  rows.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.all(22),
                          child: Text(
                            s.t('workbench.paletteEmpty'),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: quiet,
                            ),
                          ),
                        )
                      : Scrollbar(
                          controller: _scroll,
                          child: ListView(
                            controller: _scroll,
                            shrinkWrap: true,
                            padding: const EdgeInsets.fromLTRB(6, 4, 6, 8),
                            children: rows,
                          ),
                        ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A key of the palette, as [Shortcuts] asks for it: move the pick [step]
/// rows, down being positive.
class _Pick extends Intent {
  const _Pick(this.step);

  final int step;
}

/// Run the row picked.
class _Run extends Intent {
  const _Run();
}

/// Leave the palette as it was found.
class _Leave extends Intent {
  const _Leave();
}

/// One command of the palette: its name, what tells it apart, and the key
/// that runs it.
class _CommandRow extends StatelessWidget {
  const _CommandRow({
    super.key,
    required this.command,
    required this.selected,
    required this.onTap,
  });

  final WorkbenchCommand command;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final detail = command.detail;
    final shortcut = command.shortcut;
    return Material(
      color: selected
          ? theme.colorScheme.primary.withValues(alpha: 0.13)
          : Colors.transparent,
      borderRadius: BorderRadius.circular(9),
      child: InkWell(
        borderRadius: BorderRadius.circular(9),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      command.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w500,
                      ),
                    ),
                    if (detail != null)
                      Text(
                        detail,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.5,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (shortcut != null) ...[
                const SizedBox(width: 12),
                Text(
                  shortcutLabel(shortcut),
                  style: theme.textTheme.labelSmall?.copyWith(
                    fontFamily: 'monospace',
                    color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
