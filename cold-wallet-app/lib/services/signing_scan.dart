import 'dart:typed_data';

import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/receiver.dart';

/// What a finished scan holds.
sealed class ScannedRequest {
  const ScannedRequest();
}

/// The payload of the animated UR code the Quantus hot wallet shows.
class UrScan extends ScannedRequest {
  final Uint8List payload;

  const UrScan(this.payload);
}

/// The message of a NEAR Signer camera transfer and the session it came in.
class NearSignerScan extends ScannedRequest {
  final int sessionId;
  final Uint8List message;

  const NearSignerScan({required this.sessionId, required this.message});
}

/// Collects the QR codes the camera sees into one signing request, whichever
/// transfer is on show: UR parts from the Quantus hot wallet, or `NS1:` frames
/// from a computer that speaks NEAR Signer's camera protocol. Each kind keeps
/// its own state, so a stray code of the other disturbs nothing.
class SigningScan {
  /// [ur] makes the collector of UR parts, on the first code that is not an
  /// `NS1:` frame.
  SigningScan({UrScanAccumulator Function() ur = UrScanAccumulator.new}) : _newUr = ur;

  final UrScanAccumulator Function() _newUr;
  late final _ur = _newUr();
  final _nearSigner = NearSignerReceiver();

  /// Codes received of the transfer that last advanced.
  int scanned = 0;

  /// Codes that transfer takes, once it has said.
  int? total;

  /// The request, once the codes add up to one.
  ScannedRequest? request;

  /// Takes the text of one code in view. False when it adds nothing: no code
  /// of either transfer, or one already seen.
  ///
  /// Throws [UrScanLimitException] when UR parts pile up without completing,
  /// [ReceiveInvalid] when `NS1:` frames contradict each other, and whatever
  /// the UR decoder reports. After any of them this scan is spent.
  bool add(String code) => code.startsWith(NearSignerFrame.prefix) ? _addNearSigner(code) : _addUr(code);

  bool _addUr(String code) {
    switch (_ur.add(code)) {
      case UrScanIgnored():
        return false;
      case UrScanOverflow():
        throw const UrScanLimitException();
      case UrScanFailed(:final error):
        throw error;
      case UrScanComplete(:final payload):
        request = UrScan(payload);
      case UrScanProgress():
    }
    scanned = _ur.scanned;
    total = _ur.total;
    return true;
  }

  bool _addNearSigner(String code) {
    final outcome = _nearSigner.receive(code);
    switch (outcome) {
      case NotAFrame() || DuplicateFrame() || OtherSession():
        return false;
      case ReceiveInvalid():
        throw outcome;
      case ReceiveProgress() || ReceiveComplete():
        final progress = _nearSigner.progress!;
        scanned = progress.known;
        total = progress.total;
        if (outcome is ReceiveComplete) {
          request = NearSignerScan(sessionId: progress.sessionId, message: outcome.message);
        }
        return true;
    }
  }
}
