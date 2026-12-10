import 'dart:ui';

/// Wide layouts are only used by tablet-class and unfolded foldable devices in
/// landscape. A phone in landscape still behaves like a phone, and a tablet in
/// portrait keeps the same single-column chat as a phone.
bool useWorkspaceSplit(Size size) {
  return size.shortestSide >= 600 &&
      size.width > size.height &&
      size.width >= 700;
}
