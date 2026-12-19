import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/providers/controllers/swap_support_controller.dart';
import 'package:wallet_core/providers/senoti_client_provider.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/swap_harness_service.dart';
import 'package:wallet_core/swap/swap_support.dart';

import '../fakes.dart';
import 'near_support_form.dart';

void main() {
  final fmt = NumberFormattingService();

  const qtc = SwapToken(
    assetId: 'nep141:qtc.omft.near',
    symbol: 'QTC',
    network: 'QTC',
    decimals: 12,
    usdPrice: 0.25,
    isQuantus: true,
  );
  const usdc = SwapToken(
    assetId: 'nep141:eth-0xa0b8.omft.near',
    symbol: 'USDC',
    network: 'ETH',
    decimals: 6,
    usdPrice: 1.0,
  );

  ActiveSwap sampleSwap({
    SwapStatus status = SwapStatus.processing,
    String? depositMemo,
    String? refundReason,
    String? pollError,
    bool simulated = false,
  }) {
    final startedAt = DateTime.utc(2026, 12, 11, 7, 0);
    final quote = SwapQuote(
      fromToken: qtc,
      toToken: usdc,
      amountIn: BigInt.parse('100000000000000'),
      minAmountIn: BigInt.parse('100000000000000'),
      amountOut: BigInt.from(25000000),
      minAmountOut: BigInt.from(24750000),
      amountInUsd: 25,
      amountOutUsd: 25,
      slippageBps: 100,
      refundAddress: 'qzRefundAddr',
      recipient: '0xRecipientAddr',
      deadline: startedAt.add(const Duration(minutes: 20)),
      timeEstimate: const Duration(minutes: 2),
      correlationId: 'corr-123',
      signature: 'ed25519:sig-xyz',
      depositAddress: 'qzDepositAddr',
      depositMemo: depositMemo,
    );
    final order = SwapOrder(
      quote: quote,
      status: status,
      refundReason: refundReason,
      originTxHashes: const ['0xorigin1'],
      destinationTxHashes: const ['0xdest1'],
    );
    return ActiveSwap(
      order: order,
      accountId: 'qzAccountAddr',
      accountName: 'Main',
      startedAt: startedAt,
      depositSeenAt: startedAt.add(const Duration(minutes: 1)),
      depositByHand: false,
      depositSent: true,
      depositTxHash: '0xorigin1',
      pollError: pollError,
      simulated: simulated,
    );
  }

  group('buildSwapSupportReport', () {
    test('includes all swap details, addresses, IDs, explorer link and Senoti payload', () {
      final swap = sampleSwap(depositMemo: '4242', refundReason: 'slippage exceeded');
      final now = DateTime.utc(2026, 12, 11, 7, 35);
      final signedQuote = {'correlationId': 'corr-123', 'signature': 'ed25519:sig-xyz'};

      final report = buildSwapSupportReport(
        swap: swap,
        fmt: fmt,
        app: 'mobile',
        appVersion: '1.8.0+180',
        now: now,
        userNote: 'Still stuck after 35 minutes',
        signedQuote: signedQuote,
      );

      expect(report.explorerUrl, 'https://explorer.near-intents.org/transactions/qzDepositAddr');
      expect(report.formUri.scheme, 'https');
      expect(report.formUri.host, 'near.com');
      expect(report.formUri.path, '/support');
      expect(report.formUri.queryParameters['transactionLink'], report.explorerUrl);
      expect(report.formUri.queryParameters['description'], report.description);

      expect(report.description, contains('Still stuck after 35 minutes'));
      expect(report.description, contains('PROCESSING, overdue, elapsed 35:00'));
      expect(report.description, contains('QTC'));
      expect(report.description, contains('USDC'));
      expect(report.description, contains('qzDepositAddr'));
      expect(report.description, contains('4242'));
      expect(report.description, contains('corr-123'));
      expect(report.description, contains('qzRefundAddr'));
      expect(report.description, contains('0xRecipientAddr'));
      expect(report.description, contains('qzAccountAddr'));
      expect(report.description, contains('0xorigin1'));
      expect(report.description, contains('0xdest1'));
      expect(report.description, contains('slippage exceeded'));
      expect(report.description, contains('mobile (1.8.0+180)'));

      expect(report.senotiPayload['app'], 'mobile');
      expect(report.senotiPayload['app_version'], '1.8.0+180');
      expect(report.senotiPayload['deposit_address'], 'qzDepositAddr');
      expect(report.senotiPayload['deposit_memo'], '4242');
      expect(report.senotiPayload['correlation_id'], 'corr-123');
      expect(report.senotiPayload['quote_signature'], 'ed25519:sig-xyz');
      expect(report.senotiPayload['from_symbol'], 'QTC');
      expect(report.senotiPayload['from_network'], 'QTC');
      expect(report.senotiPayload['from_asset_id'], 'nep141:qtc.omft.near');
      expect(report.senotiPayload['to_symbol'], 'USDC');
      expect(report.senotiPayload['to_network'], 'ETH');
      expect(report.senotiPayload['to_asset_id'], 'nep141:eth-0xa0b8.omft.near');
      expect(report.senotiPayload['swap_type'], 'EXACT_INPUT');
      expect(report.senotiPayload['amount_in'], '100000000000000');
      expect(report.senotiPayload['amount_out_expected'], '25000000');
      expect(report.senotiPayload['min_amount_out'], '24750000');
      expect(report.senotiPayload['refund_address'], 'qzRefundAddr');
      expect(report.senotiPayload['recipient_address'], '0xRecipientAddr');
      expect(report.senotiPayload['account_id'], 'qzAccountAddr');
      expect(report.senotiPayload['swap_status'], 'PROCESSING');
      expect(report.senotiPayload['origin_tx_hashes'], ['0xorigin1']);
      expect(report.senotiPayload['destination_tx_hashes'], ['0xdest1']);
      expect(report.senotiPayload['explorer_url'], report.explorerUrl);
      expect(report.senotiPayload['description'], report.description);
      expect(report.senotiPayload['user_note'], 'Still stuck after 35 minutes');
      expect(report.senotiPayload['signed_quote'], signedQuote);
    });

    test('sanitizes angle brackets and caps description at 5000 characters', () {
      final swap = sampleSwap(pollError: 'HTTP 502 <bad gateway>');
      final report = buildSwapSupportReport(
        swap: swap,
        fmt: fmt,
        app: 'desktop',
        now: DateTime.utc(2026, 12, 11, 7, 5),
        userNote: 'Amount < 10 -> stuck\u0000 ${'a' * 6000}',
      );

      expect(report.description, isNot(contains('<')));
      expect(report.description, isNot(contains('>')));
      expect(report.description, isNot(contains('\u0000')));
      expect(report.description.length, lessThanOrEqualTo(swapSupportMaxDescriptionLength));
      expect((report.senotiPayload['user_note'] as String).length, swapSupportMaxUserNoteLength);
    });

    test('preserves Unicode surrogate pairs at truncation boundaries across all fields', () {
      bool hasLoneSurrogate(String s) {
        for (var i = 0; i < s.length; i++) {
          final u = s.codeUnitAt(i);
          if (u >= 0xD800 && u <= 0xDBFF) {
            if (i + 1 >= s.length) return true;
            final next = s.codeUnitAt(i + 1);
            if (next < 0xDC00 || next > 0xDFFF) return true;
            i++;
          } else if (u >= 0xDC00 && u <= 0xDFFF) {
            return true;
          }
        }
        return false;
      }

      // 1999 ASCII + 😀 (2 UTF-16 code units) would split at 2000 with naive substring.
      final swap = sampleSwap(refundReason: '${'r' * 499}😀tail', pollError: '${'e' * 499}😀tail');
      final report = buildSwapSupportReport(
        swap: swap,
        fmt: fmt,
        app: 'mobile',
        appVersion: '${'v' * 63}😀',
        now: DateTime.utc(2026, 12, 11, 7, 5),
        userNote: '${'a' * 1999}😀tail',
      );

      final userNote = report.senotiPayload['user_note'] as String;
      final refundReason = report.senotiPayload['refund_reason'] as String;
      final pollError = report.senotiPayload['poll_error'] as String;
      final appVersion = report.senotiPayload['app_version'] as String;

      expect(userNote, 'a' * 1999);
      expect(refundReason, 'r' * 499);
      expect(pollError, 'e' * 499);
      expect(appVersion, 'v' * 63);
      for (final value in [userNote, refundReason, pollError, appVersion, report.description]) {
        expect(hasLoneSurrogate(value), isFalse);
      }

      // 1998 ASCII + 😀 fits cleanly inside 2000 UTF-16 code units.
      final fits = buildSwapSupportReport(
        swap: sampleSwap(),
        fmt: fmt,
        app: 'mobile',
        now: DateTime.utc(2026, 12, 11, 7, 5),
        userNote: '${'b' * 1998}😀',
      );
      expect(fits.senotiPayload['user_note'], '${'b' * 1998}😀');

      // Description boundary with emoji straddling 5000 UTF-16 code units.
      final descBoundary = sanitizeForOneClickForm('${'d' * 4999}😀tail');
      expect(descBoundary, 'd' * 4999);
      expect(hasLoneSurrogate(descBoundary), isFalse);

      // Must round-trip cleanly as UTF-8 JSON with no unpaired surrogate escapes.
      final encoded = jsonEncode(report.senotiPayload);
      expect(utf8.encode(encoded), isNotEmpty);
      expect(encoded, isNot(contains(r'\ud83d')));
    });

    test('strips C0 and C1 control characters while preserving tab, CR and LF', () {
      final swap = sampleSwap(refundReason: 'slip\u0085page\u009F\nreason', pollError: 'err\u0080or\u0007\tcode');
      final report = buildSwapSupportReport(
        swap: swap,
        fmt: fmt,
        app: 'mobile',
        appVersion: '1.8.0\u0085+180\u009F',
        now: DateTime.utc(2026, 12, 11, 7, 5),
        userNote: 'line1\u0085line2\u0080\tkept\r\nline3\u009F',
      );

      final userNote = report.senotiPayload['user_note'] as String;
      final refundReason = report.senotiPayload['refund_reason'] as String;
      final pollError = report.senotiPayload['poll_error'] as String;
      final appVersion = report.senotiPayload['app_version'] as String;

      expect(userNote, 'line1line2\tkept\r\nline3');
      expect(refundReason, 'slippage\nreason');
      expect(pollError, 'error\tcode');
      expect(appVersion, '1.8.0+180');

      final c1Pattern = RegExp(r'[\u007F-\u009F]');
      for (final field in [userNote, refundReason, pollError, appVersion, report.description]) {
        expect(c1Pattern.hasMatch(field), isFalse);
      }
      expect(report.description, contains('line1line2\tkept\r\nline3'));
      expect(report.description, contains('slippage\nreason'));
      expect(report.description, contains('error\tcode'));
    });
  });

  group("NEAR's support form", () {
    test('would submit the link of a swap in any status, all we wrote in it', () {
      for (final status in SwapStatus.values) {
        final report = buildSwapSupportReport(
          swap: sampleSwap(status: status, refundReason: 'slippage > 1%', pollError: 'HTTP 502 <bad gateway>\u0007'),
          fmt: fmt,
          app: 'mobile',
          now: DateTime.utc(2026, 12, 11, 7, 5),
          userNote: 'Paid < 10 min ago \u0000 ${'你😀' * 1000}',
        );
        final form = NearSupportForm.open(report.formUri);

        expect(form.refusals, isEmpty, reason: status.wire);
        expect(form.description, report.description, reason: status.wire);
        expect(form.transactionLink, report.explorerUrl, reason: status.wire);
      }
    });

    test('is reached by the longest link there can be', () {
      final longest = '你' * swapSupportMaxDescriptionLength;
      final report = buildSwapSupportReport(
        swap: sampleSwap(refundReason: longest, pollError: longest),
        fmt: fmt,
        app: 'mobile',
        now: DateTime.utc(2026, 12, 11, 7, 5),
        userNote: longest,
      );

      expect(report.formUri.toString().length, lessThan(NearSupportForm.maxLinkLength));
    });

    test('refuses what the real one does', () {
      NearSupportForm form(String description, String link) => NearSupportForm.open(
        Uri.https('near.com', '/support', {'description': description, 'transactionLink': link}),
      );

      expect(form('Stuck', 'https://near.com').refusals, isEmpty);
      expect(form(' ', 'https://near.com').refusals, hasLength(1));
      expect(form('a < b', 'https://near.com').refusals, hasLength(1));
      expect(form('a\u0007b', 'https://near.com').refusals, hasLength(1));
      expect(form('Stuck', 'http://near.com').refusals, hasLength(1));
    });
  });

  group('findSignedQuoteForSwap', () {
    test('returns matching saved live quote by correlationId', () async {
      final matching = {'correlationId': 'corr-123', 'signature': 'ed25519:sig-xyz'};
      final other = {'correlationId': 'corr-999', 'signature': 'ed25519:other'};
      SharedPreferences.setMockInitialValues({
        'swap_live_quotes': [jsonEncode(other), jsonEncode(matching)],
      });

      final found = await findSignedQuoteForSwap(SwapService(), sampleSwap());
      expect(found, matching);
    });
  });

  group('submitSwapSupportReceipt', () {
    test('posts receipt to Senoti and returns true on 202', () async {
      final senoti = FakeSenoti();
      final swap = sampleSwap();
      final report = buildSwapSupportReport(swap: swap, fmt: fmt, app: 'mobile', now: DateTime.utc(2026, 12, 11, 7, 5));

      final saved = await submitSwapSupportReceipt(senoti: senoti.client, report: report);

      expect(saved, isTrue);
      expect(senoti.swapSupportReports, hasLength(1));
      expect(senoti.swapSupportReports.single['deposit_address'], 'qzDepositAddr');
    });

    test('returns false without throwing on server error or timeout', () async {
      final senoti = FakeSenoti()..answer = 500;
      final swap = sampleSwap();
      final report = buildSwapSupportReport(swap: swap, fmt: fmt, app: 'mobile', now: DateTime.utc(2026, 12, 11, 7, 5));

      expect(await submitSwapSupportReceipt(senoti: senoti.client, report: report), isFalse);

      final slow = FakeSenoti()..hold = Completer<void>();
      expect(
        await submitSwapSupportReceipt(senoti: slow.client, report: report, timeout: const Duration(milliseconds: 20)),
        isFalse,
      );
    });
  });

  group('SwapSupportController', () {
    final swap = sampleSwap();
    late FakeSenoti senoti;
    late ProviderContainer container;
    late List<Uri> opened;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      senoti = FakeSenoti();
      opened = [];
      container = ProviderContainer(
        overrides: [
          senotiClientProvider.overrideWithValue(senoti.client),
          swapServiceProvider.overrideWithValue(SwapService()),
          numberFormattingServiceProvider.overrideWithValue(fmt),
        ],
      );
      addTearDown(container.dispose);
    });

    Future<bool> submit([ActiveSwap? other]) => container
        .read(swapSupportProvider(other ?? swap).notifier)
        .submit(app: 'desktop', appVersion: '1.4.0', note: 'Stuck', openForm: (formUri) async => opened.add(formUri));

    test('records the receipt for the app, then opens the pre-filled form', () async {
      container.listen(swapSupportProvider(swap), (_, _) {});

      expect(await submit(), isTrue);

      final receipt = senoti.swapSupportReports.single;
      expect(receipt['app'], 'desktop');
      expect(receipt['app_version'], '1.4.0');
      expect(receipt['user_note'], 'Stuck');
      expect(opened.single.path, '/support');
      expect(opened.single.queryParameters['description'], isNot(contains(swapSupportTestNotice)));
      expect(container.read(swapSupportProvider(swap)), isFalse);
    });

    test('a swap the test harness made up opens the form marked as a test, and sends no receipt: one from a row, '
        'and one from its form kept past the harness, over a restart too', () async {
      final sample = swap.order.quote;
      final order = await SwapHarnessService().createSwap(
        SwapHarnessService.quoteFor(
          from: SwapHarnessService.usdc,
          to: SwapHarnessService.qtc,
          amount: BigInt.from(25000000),
          refundAddress: sample.recipient,
          recipient: sample.refundAddress,
          deadline: sample.deadline,
        ),
      );
      final made = ActiveSwap(
        order: SwapOrder(quote: order.quote, status: SwapStatus.failed),
        accountId: swap.accountId,
        accountName: swap.accountName,
        startedAt: swap.startedAt,
        depositByHand: true,
      );
      final restored = ActiveSwap.fromJson(jsonDecode(jsonEncode(made.toJson())) as Map<String, dynamic>);
      expect(container.read(swapHarnessServiceProvider), isNull);

      for (final fake in [sampleSwap(simulated: true), made, restored]) {
        container.listen(swapSupportProvider(fake), (_, _) {});
        expect(await submit(fake), isTrue);
        expect(NearSupportForm.open(opened.removeLast()).description, startsWith(swapSupportTestNotice));
        expect(senoti.requests, isEmpty);
      }
    });

    test('a real swap is asked about as one while the test harness is on', () async {
      container.read(swapHarnessServiceProvider.notifier).state = SwapHarnessService();
      container.listen(swapSupportProvider(swap), (_, _) {});

      expect(await submit(), isTrue);

      expect(senoti.swapSupportReports, hasLength(1));
      expect(NearSupportForm.open(opened.single).description, isNot(contains(swapSupportTestNotice)));
    });

    test('a second request while one is under way does nothing', () async {
      container.listen(swapSupportProvider(swap), (_, _) {});
      senoti.hold = Completer<void>();

      final first = submit();
      expect(container.read(swapSupportProvider(swap)), isTrue);
      expect(await submit(), isFalse);
      senoti.hold!.complete();

      expect(await first, isTrue);
      expect(senoti.swapSupportReports, hasLength(1));
      expect(opened, hasLength(1));
    });

    test('opens nothing once its sheet closed while the receipt was on its way', () async {
      final sheet = container.listen(swapSupportProvider(swap), (_, _) {});
      senoti.hold = Completer<void>();

      final request = submit();
      sheet.close();
      await container.pump();
      senoti.hold!.complete();

      expect(await request, isFalse);
      expect(opened, isEmpty);
    });
  });
}
