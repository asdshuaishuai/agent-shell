import 'dart:ui';

/// Wide layouts are only used by tablet-class and unfolded foldable devices in
/// landscape. A phone in landscape still behaves like a phone, and a tablet in
/// portrait keeps the same single-column chat as a phone.
bool useWorkspaceSplit(Size size) {
  return size.shortestSide >= 600 &&
      size.width > size.height &&
      size.width >= 700;
}

/// From this width on, the workbench's plan / usage bar fits beside the
/// conversation without squeezing it.
const auxiliaryBarMinWidth = 1180.0;

/// From this width on, two conversations fit side by side.
const sideBySideMinWidth = 1440.0;

/// From this width on, the plan / usage bar fits beside two conversations as
/// well: the strip of agents, the sidebar as it starts, both bars at their
/// narrowest, and the edges between them.
const sideBySideAuxMinWidth = 1540.0;

/// The narrowest a conversation stays readable. Bars give way, or shrink,
/// before it does.
const conversationMinWidth = 480.0;

/// Whether the auxiliary bar is shown beside the conversation. The activity
/// bar and the sidebar come with [useWorkspaceSplit] itself.
///
/// Beside two conversations ([split]) the bar only fits from
/// [sideBySideAuxMinWidth]; in a narrower window it gives way to them, since
/// the plan can float over the transcript, and the usage and the subagents
/// have the panel under it.
bool useAuxiliaryBar(Size size, {bool split = false}) =>
    useWorkspaceSplit(size) &&
    size.width >= auxiliaryBarMinWidth &&
    (!split || size.width >= sideBySideAuxMinWidth);

/// Whether two conversations may be shown side by side.
bool useSideBySide(Size size) =>
    useWorkspaceSplit(size) && size.width >= sideBySideMinWidth;
