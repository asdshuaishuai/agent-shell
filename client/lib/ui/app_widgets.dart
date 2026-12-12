import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'app_theme.dart';

Color colorFromHex(String hex, {Color fallback = AppColors.violet}) {
  final value = hex.replaceFirst('#', '');
  final parsed = int.tryParse(value, radix: 16);
  return parsed == null ? fallback : Color(0xFF000000 | parsed);
}

class ShellMark extends StatelessWidget {
  const ShellMark({super.key, this.size = 40});

  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.violet, AppColors.cyan],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(size * 0.3),
        boxShadow: [
          BoxShadow(
            color: AppColors.violet.withValues(alpha: 0.35),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Stack(
        children: [
          Positioned.fill(child: CustomPaint(painter: _ShellPainter())),
          Positioned(
            top: size * 0.12,
            left: size * 0.16,
            right: size * 0.40,
            child: Container(
              height: size * 0.09,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.24),
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ShellPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    for (var i = 0; i < 3; i++) {
      final inset = size.width * (0.15 + i * 0.14);
      final rect = Rect.fromCenter(
        center: center,
        width: size.width - inset * 2,
        height: size.height - inset * 2,
      );
      final rrect = RRect.fromRectAndRadius(
        rect,
        Radius.circular(rect.width * 0.26),
      );
      canvas.drawRRect(
        rrect,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = size.width * 0.045
          ..color = Colors.white.withValues(alpha: 0.92 - i * 0.22),
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class AppAvatar extends StatelessWidget {
  const AppAvatar({
    super.key,
    required this.name,
    required this.accent,
    this.size = 48,
    this.iconPath,
    this.iconAsset,
  });

  final String name;
  final String accent;
  final double size;

  /// Local file parsed from the site or agent. Falls back to initials.
  final String? iconPath;

  /// An image bundled with the app, shown while there is no [iconPath].
  final String? iconAsset;

  @override
  Widget build(BuildContext context) {
    final base = colorFromHex(accent);
    final second = Color.lerp(base, AppColors.cyan, 0.45) ?? base;
    final initial = name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase();
    final radius = BorderRadius.circular(size * 0.32);
    final file = iconPath;
    final asset = iconAsset;
    final ImageProvider? image = file != null
        ? FileImage(File(file))
        : asset == null
        ? null
        : AssetImage(asset);
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [base, second],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: radius,
        border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
        boxShadow: [
          BoxShadow(
            color: base.withValues(alpha: 0.28),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: image == null
          ? Center(
              child: Text(
                initial,
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                  fontSize: size * 0.36,
                  letterSpacing: -0.5,
                ),
              ),
            )
          : ColoredBox(
              color: Colors.white,
              child: Image(
                image: image,
                fit: BoxFit.cover,
                width: size,
                height: size,
                errorBuilder: (context, error, stack) => Center(
                  child: Text(
                    initial,
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: size * 0.36,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}

class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null)
            Icon(icon, size: 12, color: color)
          else
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
          const SizedBox(width: 5),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.onSurface.withValues(alpha: 0.86),
                letterSpacing: 0.3,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class SectionLabel extends StatelessWidget {
  const SectionLabel({
    super.key,
    required this.label,
    this.count,
    this.trailing,
  });

  final String label;
  final String? count;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Flexible(
          child: Text(
            label.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.5),
              letterSpacing: 1.2,
            ),
          ),
        ),
        if (count != null) ...[
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: theme.colorScheme.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(99),
            ),
            child: Text(
              count!,
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ),
        ],
        const Spacer(),
        ?trailing,
      ],
    );
  }
}

class SurfaceCard extends StatelessWidget {
  const SurfaceCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.onTap,
    this.onLongPress,
    this.color,
    this.borderColor,
    this.radius = 22,
    this.material = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final Color? color;
  final Color? borderColor;
  final double radius;

  /// Forces a [Material] surface so descendants such as [ListTile] or
  /// [ExpansionTile] can paint ink splashes on the card background.
  final bool material;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final radiusValue = BorderRadius.circular(radius);
    final background =
        color ??
        (dark
            ? const Color(0xFF171D2B).withValues(alpha: 0.94)
            : theme.colorScheme.surface.withValues(alpha: 0.95));
    final border = BorderSide(
      color:
          borderColor ??
          theme.colorScheme.outline.withValues(alpha: dark ? 0.9 : 0.75),
    );
    final shadows = [
      BoxShadow(
        color: Colors.black.withValues(alpha: dark ? 0.22 : 0.035),
        blurRadius: 18,
        offset: const Offset(0, 8),
      ),
    ];
    final content = Padding(padding: padding, child: child);

    final interactive = onTap != null || onLongPress != null;
    if (!interactive && !material) {
      return Container(
        decoration: BoxDecoration(
          color: background,
          borderRadius: radiusValue,
          border: Border.fromBorderSide(border),
          boxShadow: shadows,
        ),
        child: content,
      );
    }

    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: radiusValue, boxShadow: shadows),
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(borderRadius: radiusValue, side: border),
        clipBehavior: Clip.antiAlias,
        child: interactive
            ? InkWell(onTap: onTap, onLongPress: onLongPress, child: content)
            : content,
      ),
    );
  }
}

class GradientButton extends StatelessWidget {
  const GradientButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Opacity(
      opacity: enabled ? 1 : 0.45,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [AppColors.violet, Color(0xFF5B8CFF), AppColors.cyan],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: AppColors.violet.withValues(alpha: 0.32),
              blurRadius: 20,
              offset: const Offset(0, 9),
            ),
          ],
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onPressed,
            borderRadius: BorderRadius.circular(16),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, color: Colors.white, size: 19),
                  const SizedBox(width: 9),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        letterSpacing: 0.1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: Container(
          padding: padding,
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.42),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: child,
        ),
      ),
    );
  }
}

