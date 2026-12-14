import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/components/signature_qr_view.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/screens/share_near_key_screen.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/near_signer_fakes.dart';

const near65 = 'qzmNaLjPU7hcvkjHpGmrVDPD9y12vdAFimCSrP1GkhVFJMaUq';
const second65 = 'qzkeHPtNBJpVPqfVbGHLSmGdR6ARyC1AH2sDqYBjGgWwfW5Dk';
const main87 = AppConstants.debugTestAddress;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CheckphraseText.resolveOverride = (_) async => 'amber glacier quartz';

  final request = nearSignerRequest(NearSignerRequestKind.publicKey);

  NearTestWallet wallet({bool second = false}) => NearTestWallet({
    main87: ColdAccount(label: 'Main key', index: 0, scheme: DilithiumScheme.mlDsa87),
    near65: ColdAccount(label: 'NEAR key', index: 0, scheme: DilithiumScheme.mlDsa65),
    if (second) second65: ColdAccount(label: 'Second key', index: 1, scheme: DilithiumScheme.mlDsa65),
  });

  Future<void> pump(WidgetTester tester, NearTestWallet wallet) =>
      pumpOverWallet(tester, wallet, ShareNearKeyScreen(request: request, near: const FakeNearDecoder()));

  testWidgets('shows whose key the computer gets and shares it as codes that carry the key', (tester) async {
    final holder = wallet();
    await pump(tester, holder);

    expect(find.text('Public Key'), findsOneWidget);
    expect(find.text('Share a public key'), findsOneWidget);
    expect(find.textContaining('A public key cannot sign or spend.'), findsOneWidget);
    expect(find.text('SHARE PUBLIC KEY'), findsOneWidget);
    expect(find.text('KEY PATH ASKED FOR'), findsOneWidget);
    expect(find.text(nearPath), findsOneWidget);
    expect(find.text('KEY OF'), findsOneWidget);
    expect(find.text('NEAR key'), findsOneWidget);
    expect(find.text('Main key'), findsNothing);
    expect(find.text('NEAR ACCOUNT OF THIS KEY'), findsOneWidget);
    expect(find.text('0uaccountofkey${holder.publicKeyOf(near65).first}'), findsOneWidget);
    expect(find.textContaining('it must be this one.'), findsOneWidget);

    await tester.tap(find.text('Share Public Key'));
    await pumpRoute(tester);

    expect(find.byType(SignatureQrView), findsOneWidget);
    expect(find.text('Show the public key'), findsOneWidget);
    expect(find.textContaining('until your computer has the whole public key'), findsOneWidget);
    expect(find.text('14 frames · 10 FPS · 300 bytes'), findsOneWidget);
    final answer = answerOnScreen(tester);
    expect((answer.sessionId, answer.status), (0x0A0B0C0D, 0x9000));
    expect(answer.result, holder.publicKeyOf(near65));
    expect(holder.signedBy, isEmpty, reason: 'sharing a key signs nothing');

    await tester.tap(find.text('Done'));
    await pumpRoute(tester);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('among several accounts the user chooses whose key is shared', (tester) async {
    final holder = wallet(second: true);
    await pump(tester, holder);

    expect(find.text('Several accounts here can answer. Choose one.'), findsOneWidget);
    await tester.tap(find.text('Share Public Key'));
    await tester.pump();
    expect(find.byType(SignatureQrView), findsNothing);

    await tester.ensureVisible(find.text('Second key'));
    await tester.tap(find.text('Second key'));
    await tester.pump();
    expect(find.text('KEY OF'), findsOneWidget);

    await tester.tap(find.text('Share Public Key'));
    await pumpRoute(tester);
    expect(answerOnScreen(tester).result, holder.publicKeyOf(second65));
  });

  testWidgets('Cancel goes back and shares nothing', (tester) async {
    await pump(tester, wallet());

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    expect(find.byType(ShareNearKeyScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a wallet with no ML-DSA-65 account tells the computer it has no key', (tester) async {
    await pump(
      tester,
      NearTestWallet({main87: ColdAccount(label: 'Main key', index: 0, scheme: DilithiumScheme.mlDsa87)}),
    );

    expect(find.text('No NEAR key here'), findsOneWidget);
    expect(find.text('Share Public Key'), findsNothing);
    final answer = answerOnScreen(tester);
    expect((answer.sessionId, answer.status, answer.result.length), (0x0A0B0C0D, 0x5515, 0));

    await tester.ensureVisible(find.text('Reject'));
    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.textContaining('The public key request was discarded on this device'), findsOneWidget);
  });
}
