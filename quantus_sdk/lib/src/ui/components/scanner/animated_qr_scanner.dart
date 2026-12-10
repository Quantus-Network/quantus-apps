import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Reported through [AnimatedQrScanner.onError] when [maxUrScanParts] frames
/// arrive without completing a payload.
class UrScanLimitException implements Exception {
  const UrScanLimitException();

  @override
  String toString() => 'Scan did not complete within $maxUrScanParts frames';
}

/// Scans an animated UR QR code on [QuantusScanner], accumulating frames until
/// the payload is complete and showing how many have arrived.
///
/// A failed decode or [onComplete] is reported through [onError], then the
/// frames are dropped and scanning starts over.
class AnimatedQrScanner extends StatefulWidget {
  final Future<void> Function(Uint8List payload) onComplete;
  final FutureOr<void> Function(Object error) onError;

  /// Called for every new frame, so the caller can tell a stalled scan.
  final VoidCallback? onFrame;
  final ScannerLabels labels;
  final String progressLabel;
  final Widget? caption;

  /// Shown over the screen while [onComplete] runs.
  final String? busyLabel;
  final String? errorText;

  /// Stacked under the progress bar.
  final List<Widget> footerActions;
  final Future<List<String>> Function()? debugPartsBuilder;
  final String debugActionLabel;

  const AnimatedQrScanner({
    super.key,
    required this.onComplete,
    required this.onError,
    required this.labels,
    required this.progressLabel,
    this.onFrame,
    this.caption,
    this.busyLabel,
    this.errorText,
    this.footerActions = const [],
    this.debugPartsBuilder,
    this.debugActionLabel = 'DEBUG: Simulate scan',
  });

  @override
  State<AnimatedQrScanner> createState() => _AnimatedQrScannerState();
}

class _AnimatedQrScannerState extends State<AnimatedQrScanner> {
  // Unrestricted: the default DetectionSpeed.normal enforces a 250ms timeout
  // between detections, capping an animated QR at ~4 frames/second. Duplicate
  // deliveries are cheap: the accumulator ignores a frame already read.
  final MobileScannerController _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.unrestricted,
    formats: const [BarcodeFormat.qrCode],
  );
  final UrScanAccumulator _frames = UrScanAccumulator();

  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    final code = capture.barcodes.firstOrNull?.rawValue;
    if (code != null) _accept(code);
  }

  void _accept(String code) {
    if (_done) return;
    switch (_frames.add(code)) {
      case UrScanIgnored():
        return;
      case UrScanProgress():
        widget.onFrame?.call();
        setState(() {});
      // The frame limit bounds what a hostile animation can make the scan
      // keep; reaching it means the frames can never complete, so say so
      // rather than drop frames in silence.
      case UrScanOverflow():
        debugPrint('Animated QR scan limit hit: $maxUrScanParts parts accumulated without completing');
        setState(() {});
        unawaited(_report(const UrScanLimitException()));
      case UrScanFailed(:final error):
        widget.onFrame?.call();
        setState(() {});
        unawaited(_report(error));
      case UrScanComplete(:final payload):
        widget.onFrame?.call();
        unawaited(_complete(payload));
    }
  }

  Future<void> _report(Object error) async => widget.onError(error);

  Future<void> _complete(Uint8List payload) async {
    setState(() => _done = true);
    try {
      await _controller.stop();
      await widget.onComplete(payload);
    } catch (error) {
      try {
        await widget.onError(error);
      } finally {
        if (mounted) {
          setState(() {
            _done = false;
            _frames.reset();
          });
          await _controller.start();
        }
      }
    }
  }

  /// Feeds the debug frames through the same path as the camera, paced so the
  /// progress can be watched.
  Future<void> _simulateScan() async {
    final List<String> parts;
    try {
      parts = await widget.debugPartsBuilder!();
    } catch (error) {
      await widget.onError(error);
      return;
    }
    for (final part in parts) {
      if (!mounted || _done) return;
      _accept(part);
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
  }

  @override
  Widget build(BuildContext context) {
    final errorText = widget.errorText;

    return QuantusScanner(
      controller: _controller,
      onDetect: _onDetect,
      labels: widget.labels,
      caption: widget.caption,
      busyLabel: _done ? widget.busyLabel : null,
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (errorText != null) ...[
            Text(errorText, style: context.themeTextV3.caption.copyWith(color: context.colorsV3.semanticEmber)),
            const SizedBox(height: 12),
          ],
          ScanProgress(label: widget.progressLabel, scanned: _frames.scanned, total: _frames.total),
          if (widget.debugPartsBuilder != null && !_done) ...[
            const SizedBox(height: 16),
            QuantusButton.simple(label: widget.debugActionLabel, onTap: _simulateScan, variant: ButtonVariant.danger),
          ],
          ...widget.footerActions,
        ],
      ),
    );
  }
}
