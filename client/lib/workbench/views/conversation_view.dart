import 'dart:async';

import 'package:flutter/material.dart';

import '../../l10n/app_strings.dart';
import '../../models/subagent.dart';
import '../../ui/app_theme.dart';
import '../../ui/app_widgets.dart';
import '../../ui/haptics.dart';
import '../../widgets/plan_floating_list.dart';
import '../../widgets/subagent_rail.dart';
import '../chat_item.dart';
import '../task_controller.dart';
import 'chat_item_view.dart';
import 'code_highlighter.dart';
import 'composer.dart';

/// What floats over the transcript. A layout that shows the plan or the
/// subagents in a panel of their own leaves the matching one out.
typedef ConversationOverlays = ({bool plan, bool subagents});

/// How far from the end the transcript still counts as being at its end.
const _nearBottomDistance = 72.0;

/// Where a task's transcript was left: how far down, and whether that was
/// its end. It outlives the [ConversationView] that shows the transcript, so
/// another tab or pane in front does not lose it.
class TranscriptPlace {
  /// How far down the transcript was, when it was not left at its end.
  double? offset;

  /// At its end, where what arrives is followed. So it starts, and stays
  /// until the user scrolls away from the end.
  bool atEnd = true;
}

/// The transcript of one task, with the place to write to the agent under it.
///
/// The view follows its [controller]: it is rebuilt with every change of the
/// task. While the user has scrolled up to read, what arrives is only marked
/// and never followed, until they come back to the end.
///
/// Where the transcript was is kept for the task in [place], which outlives
/// this view: another tab or pane in front does not lose it, and the view
/// can be mounted wherever there is room for it.
class ConversationView extends StatefulWidget {
  const ConversationView({
    super.key,
    required this.controller,
    required this.highlighter,
    required this.input,
    required this.place,
    this.wide = false,
    this.composer = true,
    this.overlays = const (plan: true, subagents: true),
    this.onRetry,
    this.onUpdateToken,
    this.onOpenSubagent,
    this.onShowAllSubagents,
    this.onShowSettings,
    this.onOpenDiff,
  });

  final TaskController controller;
  final CodeHighlighter highlighter;

  /// What the user typed to this task and has not sent yet.
  final TextEditingController input;

  /// Where the transcript was left, for when it is shown again.
  final TranscriptPlace place;

  /// A wide layout leaves plan entries out of the transcript: the plan is a
  /// panel of its own there.
  final bool wide;

  /// False when the shell docks the composer itself, as the phone layout does
  /// so a panel can grow above it.
  final bool composer;

  final ConversationOverlays overlays;

  /// Starts the task over after it failed to connect.
  final VoidCallback? onRetry;

  /// Asks for the bridge token again after the bridge refused the one sent.
  final VoidCallback? onUpdateToken;

  /// Asks to show one subagent in detail.
  final ValueChanged<SubagentInfo>? onOpenSubagent;

  /// Asks for the subagents the rail folded into its "+N" chip.
  final VoidCallback? onShowAllSubagents;

  /// Asks for the model and settings of the task, which the composer says a
  /// word of; null where there is nowhere to show them.
  final VoidCallback? onShowSettings;

  /// Asks to show how the task changed the file at a path, in a tab.
  final ValueChanged<String>? onOpenDiff;

  @override
  State<ConversationView> createState() => _ConversationViewState();
}

class _ConversationViewState extends State<ConversationView> {
  final _scroll = ScrollController();
  bool _nearBottom = true;
  bool _hasNewBelow = false;
  int _scrollGeneration = 0;
  bool _scrollScheduled = false;
  final Map<
    ChatItem,
    ({int revision, bool wide, bool streaming, Widget widget})
  >
  _itemCache = {};

  /// A scroll to the end is on its way. Until it lands the transcript counts
  /// as at its end, though it is not there yet, so that it is left there.
  bool _seekingEnd = false;

  /// The width the transcript was last laid out at. Another one means the
  /// text wraps differently, so whatever was at its end is elsewhere now.
  double? _width;

