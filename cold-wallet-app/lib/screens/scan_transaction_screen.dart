import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/app_version.dart';
import 'package:quantus_cold_wallet/components/step_header.dart';
import 'package:quantus_cold_wallet/debug/debug_calls_screen.dart';
import 'package:quantus_cold_wallet/screens/near_signer_request_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_transaction_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_transaction_screen.dart';
import 'package:quantus_cold_wallet/services/near_decoder.dart';
import 'package:quantus_cold_wallet/services/near_signer/receiver.dart';
import 'package:quantus_cold_wallet/services/signing_scan.dart';

/// Step 1 of signing: scans a request on the shared [QuantusScanner] and
/// hands it to its review. The one camera reads both kinds of code: the
/// animated UR code the Quantus hot wallet shows, and the `NS1:` frames of a
/// computer that speaks NEAR Signer's camera protocol. Fails loudly on decode
/// errors.
class ScanTransactionScreen extends StatefulWidget {
  /// How long without a new frame before the header swaps in the scanning
  /// tips. Scanning never stops: the frames already collected stay, the
  /// counter keeps going, and only Back or Cancel leaves.
  static const stallTimeout = Duration(seconds: 3);

  final NearDecoder near;

  /// Makes the collector of the hot wallet's UR parts.
  final UrScanAccumulator Function() urCollector;

  const ScanTransactionScreen({super.key, this.near = const NearDecoder(), this.urCollector = UrScanAccumulator.new});

  @override
  State<ScanTransactionScreen> createState() => _ScanTransactionScreenState();
}

class _ScanTransactionScreenState extends State<ScanTransactionScreen> {
  static const _labels = ScannerLabels(
    back: 'Back',
    torch: 'Torch',
    gallery: 'Gallery',
    cameraUnavailable: 'Camera unavailable',
    cameraPermissionDenied: 'Grant camera access in Settings to scan the transaction QR.',
    retry: 'Try again',
  );

  // Unrestricted: the default DetectionSpeed.normal waits 250 ms between
  // detections, which caps an animated code at about 4 frames a second.
  // A code seen twice costs little: the scan drops it.
  final _controller = MobileScannerController(
    detectionSpeed: DetectionSpeed.unrestricted,
    formats: const [BarcodeFormat.qrCode],
  );
  late var _scan = SigningScan(ur: widget.urCollector);
  bool _opening = false;
  String? _error;
  Timer? _stallTimer;
  bool _stalled = false;

  @override
  void dispose() {
    _stallTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  /// Every new frame restarts the clock; when it runs out the header shows
  /// the tips. Armed only once a frame has arrived: with nothing received yet
  /// there is nothing to hint about.
  void _armStallTimer() {
    _stallTimer?.cancel();
    _stalled = false;
    _stallTimer = Timer(ScanTransactionScreen.stallTimeout, () {
      if (mounted) setState(() => _stalled = true);
    });
  }

  /// Takes every code in the picture: a computer may show several frames of
  /// one request side by side.
  void _onDetect(BarcodeCapture capture) {
    if (_opening) return;
    var added = false;
    try {
      for (final code in capture.barcodes.map((barcode) => barcode.rawValue).nonNulls) {
        added = _scan.add(code) || added;
        if (_scan.request != null) break;
      }
    } catch (error) {
      _fail(error);
      return;
    }
    if (!added) return;
    final request = _scan.request;
    if (request != null) {
      unawaited(_open(request));
      return;
    }
    setState(_armStallTimer);
  }

  Future<void> _open(ScannedRequest request) async {
    _stallTimer?.cancel();
    setState(() => _opening = true);
    try {
      await _controller.stop();
      final screen = switch (request) {
        UrScan(:final payload) => switch (AnySigningRequest.decode(payload)) {
          final SigningRequest request => SignTransactionScreen(request: request),
          final NearSigningRequest request => SignNearTransactionScreen(
            request: request,
            transaction: widget.near.transaction(request.transaction),
          ),
        },
        final NearSignerScan scan => nearSignerScreen(scan, widget.near),
      };
      if (!mounted) return;
      unawaited(Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => screen)));
    } catch (error) {
      _fail(error);
      if (mounted) await _controller.start();
    }
  }

  /// Reports why the codes led nowhere and starts over with none of them.
  void _fail(Object error) {
    debugPrint('Rejected signing request QR: $error');
    _stallTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _scan = SigningScan(ur: widget.urCollector);
      _opening = false;
      _stalled = false;
      _error = switch (error) {
        UrScanLimitException() => 'Too many unusable QR frames. Restart the transfer on your hot wallet.',
        ReceiveInvalid(:final reason) => reason,
        UnsupportedSigningRequestVersionException() => '${error.message}. $updateAppHint $currentAppVersion',
        FormatException() => 'Not a Quantus signing request: ${error.message}',
        // The NEAR decoder reports a malformed transaction as a bare string.
        String() => 'Could not read the NEAR transaction: $error',
        _ => 'Failed to decode QR: $error',
      };
    });
  }

  /// Simulators have no camera, so debug builds open the catalogue of every
  /// call the signer can review and inject one directly, exercising the same
  /// review → sign path a scan would reach.
  Future<void> _openDebugCalls() {
    return Navigator.push(context, MaterialPageRoute(builder: (_) => const DebugCallsScreen()));
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return QuantusScanner(
      controller: _controller,
      onDetect: _onDetect,
      labels: _labels,
      caption: StepHeader(
        step: 1,
        total: 3,
        title: _stalled ? 'Not picking up new frames' : 'Scan the transaction',
        subtitle: _stalled
            ? "Move the two screens further apart, turn the other screen's brightness up, and avoid glare."
            : "Hold this device over your phone's or computer's screen to load the transaction.",
      ),
      footer: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (error != null) ...[
            Text(error, style: context.themeTextV3.caption.copyWith(color: context.colorsV3.semanticEmber)),
            const SizedBox(height: 12),
          ],
          ScanProgress(label: 'RECEIVING TRANSACTION', scanned: _scan.scanned, total: _scan.total),
          const SizedBox(height: 20),
          QuantusButton.simple(
            label: 'Cancel Transaction',
            variant: ButtonVariant.underline,
            padding: const EdgeInsets.symmetric(vertical: 12),
            onTap: () => Navigator.pop(context),
          ),
          if (kDebugMode)
            QuantusButton.simple(
              label: 'Debug calls',
              variant: ButtonVariant.underline,
              padding: const EdgeInsets.symmetric(vertical: 12),
              onTap: _openDebugCalls,
            ),
        ],
      ),
    );
  }
}
