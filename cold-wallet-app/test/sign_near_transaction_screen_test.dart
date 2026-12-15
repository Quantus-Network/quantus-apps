import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/components/near_signer_answer_panel.dart';
import 'package:quantus_cold_wallet/components/signature_qr_view.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/rejected_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_transaction_screen.dart';
import 'package:quantus_cold_wallet/screens/signing_review_state.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/near_signer_fakes.dart';

const owner = 'qzmNaLjPU7hcvkjHpGmrVDPD9y12vdAFimCSrP1GkhVFJMaUq';

class _UnlockedController extends WalletController {
  @override
  WalletState build() => const WalletState(status: WalletStatus.unlocked);
}

class _KeyLostController extends WalletController {
  @override
  WalletState build() => const WalletState(status: WalletStatus.keyLost);
}

NearTransaction _tx({
  required List<NearAction> actions,
  String signer = 'alice.testnet',
  String receiver = 'bob.testnet',
  bool mlDsa = true,
  Uint8List? key,
  BigInt? maxBlockHeight,
}) => NearTransaction(
  signerId: signer,
  publicKey: mlDsa ? 'ml-dsa-65:7Kq' : 'ed25519:4rN',
  publicKeyBytes: key ?? Uint8List(mlDsa ? 1952 : 32),
  signsWithMlDsa65: mlDsa,
  nonce: BigInt.from(42),
  receiverId: receiver,
  blockHash: maxBlockHeight == null ? '3KLgJ' : '',
  maxBlockHeight: maxBlockHeight,
  hash: Uint8List(32),
  actions: actions,
);

final _near = BigInt.from(10).pow(24);

