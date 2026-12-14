import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:quantus_cold_wallet/components/near_signer_answer_panel.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/services/near_decoder.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/services/near_signer/receiver.dart';
import 'package:quantus_cold_wallet/services/near_signer/text_codecs.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'account_fixtures.dart';

/// The path NEAR's Ledger app uses first, as a request carries it.
const nearPath = "m/44'/397'/0'/0'/1'";

/// A NEAR Signer message: [instruction], the path [levels] hardened, [payload].
Uint8List nearSignerMessage(
  int instruction, [
  List<int> payload = const [],
  List<int> levels = const [44, 397, 0, 0, 1],
]) {
  final path = ByteData(levels.length * 4);
  for (final (level, index) in levels.indexed) {
    path.setUint32(level * 4, 0x80000000 + index);
  }
  return Uint8List.fromList([instruction, ...path.buffer.asUint8List(), ...payload]);
}

/// The request a computer made in session [sessionId].
NearSignerRequest nearSignerRequest(
  NearSignerRequestKind kind, {
  List<int> payload = const [],
  int sessionId = 0x0A0B0C0D,
}) => NearSignerRequest.parse(
  nearSignerMessage(kind.instruction | NearSignerRequest.mlDsa65Flag, payload),
  sessionId: sessionId,
);

/// An answer as the computer reads it off the codes.
class ReadAnswer {
  final int sessionId;
  final int status;
  final Uint8List result;

  ReadAnswer(Uint8List bytes)
    : sessionId = ByteData.sublistView(bytes).getUint32(1),
      status = ByteData.sublistView(bytes).getUint16(5),
      result = Uint8List.sublistView(bytes, 7, bytes.length - 4) {
    expect(bytes[0], 0x02, reason: 'an answer is type 02');
    expect(
      ByteData.sublistView(bytes).getUint32(bytes.length - 4),
      Crc32.of(Uint8List.sublistView(bytes, 0, bytes.length - 4)),
      reason: 'the checksum covers everything before it',
    );
  }

  /// Reassembles the answer from the looping [frames], as a camera that sees
  /// each of them once does.
  factory ReadAnswer.fromFrames(List<String> frames) {
    final receiver = NearSignerReceiver(answers: true);
    for (final frame in frames) {
      final outcome = receiver.receive(frame);
      if (outcome is ReceiveComplete) return ReadAnswer(outcome.message);
    }
    throw StateError('The ${frames.length} frames do not add up to an answer');
  }
}

/// A UR collector whose checks need no Rust library: [parts] different codes
/// that start with `ur:` make up [payload].
UrScanAccumulator Function() fakeUrCollector({
  int parts = 3,
  int maxParts = 8,
  List<int> payload = const [1, 2, 3],
  Object? decodeError,
}) =>
    () => UrScanAccumulator(
      isAcceptable: (part) => part.startsWith('ur:'),
      isComplete: (seen) => seen.length >= parts,
      decode: (seen) => decodeError == null ? Uint8List.fromList(payload) : throw decodeError,
      maxParts: maxParts,
    );

/// Stands in for the Rust decoders: answers what a test gives it and, like
/// them, throws a bare string for bytes it does not read.
class FakeNearDecoder extends NearDecoder {
  final NearTransaction? asTransaction;
  final NearTransaction? asDelegateAction;
  final NearMessage? asMessage;

  const FakeNearDecoder({this.asTransaction, this.asDelegateAction, this.asMessage});

  @override
  NearTransaction transaction(List<int> bytes) => asTransaction ?? (throw 'not a transaction: ${bytes.length} bytes');

  @override
  NearTransaction delegateAction(List<int> bytes) =>
      asDelegateAction ?? (throw 'not a delegate action: ${bytes.length} bytes');

  @override
  NearMessage message(List<int> bytes) => asMessage ?? (throw 'not a message: ${bytes.length} bytes');

  @override
  String accountOf(List<int> publicKey) => '0uaccountofkey${publicKey.first}';
}

/// An unlocked wallet whose keys and signatures need no Rust library. An
/// account's key is 1952 bytes of the position it was added at, and a
/// signature is 3309 bytes of [signatureByte].
class NearTestWallet extends WalletController {
  static const signatureByte = 0x5A;

  final Map<String, ColdAccount> accounts;
  final WalletStatus status;

  /// What each approval asked for.
  final signedBy = <String>[];
  final signedKinds = <NearPayloadKind>[];
  final signedPayloads = <List<int>>[];

  /// When set, signing throws this.
  Object? failure;

  NearTestWallet(this.accounts, {this.status = WalletStatus.unlocked});

  @override
  WalletState build() => WalletState(status: status);

  @override
  Map<String, ColdAccount> get addresses => accounts;

  @override
  Uint8List publicKeyOf(String address) {
    final position = accounts.keys.toList().indexOf(address);
    if (position < 0) throw StateError('$address is not in this wallet');
    return Uint8List(1952)..fillRange(0, 1952, position + 1);
  }

  @override
  Future<Uint8List> signNear(String address, NearPayloadKind kind, List<int> payload) async {
    signedBy.add(address);
    signedKinds.add(kind);
    signedPayloads.add(payload);
    final failure = this.failure;
    if (failure != null) throw failure;
    return Uint8List.fromList([...List.filled(3309, signatureByte), ...publicKeyOf(address)]);
  }
}

/// Shows [code] to the scanner on screen.
void showCode(WidgetTester tester, String code) => showCodes(tester, [code]);

/// Shows [codes] to the scanner on screen in one picture.
void showCodes(WidgetTester tester, List<String> codes) => tester
    .widget<QuantusScanner>(find.byType(QuantusScanner))
    .onDetect(BarcodeCapture(barcodes: [for (final code in codes) Barcode(rawValue: code)]));

/// Opens [screen] from a home route over [wallet], so a flow that pops to the
/// first route has somewhere to land.
Future<void> pumpOverWallet(WidgetTester tester, NearTestWallet wallet, Widget screen) async {
  await tester.pumpWidget(
    ProviderScope(overrides: [walletControllerProvider.overrideWith(() => wallet)], child: coldApp(launcher(screen))),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

/// Lets a route change finish while a looping code keeps the screen from
/// settling.
Future<void> pumpRoute(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
}

/// The answer on screen, as a camera reads it off the code or codes shown.
ReadAnswer answerOnScreen(WidgetTester tester) {
  final codes = tester.widget<AnimatedUrQr>(find.byType(AnimatedUrQr)).parts;
  if (codes.length > 1) return ReadAnswer.fromFrames(codes);
  final shown = tester.widget<NearSignerAnswerPanel>(find.byType(NearSignerAnswerPanel)).answer;
  expect(codes.single, shown.text, reason: 'the single code is the answer in Crockford base32');
  return ReadAnswer(shown.bytes);
}
