import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../services/remote_fetch.dart';

/// An image whose URL came out of agent output.
///
/// It is fetched through [RemoteFetch] (private networks refused, redirects
/// re-checked, size capped, at most four downloads at a time) and decoded at a
/// bounded width so a large source cannot claim the whole image cache.
class RemoteImage extends StatefulWidget {
  const RemoteImage({super.key, required this.uri, required this.fallback});

  final Uri uri;

  /// Shown while the URL is refused or the body is not a decodable image.
  final WidgetBuilder fallback;

  @override
  State<RemoteImage> createState() => _RemoteImageState();
}

class _RemoteImageState extends State<RemoteImage> {
  static const _maxDecodeWidth = 1400;

  Uint8List? _bytes;
  bool _failed = false;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(RemoteImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uri != widget.uri) {
      _bytes = null;
      _failed = false;
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final bytes = await RemoteFetch.image(widget.uri);
    // The message may have been rebuilt for another URL while downloading.
    if (!mounted || generation != _generation) return;
    setState(() {
      _bytes = bytes;
      _failed = bytes == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final bytes = _bytes;
    if (bytes == null) {
      if (_failed) return widget.fallback(context);
      final theme = Theme.of(context);
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: theme.colorScheme.onSurface.withValues(alpha: 0.4),
          ),
        ),
      );
    }
    return Image.memory(
      bytes,
      fit: BoxFit.contain,
      cacheWidth: _maxDecodeWidth,
      gaplessPlayback: true,
      errorBuilder: (context, error, stackTrace) => widget.fallback(context),
    );
  }
}