class IconOrb extends StatelessWidget {
  const IconOrb({
    super.key,
    required this.icon,
    required this.onPressed,
    this.tooltip,
    this.size = 44,
  });

  final IconData icon;
  final VoidCallback? onPressed;
  final String? tooltip;
  final double size;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.brightness == Brightness.dark
          ? const Color(0xFF1A2030).withValues(alpha: 0.92)
          : theme.colorScheme.surface.withValues(alpha: 0.85),
      shape: CircleBorder(
        side: BorderSide(
          color: theme.colorScheme.outline.withValues(alpha: 0.7),
        ),
      ),
      child: IconButton(
        tooltip: tooltip,
        onPressed: onPressed,
        icon: Icon(icon, size: size * 0.5),
        constraints: BoxConstraints.tightFor(width: size, height: size),
        padding: EdgeInsets.zero,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

/// The surface a docked part of the workbench is painted on. It is solid, so
/// text over it stays crisp, and a shade off the conversation's background.
Color panelColor(BuildContext context) {
  final theme = Theme.of(context);
  return theme.brightness == Brightness.dark
      ? AppColors.inkSurface
      : AppColors.paper;
}

/// The surface of the status bar: a shade off the panels above it, so the
/// line under them reads as theirs.
Color panelColorDark(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark ? AppColors.ink : const Color(0xFFEFF1F7);
}

/// Where the workbench's conversations are shown; the tab in front takes
/// the same colour, so it reads as part of what it names.
Color editorColor(BuildContext context) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  return dark ? const Color(0xFF0D1018) : Colors.white;
}

/// The line between two docked parts.
Color hairlineColor(BuildContext context) =>
    Theme.of(context).colorScheme.outline.withValues(alpha: 0.55);

/// Whether fingers, not a pointer, work this layout: targets grow, and the
/// line between two panels gets more to grab.
bool isTouchLayout(BuildContext context) {
  if (kIsWeb) return false;
  return switch (defaultTargetPlatform) {
    TargetPlatform.iOS || TargetPlatform.android => true,
    _ => false,
  };
}

/// A docked part of the workbench: a solid surface, a hairline on the sides
/// that face the work, and room for a header above what it holds.
///
/// The hairlines are painted over the surface rather than laid out around
/// it, so a panel given the exact height of its header still fits.
class PanelFrame extends StatelessWidget {
  const PanelFrame({
    super.key,
    required this.child,
    this.header,
    this.left = false,
    this.top = false,
    this.right = false,
  });

