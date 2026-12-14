import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/components/near_signer_answer_panel.dart';
import 'package:quantus_cold_wallet/components/signature_qr_view.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/rejected_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_message_screen.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/near_signer_fakes.dart';

const near65 = 'qzmNaLjPU7hcvkjHpGmrVDPD9y12vdAFimCSrP1GkhVFJMaUq';
const second65 = 'qzkeHPtNBJpVPqfVbGHLSmGdR6ARyC1AH2sDqYBjGgWwfW5Dk';
const main87 = AppConstants.debugTestAddress;

ColdAccount account(String label, {int index = 0, DilithiumScheme scheme = DilithiumScheme.mlDsa65}) =>
    ColdAccount(label: label, index: index, scheme: scheme);

NearMessage message({String text = 'Login to app', String? callbackUrl = 'https://app.near/cb'}) => NearMessage(
  message: text,
  nonce: Uint8List(32)..fillRange(0, 32, 1),
  recipient: 'app.near',
  callbackUrl: callbackUrl,
  hash: Uint8List.fromList(List.generate(32, (i) => i)),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CheckphraseText.resolveOverride = (_) async => 'amber glacier quartz';

  final request = nearSignerRequest(NearSignerRequestKind.message, payload: [1, 2, 3]);

  NearTestWallet wallet({bool second = false, WalletStatus status = WalletStatus.unlocked}) => NearTestWallet({
    main87: account('Main key', scheme: DilithiumScheme.mlDsa87),
    near65: account('NEAR key'),
    if (second) second65: account('Second key', index: 1),
  }, status: status);

  Future<void> pump(WidgetTester tester, NearTestWallet wallet, {NearMessage? shown}) =>
      pumpOverWallet(tester, wallet, SignNearMessageScreen(request: request, message: shown ?? message()));

  testWidgets('shows the whole message, who it is for and the account that signs', (tester) async {
    await pump(tester, wallet());

    expect(find.text("Check your computer's screen"), findsOneWidget);
    expect(find.text('A message, not a transaction'), findsOneWidget);
    expect(find.textContaining('Some apps treat a signed message as an order'), findsOneWidget);
    expect(find.text('SIGN MESSAGE'), findsOneWidget);
    expect(find.text('MESSAGE'), findsOneWidget);
    expect(find.text('Login to app'), findsOneWidget);
    expect(find.text('FOR'), findsOneWidget);
    expect(find.text('app.near'), findsOneWidget);
    expect(find.text('SIGNATURE IS SENT TO'), findsOneWidget);
    expect(find.text('https://app.near/cb'), findsOneWidget);
    expect(find.text('SIGNED BY'), findsOneWidget);
    expect(find.text('NEAR key'), findsOneWidget);
    expect(find.text('Main key'), findsNothing, reason: 'NEAR takes no ML-DSA-87 key');
    expect(find.text('Not everything is shown'), findsNothing);
    expect(find.textContaining('Several accounts'), findsNothing);
    expect(find.textContaining('If the message or who it is for is different on your computer'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);
  });

  testWidgets('a message with no callback shows none', (tester) async {
    await pump(tester, wallet(), shown: message(callbackUrl: null));

    expect(find.text('SIGNATURE IS SENT TO'), findsNothing);
  });

  testWidgets('approving signs the payload as a message and shows the signature alone', (tester) async {
    final signer = wallet();
    await pump(tester, signer);

    await tester.tap(find.text('Approve and Sign'));
    await pumpRoute(tester);

    expect(signer.signedBy, [near65]);
    expect(signer.signedKinds, [NearPayloadKind.message]);
    expect(signer.signedPayloads.single, [1, 2, 3]);

    expect(find.byType(SignatureQrView), findsOneWidget);
    expect(find.text('Show the signature'), findsOneWidget);
    expect(find.textContaining("Hold this screen up to your computer's camera"), findsOneWidget);
    expect(find.text('24 frames · 10 FPS · 300 bytes'), findsOneWidget);

    final answer = answerOnScreen(tester);
    expect((answer.sessionId, answer.status), (0x0A0B0C0D, 0x9000));
    expect(answer.result, List.filled(3309, NearTestWallet.signatureByte), reason: 'no public key follows');
  });

  testWidgets('with several ML-DSA-65 accounts nothing is signed until one is chosen', (tester) async {
    final signer = wallet(second: true);
    await pump(tester, signer);

    expect(find.text('Several accounts here can answer. Choose one.'), findsOneWidget);
    expect(find.text('TAP TO CHOOSE'), findsNWidgets(2));
    expect(find.text('SIGNED BY'), findsNothing);

    await tester.ensureVisible(find.text('Approve and Sign'));
    await tester.tap(find.text('Approve and Sign'));
    await tester.pump();
    expect(signer.signedBy, isEmpty);
    expect(find.byType(SignatureQrView), findsNothing);

    await tester.ensureVisible(find.text('Second key'));
    await tester.tap(find.text('Second key'));
    await tester.pump();
    expect(find.text('SIGNED BY'), findsOneWidget);
    expect(find.text('TAP TO CHOOSE'), findsOneWidget);

    await tester.tap(find.text('Approve and Sign'));
    await pumpRoute(tester);
    expect(signer.signedBy, [second65]);
    expect(answerOnScreen(tester).result.length, 3309);
  });

  testWidgets('the account at the path the computer asked for answers alone', (tester) async {
    final signer = NearTestWallet({
      near65: account('NEAR key'),
      second65: ColdAccount(label: 'At the NEAR path', path: nearPath, scheme: DilithiumScheme.mlDsa65),
    });
    await pump(tester, signer);

    expect(find.textContaining('Several accounts'), findsNothing);
    expect(find.text('At the NEAR path'), findsOneWidget);
    expect(find.text('NEAR key'), findsNothing);

    await tester.tap(find.text('Approve and Sign'));
    await pumpRoute(tester);
    expect(signer.signedBy, [second65]);
  });

  testWidgets('a wallet with no ML-DSA-65 account refuses and tells the computer so', (tester) async {
    await pump(tester, NearTestWallet({main87: account('Main key', scheme: DilithiumScheme.mlDsa87)}));

    expect(find.text('No NEAR key here'), findsOneWidget);
    expect(find.text('KEY PATH ASKED FOR'), findsOneWidget);
    expect(find.text(nearPath), findsOneWidget);
    expect(find.text('Nothing was signed.'), findsOneWidget);
    expect(find.text('Approve and Sign'), findsNothing);

    final answer = answerOnScreen(tester);
    expect((answer.sessionId, answer.status, answer.result.length), (0x0A0B0C0D, 0x5515, 0));
    expect(find.text(request.refusal(NearSignerStatus.noKey).groupedText), findsOneWidget);

    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.byType(RejectedScreen), findsOneWidget);
    expect(find.text("Don't retry from the same computer"), findsOneWidget);
    expect(find.textContaining('The message was discarded on this device'), findsOneWidget);
    expect(find.text('Move to a computer you trust before asking again.'), findsOneWidget);
    expect(find.textContaining('treat that computer as compromised'), findsOneWidget);
  });

  testWidgets('a wallet that is not ready shows no answer, so the request can be scanned again', (tester) async {
    await pump(tester, wallet(status: WalletStatus.needsSetup));

    expect(find.text('Wallet not ready'), findsOneWidget);
    expect(find.byType(NearSignerAnswerPanel), findsNothing);
    expect(find.text('Approve and Sign'), findsNothing);
  });

  testWidgets('a wallet whose key is gone tells the computer there is no key', (tester) async {
    await pump(tester, wallet(status: WalletStatus.keyLost));

    expect(find.text('Signing key removed'), findsOneWidget);
    expect(answerOnScreen(tester).status, 0x5515);
  });

  testWidgets('a message too long for the screen is cut, and says so', (tester) async {
    await pump(tester, wallet(), shown: message(text: 'a' * 20000));

    expect(find.text('Not everything is shown'), findsOneWidget);
    expect(find.textContaining('Only the first 16000 of 20000 bytes are shown.'), findsOneWidget);
    expect(find.text('${'a' * 16000}…'), findsOneWidget);
  });

  testWidgets('Advanced lists the path, the nonce and the hash as NEAR tools print it', (tester) async {
    await pump(tester, wallet());

    await tester.ensureVisible(find.text('ADVANCED'));
    await tester.tap(find.text('ADVANCED'));
    await tester.pumpAndSettle();

    final lines = tester.widget<Text>(find.textContaining('Key path asked for')).data!.split('\n');
    expect(lines, [
      'Key path asked for: $nearPath',
      'Nonce: ${'01' * 32}',
      'Message hash: 000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f',
      'Hash as NEAR tools print it: 1thX6LZfHDZZKUs92febYZhYRcXddmzfzF2NvTkPNE',
      'Raw message (3 bytes): 0x010203',
    ]);
  });

  testWidgets('rejecting after the signature was shown says what the computer can still do', (tester) async {
    await pump(tester, wallet());
    await tester.tap(find.text('Approve and Sign'));
    await pumpRoute(tester);

    await tester.tap(find.byType(AppBackButton));
    await pumpRoute(tester);
    await tester.tap(find.text("It doesn't match"));
    await tester.pumpAndSettle();

    expect(find.byType(RejectedScreen), findsOneWidget);
    expect(find.text('The signature was shown'), findsOneWidget);
    expect(find.textContaining('This device signed the message'), findsOneWidget);
    expect(find.textContaining('If your computer scanned the code, it can still use the signature'), findsOneWidget);
    expect(find.text("Check the computer's wallet"), findsOneWidget);
    expect(find.text('If the signature was used, it shows in the activity there.'), findsOneWidget);
  });
}
