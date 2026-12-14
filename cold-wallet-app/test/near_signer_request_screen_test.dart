import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/screens/near_signer_request_screen.dart';
import 'package:quantus_cold_wallet/screens/share_near_key_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_message_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_transaction_screen.dart';
import 'package:quantus_cold_wallet/services/near_decoder.dart';
import 'package:quantus_cold_wallet/services/signing_scan.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/near_signer_fakes.dart';

const near65 = 'qzmNaLjPU7hcvkjHpGmrVDPD9y12vdAFimCSrP1GkhVFJMaUq';
const session = 0x51DE0042;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CheckphraseText.resolveOverride = (_) async => 'amber glacier quartz';

  NearTestWallet wallet() =>
      NearTestWallet({near65: ColdAccount(label: 'NEAR key', index: 0, scheme: DilithiumScheme.mlDsa65)});

  NearTransaction transaction(NearTestWallet wallet, {BigInt? maxBlockHeight}) => NearTransaction(
    signerId: 'alice.testnet',
    publicKey: 'ml-dsa-65:7Kq',
    publicKeyBytes: wallet.publicKeyOf(near65),
    signsWithMlDsa65: true,
    nonce: BigInt.from(42),
    receiverId: 'bob.testnet',
    blockHash: maxBlockHeight == null ? '3KLgJ' : '',
    maxBlockHeight: maxBlockHeight,
    hash: Uint8List(32),
    actions: [NearAction(kind: NearActionKind.transfer, amount: BigInt.one, fullAccess: false, methodNames: const [])],
  );

  final message = NearMessage(
    message: 'Login to app',
    nonce: Uint8List(32),
    recipient: 'app.near',
    hash: Uint8List(32),
  );

  Future<void> open(WidgetTester tester, Uint8List scanned, NearDecoder near, {NearTestWallet? over}) => pumpOverWallet(
    tester,
    over ?? wallet(),
    Builder(
      builder: (_) => nearSignerScreen(NearSignerScan(sessionId: session, message: scanned), near),
    ),
  );

  testWidgets('a transaction opens its review', (tester) async {
    final signer = wallet();
    await open(tester, nearSignerMessage(0x42, [1]), FakeNearDecoder(asTransaction: transaction(signer)), over: signer);

    expect(find.byType(SignNearTransactionScreen), findsOneWidget);
    expect(find.text('NETWORK NOT STATED'), findsOneWidget);
    expect(find.text('Meta transaction'), findsNothing);
  });

  testWidgets('a delegate action opens the review of a meta transaction', (tester) async {
    final signer = wallet();
    await open(
      tester,
      nearSignerMessage(0x48, [1]),
      FakeNearDecoder(asDelegateAction: transaction(signer, maxBlockHeight: BigInt.from(77))),
      over: signer,
    );

    expect(find.byType(SignNearTransactionScreen), findsOneWidget);
    expect(find.text('Meta transaction'), findsOneWidget);
    expect(find.textContaining('until block 77'), findsOneWidget);
  });

  testWidgets('a message opens its review', (tester) async {
    await open(tester, nearSignerMessage(0x47, [1]), FakeNearDecoder(asMessage: message));

    expect(find.byType(SignNearMessageScreen), findsOneWidget);
    expect(find.text('Login to app'), findsOneWidget);
  });

  testWidgets('a public key request opens the key sharing screen', (tester) async {
    await open(tester, nearSignerMessage(0x44), const FakeNearDecoder());

    expect(find.byType(ShareNearKeyScreen), findsOneWidget);
  });

  testWidgets('an instruction this wallet does not know is refused with 6D00', (tester) async {
    await open(tester, nearSignerMessage(0x45, [1]), const FakeNearDecoder());

    expect(find.text('Unknown request'), findsOneWidget);
    expect(find.text('Status 6D00'), findsOneWidget);
    expect(find.text('Nothing was signed.'), findsOneWidget);
    final answer = answerOnScreen(tester);
    expect((answer.sessionId, answer.status, answer.result.length), (session, 0x6D00, 0));

    await tester.ensureVisible(find.text('Reject'));
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The request was discarded on this device'), findsOneWidget);
    expect(find.text("Don't retry from the same computer"), findsOneWidget);
  });

  testWidgets('a key path outside NEAR\'s is refused with B00B', (tester) async {
    await open(tester, nearSignerMessage(0x42, [1], [44, 60, 0, 0, 1]), const FakeNearDecoder());

    expect(find.text('Not a NEAR key path'), findsOneWidget);
    expect(find.text('Status B00B'), findsOneWidget);
    expect(answerOnScreen(tester).status, 0xB00B);
  });

  for (final instruction in [0x04, 0x02, 0x07, 0x08, 0x82]) {
    testWidgets('a request for a classic key (${instruction.toRadixString(16)}) is refused with B00B and says why', (
      tester,
    ) async {
      final holder = wallet();
      final payload = instruction == 0x04 ? const <int>[] : [1];
      await open(tester, nearSignerMessage(instruction, payload), const FakeNearDecoder(), over: holder);

      expect(find.text('Classic key asked for'), findsOneWidget);
      expect(find.textContaining('This wallet holds quantum-safe (ML-DSA-65) keys only.'), findsOneWidget);
      expect(find.text('Status B00B'), findsOneWidget);
      expect(answerOnScreen(tester).status, 0xB00B);
      expect(holder.signedBy, isEmpty);
    });
  }

  testWidgets('a request cut short is refused with 6A80', (tester) async {
    await open(tester, Uint8List.fromList([0x42, 0x80, 0, 0]), const FakeNearDecoder());

    expect(find.text('Unreadable request'), findsOneWidget);
    expect(find.text('Status 6A80'), findsOneWidget);
    expect(answerOnScreen(tester).status, 0x6A80);
  });

  for (final (instruction, what) in [(0x42, 'transaction'), (0x47, 'message'), (0x48, 'delegate action')]) {
    testWidgets('bytes that are no $what are refused with B005 and the decoder\'s reason', (tester) async {
      await open(tester, nearSignerMessage(instruction, [1, 2, 3]), const FakeNearDecoder());

      expect(find.text('Unreadable request'), findsOneWidget);
      expect(find.text('not a $what: 3 bytes'), findsOneWidget);
      final answer = answerOnScreen(tester);
      expect((answer.sessionId, answer.status, answer.result.length), (session, 0xB005, 0));
    });
  }
}