  final Widget child;
  final Widget? header;
  final bool left;
  final bool top;
  final bool right;

  @override
  Widget build(BuildContext context) {
    final line = BorderSide(color: hairlineColor(context));
    return Material(
      color: panelColor(context),
      child: Container(
        foregroundDecoration: BoxDecoration(
          border: Border(
            left: left ? line : BorderSide.none,
            top: top ? line : BorderSide.none,
            right: right ? line : BorderSide.none,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ?header,
            Expanded(child: child),
          ],
        ),
      ),
    );
  }
}

/// One tab of a [PanelTabs] row.
class PanelTab {
  const PanelTab({
    required this.id,
    required this.label,
    required this.icon,
    this.count = 0,
  });

  final String id;
  final String label;
  final IconData icon;

  /// How much the tab holds; nothing is shown for zero.
  final int count;
}

/// The tabs along the top of a docked panel, each with how much it holds.
///
/// Where the tabs would not fit with their names, they shrink to their icon
/// and count. A long name among short ones takes what the short ones leave,
/// where that is room for every name whole.
class PanelTabs extends StatelessWidget {
  const PanelTabs({
    super.key,
    required this.tabs,
    required this.selectedId,
    required this.onSelected,
    this.height = 36,
  });

  final List<PanelTab> tabs;
  final String selectedId;
  final ValueChanged<String> onSelected;