  TaskController get _task => widget.controller;

  @override
  void initState() {
    super.initState();
    _task
      ..onScrollToBottom = _scrollToBottom
      ..addListener(_onTaskChanged);
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) => _readPosition());
  }

  @override
  void didUpdateWidget(covariant ConversationView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != _task) {
      oldWidget.controller
        ..onScrollToBottom = null
        ..removeListener(_onTaskChanged);
      _task
        ..onScrollToBottom = _scrollToBottom
        ..addListener(_onTaskChanged);
    }
    if (oldWidget.controller != _task ||
        oldWidget.wide != widget.wide ||
        oldWidget.highlighter != widget.highlighter) {
      _itemCache.clear();
    }
  }

  @override
  void dispose() {
    _task
      ..onScrollToBottom = null
      ..removeListener(_onTaskChanged);
    _scroll.dispose();
    _itemCache.clear();
    super.dispose();
  }

  void _onTaskChanged() {
    if (mounted) setState(() {});
  }

  bool get _atEnd {
    if (!_scroll.hasClients) return true;
    final position = _scroll.position;
    return position.maxScrollExtent - position.pixels < _nearBottomDistance;
  }

  /// Tracks whether the user is reading the end of the conversation. While
  /// they are scrolled up, incoming events must not yank the viewport away.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final place = widget.place;
    final near = _atEnd || _seekingEnd;
    // Kept for when the transcript is shown again.
    place
      ..offset = _scroll.position.pixels
      ..atEnd = near;
    if (near == _nearBottom) return;
    setState(() {
      _nearBottom = near;
      if (near) _hasNewBelow = false;
    });
  }

  /// Takes the transcript to where it was left. One left at its end goes to
  /// its end wherever that is now, since the text wraps differently in a
  /// pane of another width; any other to the place it was stopped at.
  void _readPosition() {
    if (!mounted || !_scroll.hasClients) return;
    final was = _nearBottom;
    final place = widget.place;
    final position = _scroll.position;
    if (place.atEnd) {
      _nearBottom = true;
      _scroll.jumpTo(position.maxScrollExtent);
    } else {
      final offset = place.offset;
      if (offset != null) {
        _scroll.jumpTo(offset.clamp(0.0, position.maxScrollExtent).toDouble());
      }
      _nearBottom = _atEnd;
    }
    if (was != _nearBottom) setState(() {});
  }

  /// Lays the transcript out at [width]: one that was at its end stays there
  /// when that moves, as it does when the pane gets narrower or wider.
  void _laidOutAt(double width) {
    final last = _width;
    _width = width;
    if (last == null || last == width || !_nearBottom) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_nearBottom || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _scrollToBottom({bool force = false}) {
    if (!force && !_nearBottom) {
      if (!_hasNewBelow) setState(() => _hasNewBelow = true);
      return;
    }
    if (_scrollScheduled) return;
    _scrollScheduled = true;
    final generation = ++_scrollGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollScheduled = false;
      if (!mounted || !_scroll.hasClients || generation != _scrollGeneration) {
        return;
      }
      // Do not yank the viewport if the user scrolled up meanwhile.
      if (!_nearBottom) return;
      _seekingEnd = true;
      // Over when the scroll lands, or when the user takes the transcript
      // out from under it.
      _scroll
          .animateTo(
            _scroll.position.maxScrollExtent,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
          )
          .whenComplete(() {
            _seekingEnd = false;
            if (mounted && _scroll.hasClients) _onScroll();
          });
      Future<void>.delayed(const Duration(milliseconds: 240), () {
        if (!mounted ||
            !_scroll.hasClients ||
            generation != _scrollGeneration ||
            !_nearBottom) {
          return;
        }
        _scroll.jumpTo(_scroll.position.maxScrollExtent);
      });
    });
  }

  void _jumpToLatest() {
    unawaited(Haptics.tap());
    setState(() {
      _hasNewBelow = false;
      _nearBottom = true;
    });
    // Said at once: the scroll that follows may be cut short.
    widget.place.atEnd = true;
    _scrollToBottom(force: true);
  }

  Future<void> _sendSuggestion(String prompt) async {
    if (!_task.canSend) return;
    // Not through the composer: the prompt goes out at once, and the text
    // the user may be typing stays where it is.
    await _task.send(prompt);
  }

  @override
  Widget build(BuildContext context) {
    final Widget body;
    if (_task.connecting) {
      body = _connecting();
    } else if (_task.error != null) {
      body = _failure();
    } else {
      body = _transcript();
    }
    return Column(
      children: [
        Expanded(child: body),
        if (widget.composer)
          TaskComposer(
            controller: _task,
            input: widget.input,
            onSettings: widget.onShowSettings,
          ),
      ],
    );
  }

  Widget _connecting() {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(strokeWidth: 2.5),
            ),
            const SizedBox(height: 16),
            Text(s.t('acp.starting'), style: theme.textTheme.bodyMedium),
            if (_task.slowStart) ...[
              const SizedBox(height: 8),
              Text(
                s.t('acp.slowStart'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _failure() {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SurfaceCard(
            color: theme.colorScheme.errorContainer,
            borderColor: theme.colorScheme.error.withValues(alpha: 0.3),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 36,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(height: 12),
                Text(_task.error!, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                if (_task.authRejected) ...[
                  FilledButton.tonal(
                    onPressed: widget.onUpdateToken,
                    child: Text(s.t('acp.updateToken')),
                  ),
                  const SizedBox(height: 8),
                ],
                FilledButton(
                  onPressed: widget.onRetry,
                  child: Text(s.t('common.retry')),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _transcript() {
    final wide = widget.wide;
    final items = _task.items;
    final visible = wide
        ? items
              .where((item) => item.kind != ChatItemKind.plan)
              .toList(growable: false)
        : items;
    final hasContent = visible.any((item) => item.kind != ChatItemKind.system);
    final plan = _task.workspaceSnapshot.plan;
    final subagents = _task.subagents.items;
    if (!hasContent && plan.isEmpty && subagents.isEmpty) {
      return _emptyConversation();
    }
    var topPadding = plan.isEmpty ? 8.0 : 56.0;
    if (subagents.isNotEmpty) {
      final limit = wide ? 3 : 4;
      // Rows are 44pt with a 6pt gap, and a "+N" chip adds one.
      final rows =
          (subagents.length > limit ? limit : subagents.length) +
          (subagents.length > limit ? 1 : 0);
      final needed = (plan.isEmpty ? 8.0 : 56.0) + rows * 50.0 + 2;
      if (needed > topPadding) topPadding = needed;
    }
    final showPlan = plan.isNotEmpty && widget.overlays.plan;
    final showRail = subagents.isNotEmpty && widget.overlays.subagents;
    // What floats at the top right gets a strip of its own on a desk, so it
    // never lies over the text. On a phone there is no room to spare: it
    // floats over the corner, and the first rows start below it.
    final gutter = wide && (showPlan || showRail) ? 150.0 : 0.0;
    return Stack(
      children: [
        Positioned.fill(
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: wide ? 820 : 760),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    _laidOutAt(constraints.maxWidth);
                    return ListView.builder(
                      controller: _scroll,
                      padding: EdgeInsets.fromLTRB(
                        18,
                        gutter > 0 ? 12 : topPadding,
                        18 + gutter,
                        12,
                      ),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemCount: visible.length,
                      itemBuilder: (context, index) {
                        final item = visible[index];
                        final streaming =
                            _task.streaming &&
                            index == visible.length - 1 &&
                            item.kind == ChatItemKind.agent;
                        final cached = _itemCache[item];
                        if (cached != null &&
                            cached.revision == item.revision &&
                            cached.wide == wide &&
                            cached.streaming == streaming) {
                          return cached.widget;
                        }
                        final rendered = RepaintBoundary(
                          child: ChatItemView(
                            key: ObjectKey(item),
                            item: item,
                            controller: _task,
                            highlighter: widget.highlighter,
                            wide: wide,
                            streaming: streaming,
                            onOpenDiff: widget.onOpenDiff,
                          ),
                        );
                        _itemCache[item] = (
                          revision: item.revision,
                          wide: wide,
                          streaming: streaming,
                          widget: rendered,
                        );
                        if (_itemCache.length > 600) {
                          final present = visible.toSet();
                          _itemCache.removeWhere(
                            (key, value) => !present.contains(key),
                          );
                        }
                        return rendered;
                      },
                    );
                  },
                ),
              ),
            ),
          ),
        ),
        if (!hasContent) Positioned.fill(child: _emptyConversation()),
        if (_task.loadingHistory)
          Positioned(
            top: 8,
            left: 18,
            right: 18,
            child: Center(child: _historyLoading()),
          ),
        if (showPlan) Positioned.fill(child: PlanFloatingList(plan: plan)),
        if (showRail)
          Positioned(
            top: plan.isEmpty ? 8 : 56,
            right: 14,
            child: SubagentRail(
              subagents: subagents,
              compact: !wide,
              onSelect: (subagent) => widget.onOpenSubagent?.call(subagent),
              onShowAll: widget.onShowAllSubagents,
            ),
          ),
        Positioned(right: 16, bottom: 12, child: _jumpToLatestButton()),
      ],
    );
  }

  Widget _historyLoading() {
    final theme = Theme.of(context);
    return Material(
      elevation: 2,
      borderRadius: BorderRadius.circular(99),
      color: theme.colorScheme.surfaceContainerHigh,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(
              width: 13,
              height: 13,
              child: CircularProgressIndicator(strokeWidth: 1.6),
            ),
            const SizedBox(width: 7),
            Text(
              AppStrings.current.t('acp.loadingHistory'),
              style: theme.textTheme.labelSmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _jumpToLatestButton() {
    final theme = Theme.of(context);
    return AnimatedSlide(
      offset: _nearBottom ? const Offset(0, 0.35) : Offset.zero,
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      child: AnimatedOpacity(
        opacity: _nearBottom ? 0 : 1,
        duration: const Duration(milliseconds: 160),
        child: IgnorePointer(
          ignoring: _nearBottom,
          child: Material(
            color: theme.colorScheme.surface,
            elevation: 4,
            shadowColor: Colors.black26,
            shape: StadiumBorder(
              side: BorderSide(
                color: theme.colorScheme.outline.withValues(alpha: 0.7),
              ),
            ),
            child: InkWell(
              customBorder: const StadiumBorder(),
              onTap: _jumpToLatest,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.arrow_downward_rounded, size: 16),
                    const SizedBox(width: 6),
                    Text(
                      AppStrings.current.t('acp.jumpToLatest'),
                      style: theme.textTheme.labelMedium,
                    ),
                    if (_hasNewBelow) ...[
                      const SizedBox(width: 7),
                      Container(
                        width: 7,
                        height: 7,
                        decoration: const BoxDecoration(
                          color: AppColors.cyan,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _emptyConversation() {
    final theme = Theme.of(context);
    final s = AppStrings.current;
    final prompts = [
      s.t('acp.suggest1'),
      s.t('acp.suggest2'),
      s.t('acp.suggest3'),
    ];
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: () => FocusManager.instance.primaryFocus?.unfocus(),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const ShellMark(size: 44),
              const SizedBox(height: 16),
              Text(s.t('acp.emptyTitle'), style: theme.textTheme.titleLarge),
              const SizedBox(height: 6),
              Text(
                s.t('acp.emptyBody'),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurface.withValues(alpha: 0.55),
                ),
              ),
              const SizedBox(height: 18),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  for (final prompt in prompts)
                    ActionChip(
                      label: Text(prompt),
                      onPressed: _task.canSend
                          ? () => _sendSuggestion(prompt)
                          : null,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
