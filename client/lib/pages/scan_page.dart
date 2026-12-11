import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:url_launcher/url_launcher.dart';

import '../l10n/app_strings.dart';
import '../services/scan_payload.dart';
import '../ui/app_theme.dart';
import '../ui/app_widgets.dart';
import '../ui/haptics.dart';

class ScanPage extends StatefulWidget {
  const ScanPage({super.key, this.controller});

  /// Camera controller to scan with; tests hand in one that fails on demand.
  final MobileScannerController? controller;

  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage>
    with SingleTickerProviderStateMixin {
  late final MobileScannerController _controller =
      widget.controller ??
      MobileScannerController(
        detectionSpeed: DetectionSpeed.noDuplicates,
        formats: const [BarcodeFormat.qrCode],
      );
  late final AnimationController _scanLine;

  bool _handled = false;
  bool _switching = false;
  bool _cameraFailed = false;

  /// A retry is under way, and whether the last one failed again. Starting
  /// the camera clears its error first, so without these the error card would
  /// look untouched after a failed retry.
  bool _retrying = false;
  bool _retryFailed = false;

  @override
  void initState() {
    super.initState();
    _scanLine = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat();
  }

  void _markCameraFailed() {
    if (_cameraFailed) return;
    _cameraFailed = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_cameraFailed) return;
      _scanLine.stop();
      setState(() {});
    });
  }

  void _onDetect(BarcodeCapture capture) {
    if (!mounted || _handled || capture.barcodes.isEmpty) return;
    final raw = capture.barcodes.first.rawValue;
    if (raw == null || raw.trim().isEmpty) return;
    _handled = true;
    unawaited(HapticFeedback.mediumImpact());
    unawaited(_controller.stop());
    Navigator.of(context).pop(parseScanPayload(raw));
  }

  Future<void> _toggleTorch() async {
    unawaited(Haptics.tap());
    await _controller.toggleTorch();
    if (mounted) setState(() {});
  }

  Future<void> _switchCamera() async {
    if (_switching) return;
    _switching = true;
    unawaited(Haptics.tap());
    try {
      await _controller.switchCamera();
    } on Object {
      // Some devices expose a single camera; keep scanning on the current one.
    } finally {
      _switching = false;
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _scanLine.dispose();
    unawaited(_controller.dispose());
    super.dispose();
  }

  void _close() {
    unawaited(Haptics.tap());
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // Camera pages on iOS are dismissed by swiping down, even when the
          // camera preview is black.
          onVerticalDragEnd: (details) {
            if ((details.primaryVelocity ?? 0) > 450) _close();
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              MobileScanner(
                controller: _controller,
                onDetect: _onDetect,
                errorBuilder: (context, error) {
                  _markCameraFailed();
                  return _cameraError(error);
                },
              ),
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.72),
                        Colors.transparent,
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.82),
                      ],
                      stops: const [0, 0.26, 0.6, 1],
                    ),
                  ),
                ),
              ),
              if (!_cameraFailed)
                Center(child: _ScanFrame(animation: _scanLine)),
              // Positioned overlays keep the header pinned to the top even
              // though the Stack expands its children.
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(bottom: false, child: _header()),
              ),
              if (!_cameraFailed)
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: SafeArea(top: false, child: _hint()),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: GlassPanel(
        padding: const EdgeInsets.all(8),
        child: Row(
          children: [
            IconButton(
              tooltip: AppStrings.current.t('common.close'),
              onPressed: _close,
              color: Colors.white,
              style: IconButton.styleFrom(
                backgroundColor: Colors.white.withValues(alpha: 0.12),
              ),
              icon: const Icon(Icons.close_rounded),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    AppStrings.current.t('scan.title'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    AppStrings.current.t('scan.subtitle'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white60, fontSize: 11),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: AppStrings.current.t('scan.switchCamera'),
              onPressed: _switchCamera,
              color: Colors.white,
              icon: const Icon(Icons.cameraswitch_rounded),
            ),
            IconButton(
              tooltip: AppStrings.current.t('scan.torch'),
              onPressed: _toggleTorch,
              color: _controller.torchEnabled ? AppColors.amber : Colors.white,
              icon: Icon(
                _controller.torchEnabled
                    ? Icons.flashlight_on_rounded
                    : Icons.flashlight_off_rounded,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _hint() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 18),
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(99),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.qr_code_scanner_rounded,
                size: 16,
                color: AppColors.cyan,
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  AppStrings.current.t('scan.hint'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white70, fontSize: 12),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSettings() async {
    unawaited(Haptics.tap());
    try {
      await launchUrl(Uri.parse('app-settings:'));
    } on Object {
      // Settings cannot be opened from some managed devices.
    }
  }

  Future<void> _retryCamera() async {
    if (_retrying) return;
    unawaited(Haptics.tap());
    setState(() {
      _retrying = true;
      _retryFailed = false;
      // Starting clears the controller's error, so the error card is about
      // to make way for the preview: the frame and the hint return with it.
      _cameraFailed = false;
    });
    if (!_scanLine.isAnimating) _scanLine.repeat();
    try {
      await _controller.stop();
    } on Object {
      // Not started yet.
    }
    Object? failure;
    try {
      await _controller.start();
    } on Object catch (error) {
      failure = error;
    }
    if (!mounted) return;
    // The controller keeps a camera failure to itself instead of throwing.
    final failed = failure ?? _controller.value.error;
    setState(() {
      _retrying = false;
      _cameraFailed = failed != null;
      _retryFailed = failed != null;
    });
    if (failed != null) _scanLine.stop();
  }

  Widget _cameraError(MobileScannerException error) {
    debugPrint(
      'AgentShell scanner error: ${error.errorCode.name} '
      '${error.errorDetails?.message ?? ''}',
    );
    final s = AppStrings.current;
    final denied = error.errorCode == MobileScannerErrorCode.permissionDenied;
    return Container(
      color: Colors.black,
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(28),
            child: GlassPanel(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    denied
                        ? Icons.no_photography_outlined
                        : Icons.camera_alt_outlined,
                    color: Colors.white,
                    size: 42,
                  ),
                  const SizedBox(height: 14),
                  Text(
                    denied
                        ? s.t('scan.permissionTitle')
                        : s.t('scan.cameraUnavailable'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    denied
                        ? s.t('scan.permissionBody')
                        : error.errorDetails?.message ?? s.t('scan.cameraHint'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white60),
                  ),
                  if (_retryFailed) ...[
                    const SizedBox(height: 10),
                    Text(
                      s.t('scan.retryFailed'),
                      textAlign: TextAlign.center,
                      style: const TextStyle(color: Colors.white60),
                    ),
                  ],
                  const SizedBox(height: 18),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      if (denied)
                        FilledButton.tonal(
                          onPressed: _openSettings,
                          child: Text(s.t('scan.openSettings')),
                        ),
                      OutlinedButton(
                        onPressed: _retrying ? null : _retryCamera,
                        child: _retrying
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : Text(s.t('common.retry')),
                      ),
                      TextButton(
                        onPressed: _close,
                        child: Text(s.t('common.back')),
                      ),
                    ],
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

class _ScanFrame extends StatelessWidget {
  const _ScanFrame({required this.animation});

  final Animation<double> animation;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.sizeOf(context);
    final size = math.min(264.0, math.min(media.width, media.height) * 0.62);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Positioned.fill(
            child: CustomPaint(
              painter: _CornerPainter(
                color: Colors.white.withValues(alpha: 0.92),
              ),
            ),
          ),
          AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              return Align(
                alignment: Alignment(0, animation.value * 2 - 1),
                child: Container(
                  height: 2,
                  margin: const EdgeInsets.symmetric(horizontal: 18),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        AppColors.cyan.withValues(alpha: 0),
                        AppColors.cyan,
                        AppColors.cyan.withValues(alpha: 0),
                      ],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: AppColors.cyan.withValues(alpha: 0.65),
                        blurRadius: 10,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}

class _CornerPainter extends CustomPainter {
  const _CornerPainter({required this.color});

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    const corner = 30.0;
    const radius = 12.0;

    final paths = <Path>[
      Path()
        ..moveTo(0, corner)
        ..lineTo(0, radius)
        ..quadraticBezierTo(0, 0, radius, 0)
        ..lineTo(corner, 0),
      Path()
        ..moveTo(size.width - corner, 0)
        ..lineTo(size.width - radius, 0)
        ..quadraticBezierTo(size.width, 0, size.width, radius)
        ..lineTo(size.width, corner),
      Path()
        ..moveTo(size.width, size.height - corner)
        ..lineTo(size.width, size.height - radius)
        ..quadraticBezierTo(
          size.width,
          size.height,
          size.width - radius,
          size.height,
        )
        ..lineTo(size.width - corner, size.height),
      Path()
        ..moveTo(corner, size.height)
        ..lineTo(radius, size.height)
        ..quadraticBezierTo(0, size.height, 0, size.height - radius)
        ..lineTo(0, size.height - corner),
    ];
    for (final path in paths) {
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _CornerPainter oldDelegate) =>
      oldDelegate.color != color;
}