  /// On a phone the row is also the handle the panel is dragged by, so it is
  /// given the height of a touch target.
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        // Each tab's share of the row. A tab keeps its name while that fits
        // at all, and its icon while both fit: a narrow bar still says which
        // tab is which, where four tabs in a phone's handle show icons only.
        final share = constraints.maxWidth / tabs.length;
        final named = tabs.length <= 3 && share >= 72;
        final withIcon = !named || share >= 108;
        // Null where each takes an equal share.
        final widths = _widths(
          context,
          room: constraints.maxWidth,
          named: named,
          withIcon: withIcon,
        );
        return SizedBox(
          height: height,
          child: Row(
            children: [
              for (final (i, tab) in tabs.indexed)
                _TabBox(
                  width: widths?[i],
                  child: Tooltip(
                    message: tab.label,
                    child: Semantics(
                      button: true,
                      selected: tab.id == selectedId,
                      label: tab.label,
                      child: InkWell(
                        onTap: () => onSelected(tab.id),
                        child: Container(
                          constraints: BoxConstraints(minHeight: height),
                          padding: EdgeInsets.symmetric(
                            horizontal: named && !withIcon ? 5 : 8,
                          ),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: BorderSide(
                                color: tab.id == selectedId
                                    ? theme.colorScheme.primary
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (withIcon) ...[
                                Icon(
                                  tab.icon,
                                  size: 15,
                                  color: tab.id == selectedId
                                      ? theme.colorScheme.primary
                                      : theme.colorScheme.onSurface.withValues(
                                          alpha: 0.55,
                                        ),
                                ),
                                if (named) const SizedBox(width: 6),
                              ],
                              if (named)
                                Flexible(
                                  child: Text(
                                    tab.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium
                                        ?.copyWith(
                                          color: tab.id == selectedId
                                              ? theme.colorScheme.onSurface
                                              : theme.colorScheme.onSurface
                                                    .withValues(alpha: 0.6),
                                          fontWeight: tab.id == selectedId
                                              ? FontWeight.w600
                                              : FontWeight.w500,
                                        ),
                                  ),
                                ),
                              if (tab.count > 0) ...[
                                const SizedBox(width: 5),
                                Text(
                                  '${tab.count}',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    fontFamily: 'monospace',
                                    color: tab.id == selectedId
                                        ? theme.colorScheme.primary
                                        : theme.colorScheme.onSurface
                                              .withValues(alpha: 0.45),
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
            ],
          ),
        );
      },
    );
  }

  /// What each tab takes to say all of it, with what is left shared out
  /// equally. Null where an equal share of [room] cuts no name, or where the
  /// names do not fit whole however [room] is shared.
  List<double>? _widths(
    BuildContext context, {
    required double room,
    required bool named,
    required bool withIcon,
  }) {
    if (!named) return null;
    final theme = Theme.of(context);
    final scaler = MediaQuery.textScalerOf(context);
    final direction = Directionality.of(context);
    double text(String text, TextStyle? style) {
      final painter = TextPainter(
        text: TextSpan(text: text, style: style),
        maxLines: 1,
        textDirection: direction,
        textScaler: scaler,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    // As wide as the selected tab says it: the widest it is drawn.
    final label = theme.textTheme.labelMedium?.copyWith(
      fontWeight: FontWeight.w600,
    );
    final count = theme.textTheme.labelSmall?.copyWith(fontFamily: 'monospace');
    final wanted = [
      for (final tab in tabs)
        (named && !withIcon ? 10.0 : 16.0) +
            (withIcon ? 15 + (named ? 6 : 0) : 0) +
            text(tab.label, label) +
            (tab.count > 0 ? 5 + text('${tab.count}', count) : 0),
    ];
    final share = room / tabs.length;
    final whole = wanted.reduce((sum, width) => sum + width);
    if (wanted.every((width) => width <= share) || whole > room) return null;
    final spare = (room - whole) / tabs.length;
    return [for (final width in wanted) width + spare];
  }
}

/// A tab's place in the row: an equal share, or as wide as it was given.
class _TabBox extends StatelessWidget {
  const _TabBox({required this.child, this.width});

  final Widget child;

  /// Null for an equal share of what is left.
  final double? width;

  @override
  Widget build(BuildContext context) {
    final width = this.width;
    return width == null
        ? Expanded(child: child)
        : SizedBox(width: width, child: child);
  }
}

/// The handle between two panels that share an edge. Dragging it moves the
/// edge; double-clicking puts it back, see [onReset].
class Splitter extends StatelessWidget {
  const Splitter({
    super.key,
    required this.axis,
    required this.onDrag,
    this.onReset,
  });

  /// The edge's own direction: a vertical line between panels side by side.
  final Axis axis;

  /// How far the edge moved under the pointer.
  final ValueChanged<double> onDrag;
  final VoidCallback? onReset;

  /// How much room the handle takes across: more where a finger has to find
  /// it. What lays out around it asks this, so the panels keep their share.
  static double thicknessOf(BuildContext context) =>
      isTouchLayout(context) ? 20.0 : 6.0;

  @override
  Widget build(BuildContext context) {
    final thickness = thicknessOf(context);
    final line = hairlineColor(context);
    return MouseRegion(
      cursor: axis == Axis.vertical
          ? SystemMouseCursors.resizeLeftRight
          : SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragUpdate: axis == Axis.vertical
            ? (details) => onDrag(details.delta.dx)
            : null,
        onVerticalDragUpdate: axis == Axis.horizontal
            ? (details) => onDrag(details.delta.dy)
            : null,
        onDoubleTap: onReset,
        child: SizedBox(
          width: axis == Axis.vertical ? thickness : double.infinity,
          height: axis == Axis.vertical ? double.infinity : thickness,
          child: Center(
            child: axis == Axis.vertical
                ? Container(width: 1, color: line)
                : Container(height: 1, color: line),
          ),
        ),
      ),
    );
  }
}