NearAction _transfer(BigInt amount) =>
    NearAction(kind: NearActionKind.transfer, amount: amount, fullAccess: false, methodNames: const []);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CheckphraseText.resolveOverride = (_) async => 'amber glacier quartz';

  const colors = AppColorsV3.dark();

  Future<void> pump(
    WidgetTester tester,
    NearTransaction tx, {
    String network = 'testnet',
    String? keyOwner = owner,
    WalletController Function() controller = _UnlockedController.new,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          walletControllerProvider.overrideWith(controller),
          nearKeyOwnerProvider.overrideWith((ref, _) => keyOwner),
          urQrFramesProvider.overrideWith((ref, payload) => const ['ur:bytes/abcd']),
        ],
        child: Builder(
          builder: (context) => MaterialApp(
            theme: AppTheme.darkTheme(context),
            home: SignNearTransactionScreen(
              request: NearSigningRequest(network: network, transaction: Uint8List.fromList([1, 2, 3])),
              transaction: tx,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('a plain send leads with the amount, the receiver and the key holder', (tester) async {
    await pump(tester, _tx(actions: [_transfer(_near * BigInt.from(15) ~/ BigInt.from(10))]));

    expect(find.text('NEAR · TESTNET'), findsOneWidget);
    expect(find.text('UNVERIFIED'), findsOneWidget);
    expect(find.textContaining('Network as stated by the requesting wallet'), findsOneWidget);
    expect(find.textContaining('Confirm your hot wallet is on testnet'), findsOneWidget);
    final headline = tester.widget<Text>(find.text('SEND'));
    expect(headline.style?.color, colors.accentFlare);
    expect(find.textContaining('1.5', findRichText: true), findsOneWidget);
    expect(find.text('TO'), findsOneWidget);
    expect(find.text('bob.testnet'), findsOneWidget);
    expect(find.text('FROM'), findsOneWidget);
    expect(find.text('alice.testnet'), findsOneWidget);
    expect(find.text('SIGNING KEY HELD BY'), findsOneWidget);
    expect(find.text(owner), findsOneWidget);
    expect(find.text('amber glacier quartz'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);
    expect(find.textContaining('Check the network'), findsNothing);
    expect(find.textContaining('changes control'), findsNothing);
  });

  testWidgets('a full access key is headlined as dangerous with every parameter listed', (tester) async {
    await pump(
      tester,
      _tx(
        receiver: 'alice.testnet',
        actions: [
          const NearAction(kind: NearActionKind.addKey, publicKey: 'ed25519:4rN', fullAccess: true, methodNames: []),
        ],
      ),
    );

    final headline = tester.widget<Text>(find.text('ADD FULL ACCESS KEY'));
    expect(headline.style?.color, colors.semanticEmber);
    expect(find.text('This changes control of alice.testnet'), findsOneWidget);
    expect(find.text('Nothing was signed.'), findsNothing);
    expect(find.text('1. ADD FULL ACCESS KEY'), findsOneWidget);
    expect(find.text('ed25519:4rN'), findsOneWidget);
    expect(find.text('Full access'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);
  });

  testWidgets('a key added to a sub-account names that account, not the signer, in the warning', (tester) async {
    await pump(
      tester,
      _tx(
        receiver: 'vault.alice.testnet',
        actions: [
          const NearAction(kind: NearActionKind.createAccount, fullAccess: false, methodNames: []),
          const NearAction(kind: NearActionKind.addKey, publicKey: 'ed25519:4rN', fullAccess: true, methodNames: []),
        ],
      ),
    );

    expect(find.text('This changes control of vault.alice.testnet'), findsOneWidget);
    expect(find.textContaining('control of alice.testnet'), findsNothing);
    expect(find.text('1. CREATE ACCOUNT'), findsOneWidget);
    expect(find.text('2. ADD FULL ACCESS KEY'), findsOneWidget);
  });

  testWidgets('creating an account with no key action is still warned about, by name', (tester) async {
    await pump(
      tester,
      _tx(
        receiver: 'vault.alice.testnet',
        actions: [
          const NearAction(kind: NearActionKind.createAccount, fullAccess: false, methodNames: []),
          _transfer(_near),
        ],
      ),
    );

    expect(find.text('This creates vault.alice.testnet'), findsOneWidget);
    expect(find.textContaining('changes control'), findsNothing);
    final headline = tester.widget<Text>(find.text('2 ACTIONS'));
    expect(headline.style?.color, colors.semanticEmber);
    final row = tester.widget<Text>(find.text('1. CREATE ACCOUNT'));
    expect(row.style?.color, colors.semanticEmber);
    final sendRow = tester.widget<Text>(find.text('2. SEND'));
    expect(sendRow.style?.color, colors.semanticLilac);
    expect(find.text('1 NEAR'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);
  });

  group('activating a universal account', () {
    const account = '0uhpsyax6hrwrbwqe7qvd1qxyc3363bqnshre3dpnm8reryyybndw0';
    const handle = 'ml-dsa-65-hash:DzMBaT9uvaXjCNwcSPzGaQjDYMXnsjPJWa12G9FRCbYR';
    final activation = NearAction(
      kind: NearActionKind.universalStateInit,
      target: account,
      publicKey: handle,
      amount: BigInt.zero,
      fullAccess: false,
      methodNames: const [],
    );

    testWidgets('by the account itself shows the account and says its key is the signing key', (tester) async {
      await pump(tester, _tx(signer: account, receiver: account, actions: [activation]));

      expect(find.text('This creates $account'), findsOneWidget);
      final row = tester.widget<Text>(find.text('1. ACTIVATE ACCOUNT'));
      expect(row.style?.color, colors.semanticEmber);
      expect(find.text('NEW ACCOUNT'), findsOneWidget);
      expect(find.text('ITS ONLY KEY'), findsOneWidget);
      expect(find.text(handle), findsOneWidget);
      expect(find.text('This is the key that signs this request.'), findsOneWidget);
      expect(find.text('0 NEAR'), findsOneWidget);
    });

    testWidgets('by another account warns that the key decides who controls it', (tester) async {
      await pump(tester, _tx(signer: 'sponsor.testnet', receiver: account, actions: [activation]));

      expect(find.text('This is the key that signs this request.'), findsNothing);
      expect(find.textContaining('Whoever holds this key controls the account.'), findsOneWidget);
      expect(tester.widget<Text>(find.text(handle)).style?.color, colors.semanticEmber);
    });
  });

  testWidgets('a contract deployment identifies the code by its hash, not just its size', (tester) async {
    final hash = Uint8List.fromList(List<int>.generate(32, (i) => i));
    await pump(
      tester,
      _tx(
        receiver: 'alice.testnet',
        actions: [
          NearAction(
            kind: NearActionKind.deployContract,
            codeLen: 4096,
            codeHash: hash,
            fullAccess: false,
            methodNames: const [],
          ),
        ],
      ),
    );

    expect(tester.widget<Text>(find.text('DEPLOY CONTRACT')).style?.color, colors.semanticEmber);
    expect(find.text('4096 bytes'), findsOneWidget);
    expect(find.text('000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f'), findsOneWidget);
  });

  testWidgets('every action of a multi-action call is listed with its own parameters', (tester) async {
    await pump(
      tester,
      _tx(
        receiver: 'ref-finance.testnet',
        actions: [
          NearAction(
            kind: NearActionKind.functionCall,
            target: 'storage_deposit',
            args: Uint8List.fromList('{}'.codeUnits),
            gas: BigInt.from(30) * BigInt.from(10).pow(12),
            amount: _near ~/ BigInt.from(80),
            fullAccess: false,
            methodNames: const [],
          ),
          _transfer(_near),
        ],
      ),
    );

    expect(find.text('2 ACTIONS'), findsOneWidget);
    expect(find.text('1. CALL CONTRACT'), findsOneWidget);
    expect(find.text('storage_deposit'), findsOneWidget);
    expect(find.text('30 Tgas'), findsOneWidget);
    expect(find.text('0.0125 NEAR'), findsOneWidget);
    expect(find.text('2. SEND'), findsOneWidget);
    expect(find.text('1 NEAR'), findsOneWidget);
    expect(find.text('ref-finance.testnet'), findsOneWidget);
  });

  testWidgets('hints when the account names use the other network\'s suffix', (tester) async {
    await pump(tester, _tx(actions: [_transfer(_near)]), network: 'mainnet');

    expect(find.text('NEAR · MAINNET'), findsOneWidget);
    expect(find.text('Check the network'), findsOneWidget);
    expect(find.textContaining('alice.testnet and bob.testnet end in .testnet'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);
  });

  testWidgets('network-neutral account IDs still see the network marked as the wallet\'s claim', (tester) async {
    // An implicit signer and an ETH-implicit receiver exist on every network:
    // the suffix hint has nothing to say, so the standing notice is all there is.
    await pump(
      tester,
      _tx(signer: 'a' * 64, receiver: '0x${'b' * 40}', actions: [_transfer(_near)]),
      network: 'testnet',
    );

    expect(find.text('NEAR · TESTNET'), findsOneWidget);
    expect(find.text('UNVERIFIED'), findsOneWidget);
    expect(find.textContaining('The transaction bytes do not name a network'), findsOneWidget);
    expect(find.textContaining('Confirm your hot wallet is on testnet'), findsOneWidget);
    expect(find.text('Check the network'), findsNothing);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);
  });

  testWidgets('a mainnet transfer labelled mainnet is reviewed without a mismatch warning', (tester) async {
    await pump(
      tester,
      _tx(signer: 'alice.near', receiver: 'bob.near', actions: [_transfer(_near)]),
      network: 'mainnet',
    );

    expect(find.text('NEAR · MAINNET'), findsOneWidget);
    expect(find.text('UNVERIFIED'), findsOneWidget);
    expect(find.text('Check the network'), findsNothing);
  });

  testWidgets('refuses a key no account here holds, and offers no Sign', (tester) async {
    await pump(tester, _tx(actions: [_transfer(_near)]), keyOwner: null);

    expect(find.text('Key not in this wallet'), findsOneWidget);
    expect(find.text('ml-dsa-65:7Kq'), findsOneWidget);
    expect(find.text('Nothing was signed.'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsNothing);
  });

  testWidgets('refuses a transaction for a non-ML-DSA-65 key before looking up any account', (tester) async {
    await pump(tester, _tx(actions: [_transfer(_near)], mlDsa: false));

    expect(find.text('Not a Quantus key'), findsOneWidget);
    expect(find.textContaining('names a key of type ed25519'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsNothing);
  });

  testWidgets('a wallet whose key was removed is told to restore, not shown a review', (tester) async {
    await pump(tester, _tx(actions: [_transfer(_near)]), controller: _KeyLostController.new);

    expect(find.text('Signing key removed'), findsOneWidget);
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsNothing);
  });

  testWidgets('rejecting after the signature was shown says so', (tester) async {
    await pump(tester, _tx(actions: [_transfer(_near)]));
    final review = tester.state(find.byType(SignNearTransactionScreen)) as SigningReviewState;
    review.showSignature(Uint8List.fromList([1, 2, 3]));
    await tester.pumpAndSettle();
    expect(find.byType(SignatureQrView), findsOneWidget);

    await tester.tap(find.byType(AppBackButton));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);

    await tester.tap(find.text("It doesn't match"));
    await tester.pumpAndSettle();
    expect(find.byType(RejectedScreen), findsOneWidget);
    expect(find.text('The signature was shown'), findsOneWidget);
    expect(find.text('Nothing was signed'), findsNothing);
  });

  testWidgets('a refusal of the hot wallet\'s request shows no answer code', (tester) async {
    await pump(tester, _tx(actions: [_transfer(_near)]), keyOwner: null);

    expect(find.text('Key not in this wallet'), findsOneWidget);
    expect(find.byType(NearSignerAnswerPanel), findsNothing);
  });

  group('a NEAR Signer request', () {
    NearTestWallet wallet() =>
        NearTestWallet({owner: ColdAccount(label: 'NEAR key', index: 0, scheme: DilithiumScheme.mlDsa65)});

    Future<void> pumpRequest(
      WidgetTester tester,
      NearTestWallet wallet,
      NearSignerRequestKind kind,
      NearTransaction tx,
    ) => pumpOverWallet(
      tester,
      wallet,
      SignNearTransactionScreen.nearSigner(nearSignerRequest(kind, payload: [7, 7]), transaction: tx),
    );

    testWidgets('for a transaction is checked against the computer and answered with the signature alone', (
      tester,
    ) async {
      final signer = wallet();
      await pumpRequest(
        tester,
        signer,
        NearSignerRequestKind.transaction,
        _tx(actions: [_transfer(_near)], key: signer.publicKeyOf(owner)),
      );

      expect(find.text("Check your computer's screen"), findsOneWidget);
      expect(find.text('Before approving here, make sure your computer shows exactly this:'), findsOneWidget);
      expect(find.text('NEAR'), findsOneWidget);
      expect(find.text('NETWORK NOT STATED'), findsOneWidget);
      expect(find.text('UNVERIFIED'), findsNothing);
      expect(find.textContaining('The request names no network'), findsOneWidget);
      expect(find.text('Meta transaction'), findsNothing);
      expect(find.text('VALID UNTIL BLOCK'), findsNothing);
      expect(find.textContaining('If the amount or address on your computer is different'), findsOneWidget);

      await tester.tap(find.text('Approve and Sign'));
      await pumpRoute(tester);
      expect(signer.signedBy, [owner]);
      expect(signer.signedKinds, [NearPayloadKind.transaction]);
      expect(signer.signedPayloads.single, [7, 7]);

      expect(find.text('Show the signature'), findsOneWidget);
      final answer = answerOnScreen(tester);
      expect((answer.sessionId, answer.status), (0x0A0B0C0D, 0x9000));
      expect(answer.result, List.filled(3309, NearTestWallet.signatureByte));
    });

    testWidgets('for a delegate action is reviewed as a meta transaction and signed as one', (tester) async {
      final signer = wallet();
      await pumpRequest(
        tester,
        signer,
        NearSignerRequestKind.delegateAction,
        _tx(actions: [_transfer(_near)], key: signer.publicKeyOf(owner), maxBlockHeight: BigInt.from(1000)),
      );

      expect(find.text('Meta transaction'), findsOneWidget);
      expect(
        find.text(
          'A relayer sends these actions for alice.testnet and pays the fee. Whoever holds your signature can send '
          'them, once, until block 1000.',
        ),
        findsOneWidget,
      );
      expect(find.text('VALID UNTIL BLOCK'), findsOneWidget);
      expect(find.text('1000'), findsOneWidget);
      expect(find.text('SEND'), findsOneWidget);
      expect(find.text('bob.testnet'), findsOneWidget);

      await tester.ensureVisible(find.text('ADVANCED'));
      await tester.tap(find.text('ADVANCED'));
      await tester.pumpAndSettle();
      final lines = tester.widget<Text>(find.textContaining('Key path asked for')).data!.split('\n');
      expect(lines, [
        'Key path asked for: $nearPath',
        'Nonce: 42',
        'Public key: ml-dsa-65:7Kq',
        'Delegate action hash: ${'00' * 32}',
        'Hash as NEAR tools print it: ${'1' * 32}',
        'Raw delegate action (2 bytes): 0x0707',
      ]);
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Approve and Sign'));
      await pumpRoute(tester);
      expect(signer.signedKinds, [NearPayloadKind.delegateAction]);
      expect(answerOnScreen(tester).result.length, 3309);
    });

    testWidgets('that names a key this wallet does not hold is refused with the key mismatch status', (tester) async {
      await pumpRequest(
        tester,
        wallet(),
        NearSignerRequestKind.delegateAction,
        _tx(actions: [_transfer(_near)], maxBlockHeight: BigInt.from(1000)),
      );

      expect(find.text('Key not in this wallet'), findsOneWidget);
      expect(
        find.text('No ML-DSA-65 account in this cold wallet holds the key this delegate action names.'),
        findsOneWidget,
      );
      expect(find.text('Approve and Sign'), findsNothing);
      final answer = answerOnScreen(tester);
      expect((answer.sessionId, answer.status, answer.result.length), (0x0A0B0C0D, 0xB00D, 0));
      expect(find.text('Show this code to your computer, or type it in there:'), findsOneWidget);

      await tester.ensureVisible(find.text('Reject'));
      await tester.tap(find.text('Reject'));
      await tester.pumpAndSettle();
      expect(find.text("Don't retry from the same computer"), findsOneWidget);
      expect(find.textContaining('The delegate action was discarded on this device'), findsOneWidget);
    });

    testWidgets('that names an ed25519 key is refused with the key mismatch status', (tester) async {
      await pumpRequest(
        tester,
        wallet(),
        NearSignerRequestKind.transaction,
        _tx(actions: [_transfer(_near)], mlDsa: false),
      );

      expect(find.text('Not a Quantus key'), findsOneWidget);
      expect(find.textContaining('This transaction names a key of type ed25519'), findsOneWidget);
      expect(answerOnScreen(tester).status, 0xB00D);
    });

    testWidgets('with arguments too long for the screen says that not everything is shown', (tester) async {
      final signer = wallet();
      await pumpRequest(
        tester,
        signer,
        NearSignerRequestKind.transaction,
        _tx(
          key: signer.publicKeyOf(owner),
          actions: [
            NearAction(
              kind: NearActionKind.functionCall,
              target: 'store',
              args: Uint8List.fromList('{"blob":"${'a' * 20000}"}'.codeUnits),
              gas: BigInt.from(30) * BigInt.from(10).pow(12),
              amount: BigInt.zero,
              fullAccess: false,
              methodNames: const [],
            ),
          ],
        ),
      );

      expect(find.text('Not everything is shown'), findsOneWidget);
      expect(find.textContaining('Only the first 16000 of 20011 bytes are shown.'), findsOneWidget);
      expect(find.widgetWithText(QuantusButton, 'Approve and Sign'), findsOneWidget);
    });
  });
}
