import 'dart:convert';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/components/near_signer_answer_panel.dart';
import 'package:quantus_cold_wallet/debug/debug_payloads.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/scan_transaction_screen.dart';
import 'package:quantus_cold_wallet/screens/share_near_key_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_message_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_near_transaction_screen.dart';
import 'package:quantus_cold_wallet/screens/sign_transaction_screen.dart';
import 'package:quantus_cold_wallet/services/near_decoder.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_sdk/generated/bell/pallets/tech_collective.dart' as collective_pallet;
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/account_fixtures.dart';
import 'fakes/near_signer_fakes.dart';
import 'near_signer/vectors.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const colors = AppColorsV3.dark();
  const text = AppTextThemeV3.standard();

  Future<void> pumpScan(WidgetTester tester) async {
    await tester.pumpWidget(
      Builder(
        builder: (context) => MaterialApp(theme: AppTheme.darkTheme(context), home: const ScanTransactionScreen()),
      ),
    );
    await tester.pump();
  }

  testWidgets('shows the shared scanner with the step header, the bracket frame and the receiving panel', (
    tester,
  ) async {
    await pumpScan(tester);

    expect(find.byType(QuantusScanner), findsOneWidget);
    expect(find.text('Back'), findsOneWidget);
    expect(find.text('Torch'), findsOneWidget);
    expect(find.text('Gallery'), findsNothing);
    expect(tester.widget<Text>(find.text('STEP 1/3')).style?.color, colors.accentFlare);
    expect(tester.widget<Text>(find.text('Scan the transaction')).style?.fontSize, text.titleScreen.fontSize);
    expect(
      find.text("Hold this device over your phone's or computer's screen to load the transaction."),
      findsOneWidget,
    );

    final painter =
        tester
                .widget<CustomPaint>(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ScanFramePainter))
                .painter
            as ScanFramePainter;
    expect(painter.accent, colors.accentFlare);

    final label = tester.widget<Text>(find.text('RECEIVING TRANSACTION'));
    expect(label.style?.color, colors.textMuted);
    expect(label.style?.fontFamily, AppTextThemeV3.fontFamilySecondary);
    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.color, colors.accentFlare);
    expect(bar.minHeight, 4);

    final cancel = tester.widget<Text>(find.text('Cancel Transaction'));
    expect(cancel.style?.decoration, TextDecoration.underline);
    expect(find.text('Debug calls'), findsOneWidget);
    expect(find.byType(Icon), findsNothing, reason: 'the cold wallet draws no Material icons');
  });

  testWidgets('keeps the torch clear of the receiving panel on a small phone', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    tester.view.padding = const FakeViewPadding(top: 20);
    addTearDown(tester.view.reset);

    await pumpScan(tester);

    final frame = tester.getRect(find.byWidgetPredicate((w) => w is CustomPaint && w.painter is ScanFramePainter));
    final subtitle = find.text("Hold this device over your phone's or computer's screen to load the transaction.");
    expect(frame.top, greaterThanOrEqualTo(tester.getRect(subtitle).bottom));

    final controls = tester.getRect(find.byType(ScannerControl));
    expect(controls.top, greaterThanOrEqualTo(frame.bottom));
    expect(controls.bottom, lessThanOrEqualTo(tester.getRect(find.byType(ScanProgress)).top));
  });

  testWidgets('shows no scanning tips before any frame has arrived', (tester) async {
    await pumpScan(tester);

    await tester.pump(ScanTransactionScreen.stallTimeout * 2);

    expect(find.text('Scan the transaction'), findsOneWidget);
    expect(find.text('Not picking up new frames'), findsNothing);
    expect(find.text('RECEIVING TRANSACTION'), findsOneWidget);
  });

  group('a scanned request', () {
    const near65 = 'qzmNaLjPU7hcvkjHpGmrVDPD9y12vdAFimCSrP1GkhVFJMaUq';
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
      actions: [
        NearAction(kind: NearActionKind.transfer, amount: BigInt.one, fullAccess: false, methodNames: const []),
      ],
    );

    /// What the hot wallet was shown, when it asked over UR.
    Uint8List? shownToPhone;

    Future<void> scanOver(
      WidgetTester tester,
      NearTestWallet wallet, {
      NearDecoder near = const FakeNearDecoder(),
      UrScanAccumulator Function()? ur,
    }) async {
      shownToPhone = null;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            walletControllerProvider.overrideWith(() => wallet),
            urQrFramesProvider.overrideWith((ref, payload) {
              shownToPhone = payload.bytes;
              return const ['ur:bytes/abcd'];
            }),
          ],
          child: coldApp(launcher(ScanTransactionScreen(near: near, urCollector: ur ?? fakeUrCollector()))),
        ),
      );
      await tester.tap(find.text('open'));
      await pumpRoute(tester);
    }

    testWidgets('shown as several codes side by side is read from all of them in each picture', (tester) async {
      await scanOver(tester, wallet());
      final request = NearSignerSender(nearSignerMessage(0x44), sessionId: 0xC0DE0002, fragmentSize: 8);

      showCodes(tester, ['https://example.com', request.frame(0).text, request.frame(1).text]);
      await tester.pump();
      expect(find.text('2/3'), findsOneWidget);

      showCodes(tester, [request.frame(1).text, request.frame(2).text, request.frame(0).text]);
      await tester.pumpAndSettle();
      expect(find.byType(ShareNearKeyScreen), findsOneWidget);
    });

    testWidgets('for a public key arrives as NEAR Signer frames and is answered with codes that carry the key', (
      tester,
    ) async {
      final holder = wallet();
      await scanOver(tester, holder);
      final request = NearSignerSender(nearSignerMessage(0x44), sessionId: 0xC0DE0001, fragmentSize: 8);

      showCode(tester, request.frame(0).text);
      await tester.pump();
      expect(find.text('1/3'), findsOneWidget);
      showCode(tester, request.frame(0).text);
      showCode(tester, 'https://example.com');
      await tester.pump();
      expect(find.text('1/3'), findsOneWidget);

      showCode(tester, request.frame(1).text);
      showCode(tester, request.frame(2).text);
      await tester.pumpAndSettle();
      expect(find.byType(ScanTransactionScreen), findsNothing);
      expect(find.byType(ShareNearKeyScreen), findsOneWidget);

      await tester.tap(find.text('Share Public Key'));
      await pumpRoute(tester);
      final answer = answerOnScreen(tester);
      expect((answer.sessionId, answer.status), (0xC0DE0001, 0x9000));
      expect(answer.result, holder.publicKeyOf(near65));
    });

    testWidgets('for a message survives lost frames, is signed as a message and answered with the signature', (
      tester,
    ) async {
      final signer = wallet();
      final message = NearMessage(
        message: 'Login to app',
        nonce: Uint8List(32),
        recipient: 'app.near',
        hash: Uint8List(32),
      );
      await scanOver(tester, signer, near: FakeNearDecoder(asMessage: message));
      final payload = randomBytes(700);
      final request = NearSignerSender(nearSignerMessage(0x47, payload), sessionId: 0xC0DE0002, fragmentSize: 120);

      // The camera joins among the mixed frames and misses every fourth code.
      for (var sequence = 9; sequence < 60; sequence++) {
        if (sequence % 4 != 0) showCode(tester, request.frame(sequence).text);
      }
      await tester.pumpAndSettle();
      expect(find.byType(SignNearMessageScreen), findsOneWidget);

      await tester.tap(find.text('Approve and Sign'));
      await pumpRoute(tester);
      expect(signer.signedKinds, [NearPayloadKind.message]);
      expect(signer.signedPayloads.single, payload);
      final answer = answerOnScreen(tester);
      expect((answer.sessionId, answer.status), (0xC0DE0002, 0x9000));
      expect(answer.result, List.filled(3309, NearTestWallet.signatureByte));
    });

    testWidgets('for a compressed delegate action is inflated before it is decoded and signed', (tester) async {
      final signer = wallet();
      await scanOver(
        tester,
        signer,
        near: FakeNearDecoder(asDelegateAction: transaction(signer, maxBlockHeight: BigInt.from(1000))),
      );
      final request = NearSignerSender(
        nearSignerMessage(0xC8, [0, 0, 0, 30, ...helloDeflated]),
        sessionId: 0xC0DE0003,
        fragmentSize: 40,
      );

      showCode(tester, request.frame(0).text);
      await tester.pumpAndSettle();
      expect(find.byType(SignNearTransactionScreen), findsOneWidget);
      expect(find.text('Meta transaction'), findsOneWidget);
      expect(find.text("Check your computer's screen"), findsOneWidget);

      await tester.tap(find.text('Approve and Sign'));
      await pumpRoute(tester);
      expect(signer.signedKinds, [NearPayloadKind.delegateAction]);
      expect(signer.signedPayloads.single, utf8.encode(helloText));
      expect(answerOnScreen(tester).sessionId, 0xC0DE0003);
    });

    testWidgets('from the hot wallet still arrives as UR parts and gets the signature with its key back', (
      tester,
    ) async {
      final signer = wallet();
      final envelope = NearSigningRequest(network: 'testnet', transaction: Uint8List.fromList([1, 2, 3])).encode();
      await scanOver(
        tester,
        signer,
        near: FakeNearDecoder(asTransaction: transaction(signer)),
        ur: fakeUrCollector(payload: envelope),
      );

      showCode(tester, 'ur:bytes/1-3/aaaa');
      await tester.pump();
      expect(find.text('1/3'), findsOneWidget);
      showCode(tester, 'ur:bytes/3-3/cccc');
      showCode(tester, 'ur:bytes/2-3/bbbb');
      await tester.pumpAndSettle();

      expect(find.byType(SignNearTransactionScreen), findsOneWidget);
      expect(find.text("Check your phone's screen"), findsOneWidget);
      expect(find.text('NEAR · TESTNET'), findsOneWidget);

      await tester.tap(find.text('Approve and Sign'));
      await tester.pumpAndSettle();
      expect(signer.signedKinds, [NearPayloadKind.transaction]);
      expect(signer.signedPayloads.single, [1, 2, 3]);
      expect(find.textContaining('Hold your phone up to this screen'), findsOneWidget);
      expect(find.byType(NearSignerAnswerPanel), findsNothing);
      expect(shownToPhone, [...List.filled(3309, NearTestWallet.signatureByte), ...signer.publicKeyOf(near65)]);
    });

    testWidgets('from the hot wallet for a Quantus transaction still opens the Quantus review', (tester) async {
      final vote = const collective_pallet.Txs().vote(poll: 7, aye: true);
      await scanOver(tester, wallet(), ur: fakeUrCollector(parts: 1, payload: DebugPayloads.withExtensions(vote)));

      showCode(tester, 'ur:bytes/aaaa');
      await tester.pumpAndSettle();

      expect(find.byType(SignTransactionScreen), findsOneWidget);
    });

    testWidgets('that is no signing request is reported, and scanning starts over', (tester) async {
      await scanOver(tester, wallet(), ur: fakeUrCollector(parts: 1, payload: utf8.encode('not a request')));

      showCode(tester, 'ur:bytes/aaaa');
      await tester.pumpAndSettle();

      expect(find.byType(ScanTransactionScreen), findsOneWidget);
      final error = tester.widget<Text>(find.textContaining('Not a Quantus signing request'));
      expect(error.style?.color, colors.semanticEmber);

      final request = NearSignerSender(nearSignerMessage(0x44), sessionId: 0xC0DE0004, fragmentSize: 8);
      showCode(tester, request.frame(0).text);
      await tester.pump();
      expect(find.text('1/3'), findsOneWidget, reason: 'the scan goes on');
    });

    testWidgets('whose frames contradict each other is reported, and scanning starts over', (tester) async {
      await scanOver(tester, wallet());
      final request = NearSignerSender(randomBytes(300), sessionId: 5, fragmentSize: 100);
      final other = NearSignerSender(randomBytes(400, seed: 9), sessionId: 5, fragmentSize: 100);

      showCode(tester, request.frame(0).text);
      await tester.pump();
      expect(find.text('1/3'), findsOneWidget);

      showCode(tester, other.frame(1).text);
      await tester.pump();
      expect(
        find.text('The codes disagree about the request (its size or checksum). Scanning starts over.'),
        findsOneWidget,
      );
      expect(find.text('1/3'), findsNothing);

      showCode(tester, other.frame(0).text);
      await tester.pump();
      expect(find.text('1/4'), findsOneWidget);
    });

    testWidgets('shows the scanning tips after three seconds without a new frame, until one arrives', (tester) async {
      await scanOver(tester, wallet());
      final request = NearSignerSender(randomBytes(300), sessionId: 5, fragmentSize: 100);

      showCode(tester, request.frame(0).text);
      await tester.pump(ScanTransactionScreen.stallTimeout - const Duration(milliseconds: 100));
      expect(find.text('Not picking up new frames'), findsNothing);
      showCode(tester, request.frame(0).text);
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.text('Not picking up new frames'), findsOneWidget, reason: 'a code seen before is no progress');
      expect(find.textContaining("turn the other screen's brightness up"), findsOneWidget);
      expect(find.text('1/3'), findsOneWidget, reason: 'what was received stays');

      showCode(tester, request.frame(1).text);
      await tester.pump();
      expect(find.text('Not picking up new frames'), findsNothing);
      expect(find.text('2/3'), findsOneWidget);
    });
  });
}
