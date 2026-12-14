import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/signing_refusal_view.dart';
import 'package:quantus_cold_wallet/screens/share_near_key_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_message_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_transaction_screen.dart';
import 'package:quantus_cold_wallet/services/near_decoder.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/services/signing_scan.dart';
import 'package:quantus_cold_wallet/ui/asker.dart';

/// Where a scanned NEAR Signer request leads: the review of what it asks for,
/// or the refusal that tells the computer why this wallet does not answer it.
Widget nearSignerScreen(NearSignerScan scan, NearDecoder near) {
  final NearSignerRequest request;
  try {
    request = NearSignerRequest.parse(scan.message, sessionId: scan.sessionId);
  } on NearSignerRefused catch (refused) {
    debugPrint('$refused');
    final (title, message) = switch (refused.status) {
      _ when refused.classicKey => (
        'Classic key asked for',
        'Your computer asked for a classic (ed25519) key. This wallet holds quantum-safe (ML-DSA-65) keys only. '
            'Choose the quantum-safe account on your computer and ask again.',
      ),
      NearSignerStatus.unknownInstruction => (
        'Unknown request',
        'Your computer asked for something this wallet does not do. It signs NEAR transactions, delegate actions '
            'and messages, and shares public keys.',
      ),
      NearSignerStatus.badPath => (
        'Not a NEAR key path',
        "The request asks for a key outside m/44'/397', where NEAR keys are. This wallet does not answer it.",
      ),
      NearSignerStatus.invalidData => (
        'Unreadable request',
        'The codes held no complete request: it is cut short, or its packed part does not unpack to the length it '
            'states.',
      ),
      final other => throw StateError('${other.name} is not a status a request is refused with before it is read'),
    };
    return _refusal(
      NearSignerResponse(sessionId: scan.sessionId, status: refused.status),
      title: title,
      message: message,
      detail: 'Status ${refused.status.word.toRadixString(16).toUpperCase()}',
    );
  }
  try {
    return switch (request.kind) {
      NearSignerRequestKind.transaction => SignNearTransactionScreen.nearSigner(
        request,
        transaction: near.transaction(request.payload),
      ),
      NearSignerRequestKind.delegateAction => SignNearTransactionScreen.nearSigner(
        request,
        transaction: near.delegateAction(request.payload),
      ),
      NearSignerRequestKind.message => SignNearMessageScreen(request: request, message: near.message(request.payload)),
      NearSignerRequestKind.publicKey => ShareNearKeyScreen(request: request, near: near),
    };
  } on String catch (error) {
    // The Rust decoders report bytes they cannot read as a bare string.
    debugPrint('Unreadable NEAR Signer ${request.kind.name}: $error');
    return _refusal(
      request.refusal(NearSignerStatus.parseFailed),
      title: 'Unreadable request',
      message: 'The request does not hold what it says it holds, so there is nothing here to check or sign.',
      detail: error,
    );
  }
}

Widget _refusal(NearSignerResponse answer, {required String title, required String message, required String detail}) =>
    SigningRefusalView(
      appBarTitle: 'Sign',
      title: title,
      message: message,
      detail: Builder(
        builder: (context) => Text(
          detail,
          style: context.themeTextV3.body.copyWith(color: context.colorsV3.textMuted),
          textAlign: TextAlign.center,
        ),
      ),
      answer: answer,
      asker: Asker.computer,
      what: 'request',
    );
