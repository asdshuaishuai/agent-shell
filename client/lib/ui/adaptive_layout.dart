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

/// The narrowest a conversation stays readable. Bars give way, or shrink,
/// before it does.
const conversationMinWidth = 480.0;

/// Whether the auxiliary bar is shown beside the conversation. The activity
/// bar and the sidebar come with [useWorkspaceSplit] itself.
bool useAuxiliaryBar(Size size) =>
    useWorkspaceSplit(size) && size.width >= auxiliaryBarMinWidth;

/// Whether two conversations may be shown side by side.
bool useSideBySide(Size size) =>
    useWorkspaceSplit(size) && size.width >= sideBySideMinWidth;
