import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:clock/clock.dart';
import 'package:ed25519_edwards/ed25519_edwards.dart' as ed25519;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quantus_sdk/generated/bell/pallets/balances.dart' as balances;
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/models/swap_preflight.dart';
import 'package:wallet_core/providers/app_lifecycle_state_provider.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/connectivity_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/swap_harness_service.dart';
import 'package:wallet_core/services/transaction_submission_service.dart';
import 'package:wallet_core/services/user_approval.dart';
import 'package:resonance_network_wallet/services/telemetry_identity.dart';
import 'package:resonance_network_wallet/v2/components/copy_icon_button.dart';
import 'package:resonance_network_wallet/v2/components/search_field.dart';
import 'package:resonance_network_wallet/v2/screens/swap/review_swap_screen.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_debug_screen.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_progress_screen.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_screen.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_summary.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../extensions.dart';
import '../fakes.dart';

const _usdc = SwapToken(assetId: 'nep141:usdc.omft.near', symbol: 'USDC', network: 'ETH', decimals: 6, usdPrice: 1);
const _external = '0xa5f3c2b1d4e8a7c9f2b5e6d7c8b9a0f1e2d3c7b9';
final _deposit = 'qzdeposit${'y' * 40}';
const _qtc = SwapToken(
  assetId: 'nep141:qtc.omft.near',
  symbol: 'QTC',
  network: SwapToken.quantusNetwork,
  decimals: AppConstants.decimals,
  usdPrice: 0.1,
  isQuantus: true,
);
const _wnear = <String, dynamic>{
  'assetId': 'nep141:wrap.near',
  'decimals': 24,
  'blockchain': 'near',
  'symbol': 'wNEAR',
  'price': 5,
};
const _tester = 'tester.near';
const _preflight = SwapPreflight(assetId: 'nep141:wrap.near', address: _tester);
const _wnearStandIn = SwapToken(
  assetId: 'nep141:wrap.near',
  symbol: 'WNEAR',
  network: 'NEAR',
  decimals: 24,
  usdPrice: 5,
  isQuantus: true,
);
const _listedQtc = <String, dynamic>{
  'assetId': 'nep141:qtc.omft.near',
  'decimals': AppConstants.decimals,
  'blockchain': 'qtc',
  'symbol': 'QTC',
  'price': 0.1,
};
final _managerKeyPair = ed25519.generateKey();
final _managerPublicKey = OneClickQuoteSignature.encodeKey(Uint8List.fromList(_managerKeyPair.publicKey.bytes));
final _unit = BigInt.from(10).pow(AppConstants.decimals);

/// Remote config as the swap screens see it; [allowed] is the geo verdict.
class _SwapConfig extends RemoteConfigNotifier {
  _SwapConfig._(this.service) : super(service);

  factory _SwapConfig({bool allowed = true}) {
    final model = RemoteConfigModel.fromJson({'geoNearAllowed': allowed});
    return _SwapConfig._(FakeRemoteConfigService(model, remote: model));
  }

  final FakeRemoteConfigService service;

  static final _denied = RemoteConfigModel.fromJson(const {'geoNearAllowed': false});

  void revokeGeo() => state = _denied;

  /// The next refresh, such as the one after authentication, finds the
  /// location no longer allowed.
  void denyNextRefresh() => service.remote = _denied;
}

/// 1Click stand-in: a dry quote pays [dryOut], a live one [liveOut] with a
/// deposit address, both with 1% slippage. An exact-output quote pays out what
/// it was asked for and costs [dryOut] or [liveOut] instead, 1% of it buffer. The token list has USDC on
/// Ethereum plus [listed], and answers [tokensStatus]. A quote names the fixed
/// fees given, and one fee recipient for each of [feesBps].
class _OneClick {
  final BigInt dryOut;
  final BigInt liveOut;
  final List<Map<String, dynamic>> listed;
  final BigInt? withdrawFee;
  final BigInt? refundFee;
  final List<int> feesBps;
  int tokensStatus;

  /// What every quote is refused with.
  String? quoteError;

  /// What every quote values its payout at, its payment being worth 25.
  String amountOutUsd = '24.86';

  /// What the status endpoint answers, and with which HTTP status.
  String status = 'PENDING_DEPOSIT';
  int statusCode = 200;

  /// Holds every status answer until completed.
  Completer<void>? holdStatus;
  final requests = <http.Request>[];

  /// CoinGecko takes the request and never answers.
  bool coinGeckoHangs = false;

  /// Holds every live quote answer until completed.
  Completer<void>? holdLive;

  _OneClick({
    required this.dryOut,
    BigInt? liveOut,
    this.listed = const [_listedQtc],
    this.tokensStatus = 200,
    this.withdrawFee,
    this.refundFee,
    this.feesBps = const [20],
  }) : liveOut = liveOut ?? dryOut;

  Iterable<http.Request> get liveQuotes =>
      requests.where((r) => r.url.path == '/v0/quote' && (jsonDecode(r.body) as Map)['dry'] == false);

  /// Holds every address save until completed.
  Completer<void>? holdSave;

  /// What every address save fails with.
  Object? saveError;

  /// Holds every dry quote until completed.
  Completer<void>? holdQuote;

  SwapService service({bool preflight = false}) => _OneClickService(this, preflight: preflight);

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    if (coinGeckoHangs && request.url.host == Uri.parse(AppConstants.coingeckoEndpoint).host) {
      return Completer<http.Response>().future;
    }
    return switch (request.url.path) {
      '/v0/tokens' => http.Response(
        jsonEncode([
          {'assetId': _usdc.assetId, 'decimals': 6, 'blockchain': 'eth', 'symbol': 'USDC', 'price': 1},
          ...listed,
        ]),
        tokensStatus,
      ),
      '/v0/quote' => await _quote(request),
      '/v0/deposit/submit' => http.Response('{}', 200),
      '/v0/status' => await _status(),
      _ => http.Response('down', 503),
    };
  }

  Future<http.Response> _status() async {
    if (holdStatus != null) await holdStatus!.future;
    return http.Response(jsonEncode({'status': status}), statusCode);
  }

  Future<http.Response> _quote(http.Request request) async {
    final body = jsonDecode(request.body) as Map<String, dynamic>;
    if (body['dry'] == false && holdLive != null) await holdLive!.future;
    if (body['dry'] == true && holdQuote != null) await holdQuote!.future;
    if (quoteError != null) return http.Response(jsonEncode({'message': quoteError}), 400);
    return http.Response(jsonEncode(_quoteJson(body)), 200);
  }

  Map<String, dynamic> _quoteJson(Map<String, dynamic> request) {
    final dry = request['dry'] as bool;
    final out = dry ? dryOut : liveOut;
    final buffered = '${out * BigInt.from(10000 - (request['slippageTolerance'] as int)) ~/ BigInt.from(10000)}';
    final exactOutput = request['swapType'] == 'EXACT_OUTPUT';
    final response = {
      'quote': {
        if (!dry) 'depositAddress': _deposit,
        'amountIn': exactOutput ? '$out' : request['amount'],
        'minAmountIn': exactOutput ? buffered : request['amount'],
        'amountOut': exactOutput ? request['amount'] : '$out',
        'minAmountOut': exactOutput ? request['amount'] : buffered,
        'amountInUsd': '25.0',
        'amountOutUsd': amountOutUsd,
        if (!dry) 'deadline': DateTime.now().toUtc().add(const Duration(minutes: 20)).toIso8601String(),
        'timeEstimate': 60,
        'withdrawFee': ?withdrawFee?.toString(),
        'refundFee': ?refundFee?.toString(),
      },
      'quoteRequest': {
        for (final k in const [
          'dry',
          'swapType',
          'originAsset',
          'destinationAsset',
          'amount',
          'slippageTolerance',
          'refundTo',
          'recipient',
          'deadline',
          'confidentiality',
        ])
          k: request[k],
        'appFees': [
          for (final fee in feesBps)
            {'recipient': '2238fd089f1c92b206c218cd16b8676cb98964e0d50f8ab729c6396a81e07805', 'fee': fee},
        ],
      },
      'correlationId': dry ? 'dry' : 'live',
      'timestamp': DateTime.now().toUtc().toIso8601String(),
    };
    final message = utf8.encode(OneClickQuoteSignature.hash(response));
    return {
      ...response,
      'signature': OneClickQuoteSignature.encodeKey(ed25519.sign(_managerKeyPair.privateKey, message)),
    };
  }
}

/// [SwapService] on the stand-in, whose address save waits on [_OneClick.holdSave]
/// and fails with [_OneClick.saveError].
class _OneClickService extends SwapService {
  final _OneClick oneClick;

  _OneClickService(this.oneClick, {required super.preflight})
    : super(
        endpoint: 'https://oneclick.test',
        client: MockClient(oneClick.handle),
        managerPublicKey: _managerPublicKey,
        quantusAssetId: preflight ? _preflight.assetId : null,
      );

  @override
  Future<void> saveAddress(String network, String address) async {
    await oneClick.holdSave?.future;
    if (oneClick.saveError case final error?) throw error;
    await super.saveAddress(network, address);
  }
}

/// Approval that answers [result], once [hold] completes when there is one.
class _Approval implements UserApproval {
  _Approval(this.result, {this.hold});

  final ApprovalResult result;
  final Completer<void>? hold;

  @override
  Future<ApprovalAvailability> availability() async => ApprovalAvailability.available;

  @override
  Future<ApprovalResult> approve({required String reason}) async {
    await hold?.future;
    return result;
  }
}

/// The chain refusing every transfer.
class _RefusingSubmission extends FakeTransactionSubmissionService {
  @override
  Future<String> balanceTransfer(
    Account account, {
    required RuntimeCall call,
    required String targetAddress,
    required BigInt amount,
    required BigInt fee,
  }) async => throw StateError('chain down');
}

/// The wallet as it sends a deposit: it holds what the transfer spends back
/// from the account before broadcasting it, so what the account can spend
/// drops while it goes out.
class _HoldingBackSubmission extends FakeTransactionSubmissionService {
  _HoldingBackSubmission({required this.holdBack});

  /// Takes the transfer's amount and fee from what the account can spend.
  final void Function(BigInt amount, BigInt fee) holdBack;

  @override
  Future<String> balanceTransfer(
    Account account, {
    required RuntimeCall call,
    required String targetAddress,
    required BigInt amount,
    required BigInt fee,
  }) {
    holdBack(amount, fee);
    return super.balanceTransfer(account, call: call, targetAddress: targetAddress, amount: amount, fee: fee);
  }
}

/// The notices the screens raise from here on, in order. They are shown by a
/// host the app mounts at its root; this stands in for it.
List<String> _recordToasts() {
  final toasts = ToastController.instance..registerHost();
  final messages = <String>[];
  void record() {
    final message = toasts.value?.message;
    if (message != null) messages.add(message);
  }

  toasts.addListener(record);
  addTearDown(() {
    toasts
      ..removeListener(record)
      ..dismiss()
      ..unregisterHost();
  });
  return messages;
}

SwapQuote _quote({
  required SwapToken from,
  required SwapToken to,
  required BigInt amountIn,
  required BigInt amountOut,
  required String refund,
  required String recipient,
  String? depositAddress,
  String? depositMemo,
  DateTime? deadline,
  BigInt? withdrawFee,
  BigInt? refundFee,
  int feeBps = 0,
  double amountOutUsd = 24.86,
  int slippageBps = 100,
}) => SwapQuote(
  fromToken: from,
  toToken: to,
  amountIn: amountIn,
  minAmountIn: amountIn,
  amountOut: amountOut,
  minAmountOut: amountOut * BigInt.from(99) ~/ BigInt.from(100),
  amountInUsd: 25,
  amountOutUsd: amountOutUsd,
  slippageBps: slippageBps,
  refundAddress: refund,
  recipient: recipient,
  deadline: deadline ?? clock.now().add(const Duration(minutes: 20)),
  timeEstimate: const Duration(minutes: 1),
  correlationId: 'c',
  signature: 'ed25519:sig',
  depositAddress: depositAddress,
  depositMemo: depositMemo,
  withdrawFee: withdrawFee,
  refundFee: refundFee,
  feeBps: feeBps,
);

/// The user TelemetryDeck sends the app's signals as, in these tests.
const _telemetryUser = 'fedcba9876543210fedcba9876543210fedcba9876543210fedcba9876543210';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final l10n = lookupAppLocalizations(const Locale('en'));
  final account = makeAccount(1);
  final outQuote = _quote(
    from: _qtc,
    to: _usdc,
    amountIn: _unit * BigInt.from(250),
    amountOut: BigInt.from(24860000),
    refund: account.accountId,
    recipient: _external,
  );

  /// [outQuote] as 1Click reserved it: with the deposit address a status poll needs.
  final liveQuote = _quote(
    from: _qtc,
    to: _usdc,
    amountIn: _unit * BigInt.from(250),
    amountOut: BigInt.from(24860000),
    refund: account.accountId,
    recipient: _external,
    depositAddress: _deposit,
  );

  late List<MethodCall> telemetry;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().initialize();
    telemetry = recordTelemetry();
  });

  Iterable<Map<Object?, Object?>> signals(String type) =>
      telemetry.map((c) => c.arguments as Map<Object?, Object?>).where((a) => a['signalType'] == type);

  /// [services] stands in for the remote config rebuilding the service.
  /// What the account can spend is [balance], or [spendable] for a test to
  /// change it; never both.
  List<Override> overrides(
    SwapService service, {
    BigInt? balance,
    StateProvider<BigInt>? spendable,
    FakeTransactionSubmissionService? submission,
    StateProvider<SwapService>? services,
    _SwapConfig? config,
    SwapPreflight? preflight,
    FakeSettingsService? settings,
    Future<BigInt> Function()? depositFee,
  }) {
    if (balance != null && spendable != null) {
      throw ArgumentError('What the account can spend is given twice: as balance and as spendable.');
    }
    return [
      settingsServiceProvider.overrideWithValue(
        settings ?? FakeSettingsService(activeAccount: RegularAccount(account)),
      ),
      isOnlineProvider.overrideWith((ref) => true),
      l10nProvider.overrideWithValue(l10n),
      remoteConfigProvider.overrideWith((ref) => config ?? _SwapConfig()),
      swapPreflightProvider.overrideWithValue(preflight),
      services == null
          ? swapServiceProvider.overrideWithValue(service)
          : swapServiceProvider.overrideWith((ref) => ref.watch(services)),
      effectiveBalanceProviderFamily.overrideWith(
        (ref, _) => AsyncValue.data(spendable == null ? balance ?? _unit * BigInt.from(1000) : ref.watch(spendable)),
      ),
      swapDepositFeeProvider.overrideWith((ref, _) async => await depositFee?.call() ?? _unit ~/ BigInt.from(50)),
      balancesServiceProvider.overrideWithValue(FakeBalancesService()),
      transactionSubmissionServiceProvider.overrideWithValue(submission ?? FakeTransactionSubmissionService()),
    ];
  }

  /// [order] as the swap the app follows, started [age] ago; the app sent the
  /// deposit of a swap out of QTC, a swap in waits for one from elsewhere.
  ActiveSwap activeSwap(SwapOrder order, {Duration age = const Duration(minutes: 1)}) {
    final swapOut = order.quote.fromToken.isQuantus;
    return ActiveSwap(
      order: order,
      accountId: account.accountId,
      accountName: account.name,
      startedAt: clock.now().subtract(age),
      depositByHand: !swapOut,
      depositTxHash: swapOut ? '0xtxhash' : null,
      depositFee: swapOut ? _unit ~/ BigInt.from(50) : null,
    );
  }

  /// Settings with [swap] kept on the device, as a restart finds it.
  FakeSettingsService settingsWith(ActiveSwap swap) =>
      FakeSettingsService(activeAccount: RegularAccount(account), activeSwaps: [swap]);

  ProviderContainer containerOf(WidgetTester tester) =>
      ProviderScope.containerOf(tester.element(find.byType(SwapProgressScreen)));

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder svg(String asset) =>
      find.byWidgetPredicate((w) => w is SvgPicture && (w.bytesLoader as SvgAssetLoader).assetName == asset);

  /// Turns the form around to swap out of QTC; it opens as a purchase. The
  /// arrows between the sides come after the dot by the typed side's USD value.
  Future<void> swapOut(WidgetTester tester) async {
    await tester.tap(svg('assets/v2/swap_arrows_down_up.svg').last);
    await tester.pump();
  }

  QuantusButton button(WidgetTester tester, String label) =>
      tester.widget<QuantusButton>(find.ancestor(of: find.text(label), matching: find.byType(QuantusButton)));

  /// A phone-sized view, so that a tall sheet's button is on screen.
  void phoneView(WidgetTester tester) {
    tester.view.physicalSize = const Size(402 * 3, 874 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
  }

  group('SwapScreen', () {
    testWidgets('opens as a purchase of QTC and flips direction with the arrows', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(oneClick.service(), balance: _unit * BigInt.from(100)),
      );
      await settle(tester);

      expect(find.text('FROM'), findsOneWidget);
      expect(find.text(account.name), findsOneWidget);
      expect(find.text(l10n.swapExternalWallet), findsOneWidget);
      final fromHeader = tester.getTopLeft(find.text('FROM')).dy;
      expect(tester.getTopLeft(find.text(l10n.swapExternalWallet)).dy, closeTo(fromHeader, 4));
      expect(button(tester, l10n.swapAddRefundAddress).isDisabled, isFalse);

      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      expect(button(tester, l10n.swapAddRefundAddress).isDisabled, isFalse);

      await swapOut(tester);
      expect(button(tester, l10n.swapAddRecipientAddress).isDisabled, isFalse);
      expect(tester.getTopLeft(find.text(account.name)).dy, closeTo(fromHeader, 4));

      await tester.enterText(find.byType(TextField), '1000');
      await tester.pump();
      expect(button(tester, l10n.sendLogicInsufficientBalance).isDisabled, isTrue);

      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      expect(button(tester, l10n.swapAddRecipientAddress).isDisabled, isFalse);
      expect(find.text('1'), findsOneWidget);
    });

    testWidgets('a swap out shows the most it can put in, less the fee and the existential deposit; a tap types it', (
      tester,
    ) async {
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(oneClick.service(), balance: _unit * BigInt.from(100)),
      );
      await settle(tester);
      final max = find.text('${l10n.sendInputAmountMax} 99.979 QTC');
      expect(max, findsNothing);

      await swapOut(tester);
      await settle(tester);
      expect(max, findsOneWidget);
      await tester.tap(max);
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '99.979');
      expect(button(tester, l10n.swapAddRecipientAddress).isDisabled, isFalse);

      await tester.enterText(find.byType(TextField), '99.98');
      await tester.pump();
      expect(button(tester, l10n.sendLogicInsufficientBalance).isDisabled, isTrue);

      await tester.tap(find.text('9.998'));
      await tester.pump();
      expect(tester.getTopLeft(find.byType(TextField)).dy, greaterThan(tester.getTopLeft(find.text('TO')).dy));
      await tester.tap(max);
      await tester.pump();
      expect(tester.getTopLeft(find.byType(TextField)).dy, lessThan(tester.getTopLeft(find.text('TO')).dy));
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '99.979');
      expect(button(tester, l10n.swapAddRecipientAddress).isDisabled, isFalse);

      await swapOut(tester);
      expect(max, findsNothing);
    });

    testWidgets('while the amount is typed, chips put a share of the most the account can pay in', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(oneClick.service(), balance: _unit * BigInt.from(100)),
      );
      await settle(tester);
      await swapOut(tester);
      await settle(tester);
      final half = find.text(l10n.commonPercent('50'));
      expect(half, findsNothing);

      await tester.enterText(find.byType(TextField), '1');
      await tester.pump();
      expect(half, findsOneWidget);
      await tester.tap(half);
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '49.9895');
      expect(half, findsOneWidget);

      await tester.tap(find.text(l10n.sendInputAmountMax));
      await tester.pump();
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '99.979');

      await swapOut(tester);
      await tester.enterText(find.byType(TextField), '1');
      await tester.pump();
      expect(half, findsNothing);
    });

    testWidgets('the token picker opens two thirds high, lists every token and filters them by search', (tester) async {
      final oneClick = _OneClick(
        dryOut: BigInt.one,
        listed: [
          _listedQtc,
          {'assetId': 'nep141:sol-usdc.omft.near', 'decimals': 6, 'blockchain': 'sol', 'symbol': 'USDC', 'price': 1},
          for (var i = 1; i <= 12; i++)
            {'assetId': 'nep141:coin$i.near', 'decimals': 18, 'blockchain': 'near', 'symbol': 'coin$i', 'price': 1},
        ],
      );
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);

      await tester.tap(find.text('USDC'));
      await settle(tester);
      expect(find.text(l10n.swapTokenPickerPayWith), findsOneWidget);
      expect(
        tester.getTopLeft(find.byType(BottomSheetContainer)).dy,
        tester.getSize(find.byType(MaterialApp)).height / 3,
      );

      final search = find.descendant(of: find.byType(SearchField), matching: find.byType(TextField));
      await tester.enterText(search, 'coin12');
      await tester.pump();
      expect(find.text('COIN12'), findsOneWidget);
      expect(find.text('COIN1'), findsNothing);

      await tester.enterText(search, 'usdc');
      await tester.pump();
      expect(find.text('Solana'), findsOneWidget);
      expect(find.text('Ethereum'), findsNWidgets(2));

      await tester.enterText(search, 'solana');
      await tester.pump();
      expect(find.text('Solana'), findsOneWidget);
      expect(find.text('Ethereum'), findsOneWidget);
      expect(find.text('COIN12'), findsNothing);

      await tester.enterText(search, 'nothing');
      await tester.pump();
      expect(find.text(l10n.swapTokenPickerNoMatch), findsOneWidget);

      await tester.enterText(search, 'coin12');
      await tester.pump();
      await tester.tap(find.text('COIN12'));
      await settle(tester);
      expect(find.byType(BottomSheetContainer), findsNothing);

      await tester.tap(find.text('QTC'));
      await settle(tester);
      expect(find.text(l10n.swapTokenPickerReceive), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await settle(tester);
      expect(find.byType(BottomSheetContainer), findsNothing);
      expect(find.text(l10n.swapAddRefundAddress), findsOneWidget);
      expect(find.text('COIN12'), findsOneWidget);
    });

    testWidgets('quotes QTC under the asset id 1Click lists it with', (tester) async {
      const listedId = 'nep141:quantus.omft.near';
      final oneClick = _OneClick(
        dryOut: BigInt.from(1000000),
        listed: [
          {..._listedQtc, 'assetId': listedId},
        ],
      );
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);

      await swapOut(tester);
      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      await tester.tap(find.text(l10n.swapAddRecipientAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);

      final quote = oneClick.requests.singleWhere((r) => r.url.path == '/v0/quote');
      expect((jsonDecode(quote.body) as Map)['originAsset'], listedId);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
    });

    testWidgets('an address given before the amount waits on the form, and Get a Quote then opens the review', (
      tester,
    ) async {
      final oneClick = _OneClick(dryOut: BigInt.from(1000000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);

      await tester.tap(find.text(l10n.swapAddRefundAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);

      expect(oneClick.requests.where((r) => r.url.path == '/v0/quote'), isEmpty);
      expect(find.text(l10n.swapRefundTo.toUpperCase()), findsOneWidget);
      expect(find.text(AddressFormattingService.formatAddress(_external)), findsOneWidget);
      expect(button(tester, l10n.swapGetQuote).isDisabled, isTrue);

      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      expect(button(tester, l10n.swapGetQuote).isDisabled, isFalse);
      await tester.tap(find.text(l10n.swapGetQuote));
      await settle(tester);

      final quote = jsonDecode(oneClick.requests.singleWhere((r) => r.url.path == '/v0/quote').body) as Map;
      expect(quote['refundTo'], _external);
      expect(quote['recipient'], account.accountId);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
    });

    testWidgets('flipping the direction keeps the address: where a refund would go becomes who is paid', (
      tester,
    ) async {
      final oneClick = _OneClick(dryOut: BigInt.from(1000000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);

      await tester.tap(find.text(l10n.swapAddRefundAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);
      expect(find.text(l10n.swapRefundTo.toUpperCase()), findsOneWidget);

      await swapOut(tester);
      expect(find.text(l10n.swapRefundTo.toUpperCase()), findsNothing);
      expect(find.text(l10n.swapReviewRecipient.toUpperCase()), findsOneWidget);
      expect(find.text(AddressFormattingService.formatAddress(_external)), findsOneWidget);

      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      await tester.tap(find.text(l10n.swapGetQuote));
      await settle(tester);

      final quote = jsonDecode(oneClick.requests.singleWhere((r) => r.url.path == '/v0/quote').body) as Map;
      expect(quote['recipient'], _external);
      expect(quote['refundTo'], account.accountId);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
    });

    testWidgets('a token on the same network keeps the address, one on another network clears it', (tester) async {
      final oneClick = _OneClick(
        dryOut: BigInt.one,
        listed: [
          _listedQtc,
          {'assetId': 'nep141:eth-usdt.omft.near', 'decimals': 6, 'blockchain': 'eth', 'symbol': 'USDT', 'price': 1},
          {'assetId': 'nep141:sol-bonk.omft.near', 'decimals': 5, 'blockchain': 'sol', 'symbol': 'BONK', 'price': 1},
        ],
      );
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);

      await tester.tap(find.text(l10n.swapAddRefundAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);
      final address = find.text(AddressFormattingService.formatAddress(_external));
      expect(address, findsOneWidget);

      await tester.tap(find.text('USDC'));
      await settle(tester);
      await tester.tap(find.text('USDT'));
      await settle(tester);
      expect(find.byType(BottomSheetContainer), findsNothing);
      expect(address, findsOneWidget);
      expect(find.text(l10n.swapGetQuote), findsOneWidget);

      await tester.tap(find.text('USDT'));
      await settle(tester);
      await tester.tap(find.text('BONK'));
      await settle(tester);
      expect(find.byType(BottomSheetContainer), findsNothing);
      expect(address, findsNothing);
      expect(find.text(l10n.swapAddRefundAddress), findsOneWidget);
    });

    testWidgets('reloads the listing when the remote asset id changes while the screen is open', (tester) async {
      const otherId = 'nep141:quantus.omft.near';
      final before = _OneClick(dryOut: BigInt.from(1000000));
      final after = _OneClick(
        dryOut: BigInt.from(1000000),
        listed: [
          {..._listedQtc, 'assetId': otherId},
        ],
      );
      final services = StateProvider<SwapService>((_) => before.service());
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(before.service(), services: services),
      );
      await settle(tester);
      expect(find.text('FROM'), findsOneWidget);

      ProviderScope.containerOf(tester.element(find.byType(SwapScreen))).read(services.notifier).state = after
          .service();
      await settle(tester);

      await swapOut(tester);
      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      await tester.tap(find.text(l10n.swapAddRecipientAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);

      final quote = after.requests.singleWhere((r) => r.url.path == '/v0/quote');
      expect((jsonDecode(quote.body) as Map)['originAsset'], otherId);
      expect(before.requests.where((r) => r.url.path == '/v0/quote'), isEmpty);
    });

    testWidgets('an address sheet open across the asset id change cannot quote the old QTC', (tester) async {
      const otherId = 'nep141:quantus.omft.near';
      final before = _OneClick(dryOut: BigInt.from(1000000));
      final after = _OneClick(
        dryOut: BigInt.from(1000000),
        listed: [
          {..._listedQtc, 'assetId': otherId},
        ],
      );
      final services = StateProvider<SwapService>((_) => before.service());
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(before.service(), services: services),
      );
      await settle(tester);
      await swapOut(tester);
      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      await tester.tap(find.text(l10n.swapAddRecipientAddress));
      await settle(tester);

      ProviderScope.containerOf(tester.element(find.byType(SwapScreen))).read(services.notifier).state = after
          .service();
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);

      expect(before.requests.where((r) => r.url.path == '/v0/quote'), isEmpty);
      final formQuote = after.requests.singleWhere((r) => r.url.path == '/v0/quote');
      expect((jsonDecode(formQuote.body) as Map)['originAsset'], otherId);
      expect(find.byType(ReviewSwapScreen), findsNothing);
      expect(find.text(l10n.swapContinue), findsNothing);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('shows swaps as unavailable while 1Click does not list QTC, or lists it without a price', (
      tester,
    ) async {
      for (final listed in [
        <Map<String, dynamic>>[],
        [
          {..._listedQtc, 'price': 0},
        ],
      ]) {
        final oneClick = _OneClick(dryOut: BigInt.one, listed: listed);
        await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
        await settle(tester);

        expect(find.text(l10n.swapDisabledTitle), findsOneWidget);
        expect(find.text(l10n.swapUnavailableTitle), findsNothing);
        expect(find.text(l10n.commonTryAgain), findsNothing);
        expect(find.text('FROM'), findsNothing);
        expect(find.text(l10n.swapAddRecipientAddress), findsNothing);
      }
    });

    testWidgets('opens the form in 1Click order once a CoinGecko request that never answers times out', (tester) async {
      final oneClick = _OneClick(
        dryOut: BigInt.one,
        listed: [
          _listedQtc,
          {..._wnear, 'coingeckoId': 'wrapped-near'},
        ],
      )..coinGeckoHangs = true;
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      expect(oneClick.requests.where((r) => r.url.path == '/api/v3/coins/markets'), hasLength(1));
      expect(find.text('FROM'), findsNothing);

      await tester.pump(CoinGeckoService.requestTimeout);
      await settle(tester);
      expect(find.text('FROM'), findsOneWidget);
      expect(find.text('USDC'), findsOneWidget);
    });

    testWidgets('shows swaps as unavailable with a retry while 1Click cannot be reached', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one, tokensStatus: 503);
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);

      expect(find.text(l10n.swapUnavailableTitle), findsOneWidget);
      expect(find.text(l10n.swapUnavailableUnreachable), findsOneWidget);
      expect(find.text('FROM'), findsNothing);

      oneClick.tokensStatus = 200;
      await tester.tap(find.text(l10n.commonTryAgain));
      await settle(tester);

      expect(find.text(l10n.swapUnavailableTitle), findsNothing);
      expect(find.text(l10n.swapDisabledTitle), findsNothing);
      expect(find.text('FROM'), findsOneWidget);
    });
  });

  group('quoting', () {
    for (final swapOutForm in [true, false]) {
      testWidgets(
        'swapping ${swapOutForm ? 'out' : 'in'}, a quote out takes no taps and opens nothing once the form moved on',
        (tester) async {
          final oneClick = _OneClick(dryOut: BigInt.from(24860000))..holdQuote = Completer<void>();
          await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
          await settle(tester);
          if (swapOutForm) await swapOut(tester);
          final addAddress = swapOutForm ? l10n.swapAddRecipientAddress : l10n.swapAddRefundAddress;
          await tester.enterText(find.byType(TextField), '10');
          await tester.pump();
          await tester.tap(find.text(addAddress));
          await settle(tester);
          await tester.enterText(find.byType(TextField).last, _external);
          await tester.pump();
          await tester.tap(find.text(l10n.swapContinue));
          await settle(tester);
          expect(find.byType(BottomSheetContainer), findsNothing);
          Iterable<http.Request> quotes() => oneClick.requests.where((r) => r.url.path == '/v0/quote');
          expect(quotes(), hasLength(1));

          await tester.tap(find.text(AddressFormattingService.formatAddress(_external)), warnIfMissed: false);
          await settle(tester);
          expect(find.byType(BottomSheetContainer), findsNothing);
          expect(quotes(), hasLength(1));

          await tester.enterText(find.byType(TextField), '20');
          await tester.pump();
          oneClick.holdQuote!.complete();
          await settle(tester);
          expect(find.byType(ReviewSwapScreen), findsNothing);

          oneClick.holdQuote = null;
          await tester.tap(find.text(l10n.swapGetQuote));
          await settle(tester);
          expect(find.byType(ReviewSwapScreen), findsOneWidget);
          expect(quotes(), hasLength(2));
        },
      );
    }

    /// Puts [_external] on a form without an amount, then types [amount].
    Future<void> addressThenAmount(WidgetTester tester, String addAddress, String amount) async {
      await tester.tap(find.text(addAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);
      await tester.enterText(find.byType(TextField), amount);
      await tester.pump();
    }

    testWidgets('the form switches from estimate to quote and the review itemizes included fees', (tester) async {
      final oneClick = _OneClick(
        dryOut: BigInt.from(6663915),
        listed: [
          {..._listedQtc, 'price': 70.45},
        ],
        withdrawFee: BigInt.from(300000),
        refundFee: BigInt.from(2000000000),
        feesBps: const [20, 20],
      );
      Iterable<http.Request> quotes() => oneClick.requests.where((r) => r.url.path == '/v0/quote');
      final fees = ['0.0004 QTC', '0.3 USDC'];
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await swapOut(tester);
      await addressThenAmount(tester, l10n.swapAddRecipientAddress, '0.1');

      expect(find.text('7.045'), findsOneWidget);
      expect(find.text(l10n.swapRateEstimateLabel('QTC', '70.45', 'USDC')), findsOneWidget);
      expect(find.text(l10n.swapEstimateNotice), findsOneWidget);
      expect(quotes(), isEmpty);

      await settle(tester);
      expect(find.text('6.6639'), findsOneWidget);
      expect(find.text(l10n.swapRateLabel('QTC', '69.9188', 'USDC')), findsOneWidget);
      expect(find.text(l10n.swapEstimateNotice), findsNothing);
      for (final fee in fees) {
        expect(find.text(fee), findsNothing);
      }
      expect(quotes(), hasLength(1));

      await tester.pump(swapFormQuoteLifetime);
      await settle(tester);
      expect(quotes(), hasLength(2));

      await tester.tap(find.text(l10n.swapGetQuote));
      await settle(tester);
      await settle(tester);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      expect(find.text(l10n.swapRateLabel('QTC', '69.9188', 'USDC')), findsOneWidget);
      for (final fee in [...fees, '0.002 QTC']) {
        expect(find.text(fee), findsOneWidget);
      }
      await tester.pump(swapFormQuoteLifetime * 2);
      expect(quotes(), hasLength(2));
    });

    testWidgets('a quote shows its USD values and only warns for a large shortfall', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await swapOut(tester);
      await addressThenAmount(tester, l10n.swapAddRecipientAddress, '250');
      expect(find.textContaining('%)'), findsNothing);

      await settle(tester);
      expect(find.text('\$24.86'), findsOneWidget);
      expect(find.byType(QuantusBanner), findsNothing);

      oneClick.amountOutUsd = '23.0';
      await tester.pump(swapFormQuoteLifetime);
      await settle(tester);
      expect(find.text('\$23.00'), findsOneWidget);
      expect(find.widgetWithText(QuantusBanner, l10n.swapBelowMarketWarning('8')), findsOneWidget);
    });

    testWidgets('a quote 1Click refuses says why under the rate, and Get a Quote asks again', (tester) async {
      final oneClick = _OneClick(dryOut: _unit * BigInt.from(95))..quoteError = 'Amount is too low';
      Iterable<http.Request> quotes() => oneClick.requests.where((r) => r.url.path == '/v0/quote');
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await addressThenAmount(tester, l10n.swapAddRefundAddress, '10');
      await settle(tester);

      expect(find.text(l10n.swapQuoteError('Amount is too low')), findsOneWidget);
      expect(find.text(l10n.swapEstimateNotice), findsNothing);
      expect(find.text('100'), findsOneWidget);
      expect(quotes(), hasLength(1));

      oneClick.quoteError = null;
      await tester.tap(find.text(l10n.swapGetQuote));
      await settle(tester);
      expect(find.byType(ReviewSwapScreen), findsNothing);
      expect(find.text('95'), findsOneWidget);
      expect(quotes(), hasLength(2));

      await tester.tap(find.text(l10n.swapGetQuote));
      await settle(tester);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      expect(quotes(), hasLength(2));
      await tester.pump(const Duration(seconds: 10));
    });
  });

  group('address sheet', () {
    /// Opens the recipient sheet for a swap out with an amount typed, fills
    /// the address, asks to keep it and taps Continue, which [oneClick] holds.
    Future<void> continueWithHeldSave(WidgetTester tester, _OneClick oneClick) async {
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await swapOut(tester);
      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      await tester.tap(find.text(l10n.swapAddRecipientAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapSaveAddress));
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await tester.pump();
    }

    testWidgets('Continue is busy while the address is kept, and pops the sheet once', (tester) async {
      final semantics = tester.ensureSemantics();
      final oneClick = _OneClick(dryOut: BigInt.from(24860000))..holdSave = Completer<void>();
      await continueWithHeldSave(tester, oneClick);
      // Its label keeps its room, unseen and unread.
      expect(
        find.descendant(
          of: find.byWidgetPredicate((w) => w is QuantusButton && w.isLoading),
          matching: find.bySemanticsLabel(l10n.swapContinue),
        ),
        findsNothing,
      );
      expect(find.descendant(of: find.byType(BottomSheetContainer), matching: find.byType(Loader)), findsOneWidget);

      oneClick.holdSave!.complete();
      await settle(tester);
      expect(find.byType(BottomSheetContainer), findsNothing);
      expect(find.text(l10n.swapReviewTitle), findsOneWidget);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      expect(find.byType(SwapScreen, skipOffstage: false), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('a sheet cancelled while its address is kept pops nothing when the save completes', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.from(24860000))..holdSave = Completer<void>();
      await continueWithHeldSave(tester, oneClick);
      await tester.tap(find.text(l10n.commonCancel));
      await settle(tester);
      expect(find.byType(BottomSheetContainer), findsNothing);

      oneClick.holdSave!.complete();
      await settle(tester);
      expect(find.byType(SwapScreen), findsOneWidget);
      expect(find.byType(ReviewSwapScreen), findsNothing);
      expect(find.text(l10n.swapAddRecipientAddress), findsOneWidget);
    });

    testWidgets('an address that cannot be kept is said, and the sheet stays with it', (tester) async {
      final toasts = _recordToasts();
      final oneClick = _OneClick(dryOut: BigInt.from(24860000))..saveError = const SwapSavedAddressesWriteException();
      await continueWithHeldSave(tester, oneClick);
      await settle(tester);

      expect(toasts, [l10n.swapSaveAddressFailed]);
      expect(find.byType(BottomSheetContainer), findsOneWidget);
      expect(find.text(_external), findsOneWidget);
      expect(find.text(l10n.swapContinue), findsOneWidget);
      expect(find.byType(ReviewSwapScreen), findsNothing);
      ToastController.instance.dismiss();
    });
  });

  group('slippage', () {
    testWidgets('the picked tolerance shows on the form and goes into the quote', (tester) async {
      phoneView(tester);
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      expect(find.text(l10n.commonPercent('1')), findsOneWidget);

      await tester.tap(find.text(l10n.swapSlippageTitle));
      await settle(tester);
      await tester.tap(find.text('2%'));
      await tester.pump();
      expect(find.text(l10n.commonPercent('1')), findsNWidgets(2));
      await tester.tap(find.text(l10n.commonSave));
      await settle(tester);
      expect(find.text(l10n.commonPercent('2')), findsOneWidget);

      await swapOut(tester);
      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      await tester.tap(find.text(l10n.swapAddRecipientAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);

      final quote = oneClick.requests.singleWhere((r) => r.url.path == '/v0/quote');
      expect((jsonDecode(quote.body) as Map)['slippageTolerance'], 200);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
    });
  });

  group('exact output', () {
    testWidgets('typing what arrives prices the payment and quotes that exact amount out', (tester) async {
      final oneClick = _OneClick(dryOut: _unit * BigInt.from(202));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await swapOut(tester);

      await tester.tap(find.text('0').last);
      await tester.pump();
      await tester.enterText(find.byType(TextField), '20');
      await tester.pump();
      expect(find.text('200'), findsOneWidget);

      await tester.tap(find.text(l10n.swapAddRecipientAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);

      final quote = jsonDecode(oneClick.requests.singleWhere((r) => r.url.path == '/v0/quote').body) as Map;
      expect(quote['swapType'], 'EXACT_OUTPUT');
      expect(quote['originAsset'], _listedQtc['assetId']);
      expect(quote['amount'], '20000000');
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      expect(find.text('202.02 QTC'), findsOneWidget);
      expect(find.text(l10n.swapReviewUnusedRefunded('2.02 QTC', '1')), findsOneWidget);
    });

    testWidgets('tapping the paying side again types there, starting from its estimate', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one);
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await swapOut(tester);
      await tester.tap(find.text('0').last);
      await tester.pump();
      await tester.enterText(find.byType(TextField), '20');
      await tester.pump();

      await tester.tap(find.text('200'));
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.controller!.text, '200');
      expect(field.controller!.selection, const TextSelection(baseOffset: 0, extentOffset: 3));
      expect(find.text('20'), findsOneWidget);
    });
  });

  group('custom slippage', () {
    testWidgets('slider spans the full custom range and cancelling leaves the form unchanged', (tester) async {
      phoneView(tester);
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await tester.tap(find.text(l10n.swapSlippageTitle));
      await settle(tester);
      final slider = find.byType(Slider);
      await tester.drag(slider, const Offset(400, 0));
      await settle(tester);
      expect(find.text('99%'), findsOneWidget);
      await tester.dragFrom(tester.getCenter(slider), const Offset(-400, 0));
      await settle(tester);
      expect(find.text('0.01%'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.close));
      await settle(tester);
      expect(find.text('1%'), findsOneWidget);
    });

    testWidgets('sliding on and off an option keeps the sheet its height', (tester) async {
      phoneView(tester);
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      await tester.tap(find.text(l10n.swapSlippageTitle));
      await settle(tester);
      final sheet = find.byType(BottomSheetContainer);
      final height = tester.getSize(sheet).height;
      for (final bps in [150, 200, 300]) {
        tester.widget<Slider>(find.byType(Slider)).onChanged!(math.log(bps) / math.log(swapSlippageMaxBps));
        await tester.pump();
        expect(tester.getSize(sheet).height, height, reason: 'at $bps bps');
      }
    });

    testWidgets('takes any tolerance up to 99% and quotes with it', (tester) async {
      phoneView(tester);
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);

      await tester.tap(find.text(l10n.swapSlippageTitle));
      await settle(tester);
      expect(tester.getSize(find.text(l10n.swapSlippageCustom)).height, tester.getSize(find.text('1%').last).height);
      await tester.tap(find.text(l10n.swapSlippageCustom));
      await settle(tester);
      final field = find.descendant(of: find.byType(BottomSheetContainer), matching: find.byType(TextField));

      await tester.enterText(field, '99.5');
      await tester.pump();
      expect(find.text(l10n.swapSlippageCustomMax('99')), findsOneWidget);
      expect(button(tester, l10n.commonSave).isDisabled, isTrue);

      await tester.enterText(field, '7.5');
      await tester.pump();
      expect(find.text(l10n.swapSlippageCustomMax('99')), findsNothing);
      await tester.tap(find.text(l10n.commonSave));
      await settle(tester);
      expect(find.text(l10n.commonPercent('7.5')), findsOneWidget);

      await tester.tap(find.text(l10n.swapSlippageTitle));
      await settle(tester);
      expect(tester.widget<TextField>(field).controller!.text, '7.5');
      await tester.tap(find.byIcon(Icons.close));
      await settle(tester);

      await swapOut(tester);
      await tester.enterText(find.byType(TextField), '10');
      await tester.pump();
      await tester.tap(find.text(l10n.swapAddRecipientAddress));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);
      final quote = oneClick.requests.singleWhere((r) => r.url.path == '/v0/quote');
      expect((jsonDecode(quote.body) as Map)['slippageTolerance'], 750);
    });

    testWidgets('under 0.5% is warned about as often refunded, in the picker and then on the form', (tester) async {
      phoneView(tester);
      final warning = find.widgetWithText(QuantusBanner, l10n.swapLowSlippageWarning('0.5'));
      final oneClick = _OneClick(dryOut: BigInt.from(24860000));
      await tester.pumpApp(SwapScreen(account: account), overrides: overrides(oneClick.service()));
      await settle(tester);
      expect(warning, findsNothing);

      await tester.tap(find.text(l10n.swapSlippageTitle));
      await settle(tester);
      await tester.tap(find.text(l10n.swapSlippageCustom));
      await settle(tester);
      final field = find.descendant(of: find.byType(BottomSheetContainer), matching: find.byType(TextField));
      await tester.enterText(field, '0.5');
      await tester.pump();
      expect(warning, findsNothing);

      await tester.enterText(field, '0.1');
      await tester.pump();
      expect(warning, findsOneWidget);
      await tester.tap(find.text(l10n.commonSave));
      await settle(tester);
      expect(find.byType(BottomSheetContainer), findsNothing);
      expect(warning, findsOneWidget);
    });
  });

  Widget reviewScreen(SwapQuote quote) => ReviewSwapScreen(key: UniqueKey(), account: account, quote: quote);

  group('ReviewSwapScreen', () {
    testWidgets('a swap out sends the QTC to the live deposit address and follows the swap', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final submission = FakeTransactionSubmissionService();
      final settings = FakeSettingsService(activeAccount: RegularAccount(account));
      final senoti = FakeSenoti();
      mockTelemetryUser(_telemetryUser);
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(oneClick.service(), submission: submission, settings: settings),
        walletCore: testWalletCoreOverrides(senoti: senoti.client),
      );
      await settle(tester);

      expect(find.text(l10n.swapReviewRecipient.toUpperCase()), findsOneWidget);
      expect(find.text(l10n.swapReviewDepositFee.toUpperCase()), findsOneWidget);
      expect(find.text('0.02 QTC'), findsOneWidget);
      expect(find.text('24.6114 USDC'), findsOneWidget);

      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);

      expect(submission.transfers, [(_deposit, outQuote.amountIn, _unit ~/ BigInt.from(50))]);
      final submit = oneClick.requests.singleWhere((r) => r.url.path == '/v0/deposit/submit');
      expect(jsonDecode(submit.body), {'txHash': '0xtxhash', 'depositAddress': _deposit});
      expect(find.text(l10n.swapInProgressTitle), findsOneWidget);
      expect(find.text(l10n.swapStepSent('QTC')), findsOneWidget);

      final swap = containerOf(tester).read(activeSwapsProvider).single;
      expect(swap.depositTxHash, '0xtxhash');
      expect(swap.depositByHand, isFalse);
      expect(swap.order.depositAddress, _deposit);
      final kept = settings.activeSwaps.single;
      expect(kept.order.depositAddress, _deposit);
      expect(kept.depositFee, _unit ~/ BigInt.from(50));
      expect(signals('swap_started').single['additionalPayload'], {
        'from': 'QTC',
        'from_network': 'QTC',
        'to': 'USDC',
        'to_network': 'ETH',
        'rate': '0.099639',
        'size_usd': '<100',
      });
      expect(senoti.swapOutcomes, [
        {
          'deposit_address': _deposit,
          'deposit_memo': null,
          'app': 'mobile',
          'client_user': _telemetryUser,
          'test_mode': mobileTelemetryTestMode,
          ...signals('swap_started').single['additionalPayload']! as Map<Object?, Object?>,
        },
      ]);
    });

    testWidgets('a swap confirmed through the debug harness sends no telemetry', (tester) async {
      final harness = SwapHarnessService();
      final quote = SwapHarnessService.quoteFor(
        from: SwapHarnessService.usdc,
        to: SwapHarnessService.qtc,
        amount: BigInt.from(25000000),
        refundAddress: SwapHarnessService.externalAddress,
        recipient: account.accountId,
        deadline: clock.now().add(SwapService.depositWindow),
      );
      final senoti = FakeSenoti();
      mockTelemetryUser(_telemetryUser);
      await tester.pumpApp(
        reviewScreen(quote),
        overrides: [...overrides(harness), swapHarnessServiceProvider.overrideWith((ref) => harness)],
        walletCore: testWalletCoreOverrides(senoti: senoti.client),
      );
      await settle(tester);

      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);

      expect(find.byType(SwapProgressScreen), findsOneWidget);
      expect(signals('swap_started'), isEmpty);
      expect(senoti.requests, isEmpty);
    });

    testWidgets('a simulated progress row sends no telemetry', (tester) async {
      final container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(FakeSettingsService(activeAccount: RegularAccount(account))),
        ],
      );
      addTearDown(container.dispose);
      final swap = ActiveSwap(
        order: SwapOrder(quote: liveQuote, status: SwapStatus.processing),
        accountId: account.accountId,
        accountName: account.name,
        startedAt: clock.now(),
        depositByHand: false,
        simulated: true,
      );

      expect(container.read(activeSwapsProvider.notifier).start(swap), isTrue);
      expect(signals('swap_started'), isEmpty);
    });

    /// Open the review sheet so a test can dismiss it during a deposit.
    Future<ProviderContainer> openReview(
      WidgetTester tester,
      List<Override> overrides, {
      List<Override>? walletCore,
    }) async {
      await tester.pumpApp(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => reviewScreen(outQuote))),
            child: const Text('open'),
          ),
        ),
        overrides: overrides,
        walletCore: walletCore,
      );
      await tester.tap(find.text('open'));
      await settle(tester);
      return ProviderScope.containerOf(tester.element(find.byType(ReviewSwapScreen)));
    }

    Future<void> confirmAndLeave(WidgetTester tester) async {
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      await tester.binding.handlePopRoute();
      await settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(ReviewSwapScreen), findsNothing);
    }

    testWidgets('a deposit still in flight when the review is left is followed once it is out', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final submission = FakeTransactionSubmissionService()..holdTransfer = Completer<void>();
      final settings = FakeSettingsService(activeAccount: RegularAccount(account));
      final container = await openReview(
        tester,
        overrides(oneClick.service(), submission: submission, settings: settings),
      );
      await confirmAndLeave(tester);

      submission.holdTransfer!.complete();
      await settle(tester);
      expect(submission.transfers.single.$1, _deposit);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), hasLength(1));
      expect(container.read(activeSwapsProvider).single.depositTxHash, '0xtxhash');
      expect(settings.activeSwaps.single.depositTxHash, '0xtxhash');
    });

    testWidgets('a review left before the approval is given sends nothing and follows no swap', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final submission = FakeTransactionSubmissionService();
      final settings = FakeSettingsService(activeAccount: RegularAccount(account));
      final asked = Completer<void>();
      final container = await openReview(
        tester,
        overrides(oneClick.service(), submission: submission, settings: settings),
        walletCore: testWalletCoreOverrides(userApproval: _Approval(ApprovalResult.approved, hold: asked)),
      );
      await confirmAndLeave(tester);
      expect(oneClick.liveQuotes, hasLength(1));

      asked.complete();
      await settle(tester);

      expect(submission.transfers, isEmpty);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), isEmpty);
      expect(container.read(activeSwapsProvider), isEmpty);
      expect(settings.activeSwaps, isEmpty);
      expect(find.byType(SwapProgressScreen), findsNothing);
    });

    testWidgets('a deposit that lands after a logout is not followed; after another swap started, it is', (
      tester,
    ) async {
      final other = activeSwap(
        SwapOrder(
          quote: _quote(
            from: _qtc,
            to: _usdc,
            amountIn: liveQuote.amountIn,
            amountOut: liveQuote.amountOut,
            refund: account.accountId,
            recipient: _external,
            depositAddress: 'qzother',
          ),
          status: SwapStatus.processing,
        ),
      );
      final movedOn = <(String, Future<void> Function(ActiveSwapsNotifier), List<String>)>[
        ('logged out', (swaps) => swaps.clearAll(), []),
        ('started another', (swaps) async => swaps.start(other), ['qzother', _deposit]),
      ];
      for (final (name, moveOn, kept) in movedOn) {
        final oneClick = _OneClick(dryOut: outQuote.amountOut);
        final submission = FakeTransactionSubmissionService()..holdTransfer = Completer<void>();
        final settings = FakeSettingsService(activeAccount: RegularAccount(account));
        final container = await openReview(
          tester,
          overrides(oneClick.service(), submission: submission, settings: settings),
        );
        await confirmAndLeave(tester);
        telemetry.clear();
        await moveOn(container.read(activeSwapsProvider.notifier));

        submission.holdTransfer!.complete();
        await settle(tester);
        expect(submission.transfers.single.$1, _deposit, reason: name);
        expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), hasLength(1), reason: name);
        expect(container.read(activeSwapsProvider).map((s) => s.id), kept, reason: name);
        expect(settings.activeSwaps.map((s) => s.id), kept, reason: name);
        expect(find.byType(SwapProgressScreen), findsNothing, reason: name);
        expect(signals('swap_started'), hasLength(kept.length), reason: name);
      }
    });

    /// Settings with [count] swaps out of QTC running, as a restart finds them.
    FakeSettingsService settingsRunning(int count) => FakeSettingsService(
      activeAccount: RegularAccount(account),
      activeSwaps: [
        for (var i = 0; i < count; i++)
          activeSwap(
            SwapOrder(
              quote: _quote(
                from: _qtc,
                to: _usdc,
                amountIn: liveQuote.amountIn,
                amountOut: liveQuote.amountOut,
                refund: account.accountId,
                recipient: _external,
                depositAddress: 'qzrunning$i',
              ),
              status: SwapStatus.processing,
            ),
          ),
      ],
    );

    Future<void> confirmRefused(WidgetTester tester, _OneClick oneClick) async {
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      expect(find.text(l10n.swapTooManyFollowed(ActiveSwapsNotifier.maxFollowed)), findsOneWidget);
      expect(find.byType(SwapProgressScreen), findsNothing);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), isEmpty);
    }

    testWidgets('the review refuses another swap while as many as can be followed are running', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(oneClick.service(), settings: settingsRunning(ActiveSwapsNotifier.maxFollowed)),
      );
      await settle(tester);
      await confirmRefused(tester, oneClick);
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a confirmation whose deposit is in flight holds the last slot against another review', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final submission = FakeTransactionSubmissionService()..holdTransfer = Completer<void>();
      final settings = settingsRunning(ActiveSwapsNotifier.maxFollowed - 1);
      final container = await openReview(
        tester,
        overrides(oneClick.service(), submission: submission, settings: settings),
      );
      await confirmAndLeave(tester);

      await tester.tap(find.text('open'));
      await settle(tester);
      await confirmRefused(tester, oneClick);

      submission.holdTransfer!.complete();
      await settle(tester);
      expect(submission.transfers, hasLength(1));
      expect(container.read(activeSwapsProvider), hasLength(ActiveSwapsNotifier.maxFollowed));
      expect(settings.activeSwaps, hasLength(ActiveSwapsNotifier.maxFollowed));
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a confirmation left before its live quote answers gives the slot back', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut)..holdLive = Completer<void>();
      final submission = FakeTransactionSubmissionService();
      final settings = settingsRunning(ActiveSwapsNotifier.maxFollowed - 1);
      final container = await openReview(
        tester,
        overrides(oneClick.service(), submission: submission, settings: settings),
      );
      await confirmAndLeave(tester);
      oneClick.holdLive!.complete();
      oneClick.holdLive = null;
      await settle(tester);
      expect(submission.transfers, isEmpty);

      await tester.tap(find.text('open'));
      await settle(tester);
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      expect(find.byType(SwapProgressScreen), findsOneWidget);
      expect(submission.transfers, hasLength(1));
      expect(container.read(activeSwapsProvider), hasLength(ActiveSwapsNotifier.maxFollowed));
      await tester.pump(const Duration(seconds: 11));
    });

    testWidgets('a worse live quote replaces the terms and needs a second confirm', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut, liveOut: BigInt.from(20000000));
      final submission = FakeTransactionSubmissionService();
      await tester.pumpApp(reviewScreen(outQuote), overrides: overrides(oneClick.service(), submission: submission));
      await settle(tester);

      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);

      expect(submission.transfers, isEmpty);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      expect(find.text('19.8 USDC'), findsOneWidget);

      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);

      expect(submission.transfers.single.$1, _deposit);
      expect(oneClick.liveQuotes, hasLength(1));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a review open across the asset id change neither reuses its live order nor sends', (tester) async {
      final before = _OneClick(dryOut: outQuote.amountOut, liveOut: BigInt.from(20000000));
      final after = _OneClick(
        dryOut: outQuote.amountOut,
        listed: [
          {..._listedQtc, 'assetId': 'nep141:quantus.omft.near'},
        ],
      );
      final services = StateProvider<SwapService>((_) => before.service());
      final submission = FakeTransactionSubmissionService();
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(before.service(), submission: submission, services: services),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      expect(find.text('19.8 USDC'), findsOneWidget);
      expect(before.liveQuotes, hasLength(1));

      ProviderScope.containerOf(tester.element(find.byType(ReviewSwapScreen))).read(services.notifier).state = after
          .service();
      await settle(tester);
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);

      expect(submission.transfers, isEmpty);
      expect(after.liveQuotes, isEmpty);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a live quote still pending when the asset id changes is discarded and nothing is sent', (
      tester,
    ) async {
      final before = _OneClick(dryOut: outQuote.amountOut)..holdLive = Completer<void>();
      final after = _OneClick(
        dryOut: outQuote.amountOut,
        listed: [
          {..._listedQtc, 'assetId': 'nep141:quantus.omft.near'},
        ],
      );
      final services = StateProvider<SwapService>((_) => before.service());
      final submission = FakeTransactionSubmissionService();
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(before.service(), submission: submission, services: services),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      expect(before.liveQuotes, hasLength(1));

      ProviderScope.containerOf(tester.element(find.byType(ReviewSwapScreen))).read(services.notifier).state = after
          .service();
      await settle(tester);
      before.holdLive!.complete();
      await settle(tester);

      expect(submission.transfers, isEmpty);
      expect(after.liveQuotes, isEmpty);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });

    group('what stops a confirmation is said', () {
      testWidgets('a worse live quote: the price moved', (tester) async {
        final toasts = _recordToasts();
        final oneClick = _OneClick(dryOut: outQuote.amountOut, liveOut: BigInt.from(20000000));
        final submission = FakeTransactionSubmissionService();
        await tester.pumpApp(reviewScreen(outQuote), overrides: overrides(oneClick.service(), submission: submission));
        await settle(tester);

        await tester.tap(find.text(l10n.swapReviewConfirm));
        await settle(tester);

        expect(toasts, [l10n.swapReviewPriceMoved]);
        expect(submission.transfers, isEmpty);
        ToastController.instance.dismiss();
      });

      testWidgets("a listing that changed while the live quote was out: the swap's terms changed", (tester) async {
        final toasts = _recordToasts();
        final before = _OneClick(dryOut: outQuote.amountOut)..holdLive = Completer<void>();
        final after = _OneClick(
          dryOut: outQuote.amountOut,
          listed: [
            {..._listedQtc, 'assetId': 'nep141:quantus.omft.near'},
          ],
        );
        final services = StateProvider<SwapService>((_) => before.service());
        final submission = FakeTransactionSubmissionService();
        await tester.pumpApp(
          reviewScreen(outQuote),
          overrides: overrides(before.service(), submission: submission, services: services),
        );
        await settle(tester);
        await tester.tap(find.text(l10n.swapReviewConfirm));
        await settle(tester);

        ProviderScope.containerOf(tester.element(find.byType(ReviewSwapScreen))).read(services.notifier).state = after
            .service();
        await settle(tester);
        before.holdLive!.complete();
        await settle(tester);

        expect(toasts, [l10n.swapReviewListingChanged]);
        expect(submission.transfers, isEmpty);
        ToastController.instance.dismiss();
        await tester.pump(const Duration(seconds: 10));
      });

      testWidgets('an approval that is not given: approval is required', (tester) async {
        final toasts = _recordToasts();
        final oneClick = _OneClick(dryOut: outQuote.amountOut);
        final submission = FakeTransactionSubmissionService();
        await tester.pumpApp(
          reviewScreen(outQuote),
          overrides: overrides(oneClick.service(), submission: submission),
          walletCore: testWalletCoreOverrides(userApproval: _Approval(ApprovalResult.declined)),
        );
        await settle(tester);

        await tester.tap(find.text(l10n.swapReviewConfirm));
        await settle(tester);

        expect(toasts, [l10n.sendReviewAuthRequired]);
        expect(submission.transfers, isEmpty);
        expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), isEmpty);
        expect(find.byType(ReviewSwapScreen), findsOneWidget);
        expect(
          ProviderScope.containerOf(tester.element(find.byType(ReviewSwapScreen))).read(activeSwapsProvider),
          isEmpty,
        );
        ToastController.instance.dismiss();
      });

      testWidgets('a deposit the chain refuses: the transaction could not be submitted', (tester) async {
        final toasts = _recordToasts();
        final oneClick = _OneClick(dryOut: outQuote.amountOut);
        await tester.pumpApp(
          reviewScreen(outQuote),
          overrides: overrides(oneClick.service(), submission: _RefusingSubmission()),
        );
        await settle(tester);

        await tester.tap(find.text(l10n.swapReviewConfirm));
        await settle(tester);

        expect(toasts, [l10n.sendReviewSubmitFailed]);
        expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), isEmpty);
        expect(find.byType(ReviewSwapScreen), findsOneWidget);
        expect(
          ProviderScope.containerOf(tester.element(find.byType(ReviewSwapScreen))).read(activeSwapsProvider),
          isEmpty,
        );
        ToastController.instance.dismiss();
      });
    });

    testWidgets('a network fee that cannot be had says so and blocks the swap until a retry has it', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      var chainDown = true;
      var asked = 0;
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(
          oneClick.service(),
          depositFee: () async {
            asked++;
            // A failure a provider would retry on its own, were it let to.
            if (chainDown) throw TimeoutException('the chain did not answer');
            return _unit ~/ BigInt.from(50);
          },
        ),
      );
      await settle(tester);
      expect(asked, 1);

      expect(find.text(l10n.swapReviewFeeUnavailable), findsOneWidget);
      expect(find.text(l10n.swapReviewFeeFailed), findsOneWidget);
      expect(button(tester, l10n.swapReviewConfirm).isDisabled, isTrue);

      chainDown = false;
      // The rows scroll under the buttons at the foot.
      await tester.ensureVisible(find.text(l10n.commonRetry));
      await tester.pump();
      await tester.tap(find.text(l10n.commonRetry));
      await settle(tester);

      expect(asked, 2);
      expect(find.text('0.02 QTC'), findsOneWidget);
      expect(find.text(l10n.swapReviewFeeFailed), findsNothing);
      expect(button(tester, l10n.swapReviewConfirm).isDisabled, isFalse);
    });

    testWidgets('shows every digit of the amount that will be sent', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final quote = _quote(
        from: _qtc,
        to: _usdc,
        amountIn: _unit + BigInt.from(90000000),
        amountOut: outQuote.amountOut,
        refund: account.accountId,
        recipient: _external,
      );
      await tester.pumpApp(reviewScreen(quote), overrides: overrides(oneClick.service()));
      await settle(tester);

      expect(find.text('1.00009 QTC'), findsOneWidget);
    });

    testWidgets('spells out the fees inside a quote and the rate before them, either way', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final feeLabels = [l10n.swapReviewSwapFee, l10n.swapReviewWithdrawalFee, l10n.swapReviewRefundFee];
      Future<void> review(SwapQuote quote) async {
        await tester.pumpApp(reviewScreen(quote), overrides: overrides(oneClick.service()));
        await settle(tester);
      }

      await review(outQuote);
      expect(find.text(l10n.swapRateLabel('QTC', '0.0994', 'USDC')), findsOneWidget);
      for (final label in feeLabels) {
        expect(find.text(label.toUpperCase()), findsNothing);
      }

      await review(
        _quote(
          from: _qtc,
          to: _usdc,
          amountIn: _unit ~/ BigInt.from(10),
          amountOut: BigInt.from(6663915),
          refund: account.accountId,
          recipient: _external,
          withdrawFee: BigInt.from(300000),
          refundFee: BigInt.from(2000000000),
          feeBps: 40,
        ),
      );
      expect(find.text(l10n.swapRateLabel('QTC', '69.9188', 'USDC')), findsOneWidget);
      for (final label in feeLabels) {
        expect(find.text(label.toUpperCase()), findsOneWidget);
      }
      expect(find.text('0.0004 QTC'), findsOneWidget);
      expect(find.text('0.3 USDC'), findsOneWidget);
      expect(find.text('0.002 QTC'), findsOneWidget);

      await review(
        _quote(
          from: _usdc,
          to: _qtc,
          amountIn: BigInt.from(10000000),
          amountOut: BigInt.from(138883941091),
          refund: _external,
          recipient: account.accountId,
          withdrawFee: BigInt.from(2000000000),
          refundFee: BigInt.from(300000),
          feeBps: 40,
        ),
      );
      expect(find.text(l10n.swapRateLabel('QTC', '70.6964', 'USDC')), findsOneWidget);
      expect(find.text('0.04 USDC'), findsOneWidget);
      expect(find.text('0.002 QTC'), findsOneWidget);
      expect(find.text('0.3 USDC'), findsOneWidget);
    });

    testWidgets('separates the total and tolerance and warns for a large shortfall or a low tolerance', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      await tester.pumpApp(reviewScreen(outQuote), overrides: overrides(oneClick.service()));
      await settle(tester);
      expect(find.text(l10n.swapReviewTotal.toUpperCase()), findsOneWidget);
      expect(find.text('250.02 QTC'), findsOneWidget);
      expect(find.text(l10n.swapReviewTolerance(r'$0.25', '1')), findsOneWidget);
      expect(find.text('-0.56%'), findsNothing);
      expect(find.byType(QuantusBanner), findsNothing);

      final risky = _quote(
        from: _qtc,
        to: _usdc,
        amountIn: _unit * BigInt.from(250),
        amountOut: BigInt.from(23000000),
        refund: account.accountId,
        recipient: _external,
        amountOutUsd: 23,
        slippageBps: 10,
      );
      await tester.pumpApp(reviewScreen(risky), overrides: overrides(oneClick.service()));
      await settle(tester);
      expect(find.text('8%'), findsOneWidget);
      expect(find.text(l10n.swapReviewHighImpact), findsOneWidget);
      expect(find.text(l10n.swapReviewHighImpactBody), findsOneWidget);
      expect(find.widgetWithText(QuantusBanner, l10n.swapLowSlippageWarning('0.5')), findsOneWidget);
      expect(button(tester, l10n.swapReviewAnyway).isDisabled, isTrue);
    });

    final highImpact = _quote(
      from: _qtc,
      to: _usdc,
      amountIn: _unit * BigInt.from(250),
      amountOut: BigInt.from(23000000),
      refund: account.accountId,
      recipient: _external,
      amountOutUsd: 23,
    );

    Future<void> tapVisible(WidgetTester tester, String label) async {
      final target = find.text(label);
      await tester.ensureVisible(target);
      await settle(tester);
      await tester.tap(target);
      await settle(tester);
    }

    testWidgets('adjusting refreshes the quote, waits for the minimum and can be undone', (tester) async {
      phoneView(tester);
      final oneClick = _OneClick(dryOut: highImpact.amountOut)
        ..amountOutUsd = '23'
        ..holdQuote = Completer<void>();
      await tester.pumpApp(reviewScreen(highImpact), overrides: overrides(oneClick.service()));
      await settle(tester);
      await tapVisible(tester, l10n.swapReviewAdjust);
      expect(find.byType(Slider), findsOneWidget);
      await tapVisible(tester, '2%');
      await tapVisible(tester, l10n.commonSave);
      expect(button(tester, l10n.swapReviewAnyway).isDisabled, isTrue);
      expect(find.text('22.77 USDC'), findsOneWidget);
      oneClick.holdQuote!.complete();
      await settle(tester);
      expect(find.text('22.54 USDC'), findsOneWidget);
      expect(find.text(l10n.swapReviewChanged('2', '22.54 USDC')), findsOneWidget);
      expect(find.text(l10n.swapReviewHighImpact), findsOneWidget);
      expect(button(tester, l10n.swapReviewAnyway).isDisabled, isTrue);
      await tapVisible(tester, l10n.swapReviewUndo);
      expect(find.text('22.77 USDC'), findsOneWidget);
      expect(button(tester, l10n.swapReviewAnyway).isDisabled, isTrue);
      final requests = oneClick.requests.where((r) => r.url.path == '/v0/quote').map((r) => jsonDecode(r.body) as Map);
      expect(requests.map((r) => r['slippageTolerance']), [200, 100]);
      expect(requests.every((r) => r['dry'] == true && r['amount'] == highImpact.amountIn.toString()), isTrue);
    });

    testWidgets('adjusting an exact output keeps the requested payout and the external recipient', (tester) async {
      phoneView(tester);
      final oneClick = _OneClick(dryOut: _unit * BigInt.from(250))..amountOutUsd = '22';
      final service = oneClick.service();
      final quote = await service.getQuote(
        from: _qtc,
        to: _usdc,
        amount: BigInt.from(22000000),
        swapType: SwapType.exactOutput,
        refundAddress: account.accountId,
        recipient: _external,
      );
      await tester.pumpApp(reviewScreen(quote), overrides: overrides(service));
      await settle(tester);
      await tapVisible(tester, l10n.swapReviewAdjust);
      await tapVisible(tester, '2%');
      await tapVisible(tester, l10n.commonSave);
      final latest = jsonDecode(oneClick.requests.lastWhere((r) => r.url.path == '/v0/quote').body) as Map;
      expect(latest['swapType'], 'EXACT_OUTPUT');
      expect(latest['amount'], '22000000');
      expect(latest['slippageTolerance'], 200);
      expect(latest['recipient'], _external);
      expect(latest['refundTo'], account.accountId);
      final changed = find.widgetWithText(QuantusBanner, l10n.swapReviewChangedInput('2', '250 QTC'));
      final note = find.text(l10n.swapReviewUnusedRefunded('5 QTC', '2'));
      expect(changed, findsOneWidget);
      expect(tester.getTopLeft(note).dy - tester.getBottomLeft(changed).dy, 16);
      expect(oneClick.liveQuotes, isEmpty);
    });

    testWidgets('a new tolerance replaces the pending live order and requires a fresh confirmation', (tester) async {
      phoneView(tester);
      final submission = FakeTransactionSubmissionService();
      final oneClick = _OneClick(dryOut: highImpact.amountOut)..amountOutUsd = '23';
      await tester.pumpApp(reviewScreen(outQuote), overrides: overrides(oneClick.service(), submission: submission));
      await settle(tester);
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      expect(submission.transfers, isEmpty);
      expect(oneClick.liveQuotes, hasLength(1));
      await tester.pump(const Duration(seconds: 11));
      await settle(tester);
      await tapVisible(tester, l10n.swapReviewAdjust);
      expect(find.text(l10n.swapSlippageRecommended('1')), findsOneWidget);
      await tapVisible(tester, l10n.swapSlippageCustom);
      await tester.enterText(find.byType(TextField), '6.25');
      await tester.pump();
      await tapVisible(tester, l10n.commonSave);
      expect(find.text('6.25%'), findsOneWidget);
      expect(submission.transfers, isEmpty);
      expect(find.text(l10n.swapReviewHighImpact), findsOneWidget);
      expect(button(tester, l10n.swapReviewAnyway).isDisabled, isTrue);
      await tapVisible(tester, l10n.swapReviewAcknowledge);
      await tester.tap(find.text(l10n.swapReviewAnyway));
      await settle(tester);
      expect(oneClick.liveQuotes.map((request) => (jsonDecode(request.body) as Map)['slippageTolerance']), [100, 625]);
      expect(submission.transfers, hasLength(1));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('a failed refresh keeps the original terms and allows proceeding without adjustment', (tester) async {
      phoneView(tester);
      final submission = FakeTransactionSubmissionService();
      final oneClick = _OneClick(dryOut: highImpact.amountOut)
        ..amountOutUsd = '23'
        ..quoteError = 'No quote';
      await tester.pumpApp(reviewScreen(highImpact), overrides: overrides(oneClick.service(), submission: submission));
      await settle(tester);
      await tapVisible(tester, l10n.swapReviewAdjust);
      await tapVisible(tester, '0.5%');
      await tapVisible(tester, l10n.commonSave);
      expect(find.text(l10n.swapQuoteError('No quote')), findsOneWidget);
      expect(find.text('22.77 USDC'), findsOneWidget);
      expect(oneClick.liveQuotes, isEmpty);
      oneClick.quoteError = null;
      await tapVisible(tester, l10n.swapReviewAcknowledge);
      await tester.tap(find.text(l10n.swapReviewAnyway));
      await settle(tester);
      expect((jsonDecode(oneClick.liveQuotes.single.body) as Map)['slippageTolerance'], 100);
      expect(submission.transfers, hasLength(1));
      await tester.pump(const Duration(seconds: 3));
    });

    testWidgets('blocks a swap out the balance cannot cover with its fee', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(oneClick.service(), balance: outQuote.amountIn),
      );
      await settle(tester);

      expect(find.text(l10n.swapReviewInsufficient('QTC')), findsOneWidget);
      expect(button(tester, l10n.swapReviewConfirm).isDisabled, isTrue);
    });

    testWidgets('while approval is asked, a balance that really drops is said: the review says the balance is short', (
      tester,
    ) async {
      final toasts = _recordToasts();
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final submission = FakeTransactionSubmissionService();
      final spendable = StateProvider<BigInt>((ref) => _unit * BigInt.from(1000));
      final asked = Completer<void>();
      final container = await openReview(
        tester,
        overrides(oneClick.service(), spendable: spendable, submission: submission),
        walletCore: testWalletCoreOverrides(userApproval: _Approval(ApprovalResult.declined, hold: asked)),
      );

      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      expect(find.byWidgetPredicate((w) => w is QuantusButton && w.isLoading), findsOneWidget);
      expect(find.text(l10n.swapReviewInsufficient('QTC')), findsNothing);

      // A send from elsewhere, not this swap's deposit, leaves the account
      // less than the swap and its fee.
      container.read(spendable.notifier).state = outQuote.amountIn;
      await tester.pump();

      expect(find.text(l10n.swapReviewInsufficient('QTC')), findsOneWidget);

      asked.complete();
      await settle(tester);

      expect(toasts, [l10n.sendReviewAuthRequired]);
      expect(submission.transfers, isEmpty);
      expect(find.text(l10n.swapReviewInsufficient('QTC')), findsOneWidget);
      expect(button(tester, l10n.swapReviewConfirm).isDisabled, isTrue);
    });

    testWidgets('a swap of the whole spendable balance: while the deposit goes out, and while the progress screen '
        'slides in, the review does not say the balance is short', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      // Exactly what MAX would swap: the amount, its fee and the chain's minimum.
      final spendable = StateProvider<BigInt>(
        (ref) => outQuote.amountIn + _unit ~/ BigInt.from(50) + balances.Constants().existentialDeposit,
      );
      late final ProviderContainer container;
      final submission = _HoldingBackSubmission(
        holdBack: (amount, fee) => container.read(spendable.notifier).state -= amount + fee,
      )..holdTransfer = Completer<void>();
      // Over a page, as in the app: the review is removed once its swap is
      // followed, and is drawn until the progress screen has come in.
      container = await openReview(tester, overrides(oneClick.service(), spendable: spendable, submission: submission));
      final short = find.text(l10n.swapReviewInsufficient('QTC'), skipOffstage: false);
      expect(short, findsNothing);

      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);

      expect(find.byWidgetPredicate((w) => w is QuantusButton && w.isLoading), findsOneWidget);
      expect(short, findsNothing);

      // It went out, and stays held back until it is found in a block.
      submission.holdTransfer!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.byType(SwapProgressScreen), findsOneWidget);
      expect(
        find.byType(ReviewSwapScreen, skipOffstage: false),
        findsOneWidget,
        reason: 'the review is still drawn under the progress screen coming in',
      );
      expect(short, findsNothing);

      await settle(tester);

      expect(find.byType(ReviewSwapScreen, skipOffstage: false), findsNothing);
      expect(find.text(l10n.swapInProgressTitle), findsOneWidget);
      expect(submission.transfers.single.$2, outQuote.amountIn);
    });
  });

  group('geo gate', () {
    testWidgets('where NEAR Intents is not allowed the swap screen says swap is disabled', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one);
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(oneClick.service(), config: _SwapConfig(allowed: false)),
      );
      await settle(tester);

      expect(find.text(l10n.swapDisabledTitle), findsOneWidget);
      expect(find.text('FROM'), findsNothing);
      expect(find.text(l10n.commonTryAgain), findsNothing);
    });

    testWidgets('a verdict revoked while the form is open takes the form away', (tester) async {
      final config = _SwapConfig();
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(_OneClick(dryOut: BigInt.one).service(), config: config),
      );
      await settle(tester);
      expect(find.text('FROM'), findsOneWidget);

      config.revokeGeo();
      await tester.pump();

      expect(find.text(l10n.swapDisabledTitle), findsOneWidget);
      expect(find.text('FROM'), findsNothing);
    });

    testWidgets('a confirmation awaiting its live quote stops when the location allowance is revoked', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut)..holdLive = Completer<void>();
      final config = _SwapConfig();
      final submission = FakeTransactionSubmissionService();
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(oneClick.service(), submission: submission, config: config),
      );
      await settle(tester);
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);
      expect(oneClick.liveQuotes, hasLength(1));

      config.revokeGeo();
      await tester.pump();
      oneClick.holdLive!.complete();
      await settle(tester);

      expect(submission.transfers, isEmpty);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), isEmpty);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      expect(button(tester, l10n.swapReviewConfirm).isDisabled, isTrue);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('a location found blocked by the refresh after authentication sends nothing', (tester) async {
      final oneClick = _OneClick(dryOut: outQuote.amountOut);
      final config = _SwapConfig();
      final submission = FakeTransactionSubmissionService();
      await tester.pumpApp(
        reviewScreen(outQuote),
        overrides: overrides(oneClick.service(), submission: submission, config: config),
      );
      await settle(tester);
      expect(button(tester, l10n.swapReviewConfirm).isDisabled, isFalse);

      config.denyNextRefresh();
      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);

      expect(oneClick.liveQuotes, hasLength(1));
      expect(submission.transfers, isEmpty);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), isEmpty);
      expect(find.byType(ReviewSwapScreen), findsOneWidget);
      expect(button(tester, l10n.swapReviewConfirm).isDisabled, isTrue);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets(
      'where NEAR Intents is not allowed a review cannot be confirmed and a failed swap cannot start another',
      (tester) async {
        await tester.pumpApp(
          reviewScreen(outQuote),
          overrides: overrides(_OneClick(dryOut: outQuote.amountOut).service(), config: _SwapConfig(allowed: false)),
        );
        await settle(tester);
        expect(button(tester, l10n.swapReviewConfirm).isDisabled, isTrue);
        expect(find.text(l10n.swapDisabledTitle), findsOneWidget);

        await tester.pumpApp(
          SwapProgressScreen(swapId: _deposit, account: account),
          overrides: overrides(
            _OneClick(dryOut: BigInt.one).service(),
            config: _SwapConfig(allowed: false),
            settings: settingsWith(activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.refunded))),
          ),
        );
        await settle(tester);
        expect(find.text('REFUNDED'), findsOneWidget);
        expect(button(tester, l10n.swapStartNew).isDisabled, isTrue);

        final container = containerOf(tester);
        await tester.tap(find.byType(AppBackButton));
        await settle(tester);
        expect(container.read(activeSwapsProvider), isEmpty);
      },
    );
  });

  group('preflight', () {
    Future<Map<String, dynamic>> quoteWith(WidgetTester tester, _OneClick oneClick, String cta) async {
      await tester.enterText(find.byType(TextField), '1');
      await tester.pump();
      await tester.tap(find.text(cta));
      await settle(tester);
      await tester.enterText(find.byType(TextField).last, _external);
      await tester.pump();
      await tester.tap(find.text(l10n.swapContinue));
      await settle(tester);
      return jsonDecode(oneClick.requests.singleWhere((r) => r.url.path == '/v0/quote').body) as Map<String, dynamic>;
    }

    testWidgets('stands the configured asset in for QTC, with the tester address on its side', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.from(1000000), listed: [_wnear]);
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(oneClick.service(preflight: true), preflight: _preflight),
      );
      await settle(tester);

      expect(find.text(l10n.swapPreflightBanner('WNEAR', 'NEAR')), findsOneWidget);
      expect(find.text('WNEAR'), findsOneWidget);
      expect(find.text('QTC'), findsNothing);

      await swapOut(tester);
      final out = await quoteWith(tester, oneClick, l10n.swapAddRecipientAddress);
      expect(out['originAsset'], _preflight.assetId);
      expect(out['destinationAsset'], _usdc.assetId);
      expect(out['amount'], BigInt.from(10).pow(24).toString());
      expect(out['refundTo'], _tester);
      expect(out['recipient'], _external);
    });

    testWidgets('a swap in pays out to the tester address', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.from(10).pow(23), listed: [_wnear]);
      await tester.pumpApp(
        SwapScreen(account: account),
        overrides: overrides(oneClick.service(preflight: true), preflight: _preflight),
      );
      await settle(tester);

      final into = await quoteWith(tester, oneClick, l10n.swapAddRefundAddress);
      expect(into['originAsset'], _usdc.assetId);
      expect(into['destinationAsset'], _preflight.assetId);
      expect(into['refundTo'], _external);
      expect(into['recipient'], _tester);
    });

    testWidgets('a swap out shows the deposit address instead of sending', (tester) async {
      final quote = _quote(
        from: _wnearStandIn,
        to: _usdc,
        amountIn: BigInt.from(10).pow(24),
        amountOut: BigInt.from(4900000),
        refund: _tester,
        recipient: _external,
      );
      final oneClick = _OneClick(dryOut: quote.amountOut, listed: [_wnear]);
      final submission = FakeTransactionSubmissionService();
      await tester.pumpApp(
        reviewScreen(quote),
        overrides: overrides(oneClick.service(preflight: true), submission: submission, preflight: _preflight),
      );
      await settle(tester);
      expect(find.text(l10n.swapReviewDepositFee.toUpperCase()), findsNothing);

      await tester.tap(find.text(l10n.swapReviewConfirm));
      await settle(tester);

      expect(submission.transfers, isEmpty);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/deposit/submit'), isEmpty);
      expect(find.text('qzdeposit${'y' * 16}\n${'y' * 24}'), findsOneWidget);
      expect(find.text(l10n.swapDepositOnly('WNEAR', 'NEAR')), findsOneWidget);
    });
  });

  group('SwapProgressScreen', () {
    /// Opens the screen on [swap], with 1Click answering [oneClick]: a swap
    /// kept on the device, as a restart finds it, or one still waiting for its
    /// deposit, started as the review starts it, since a restart drops those.
    Future<FakeSettingsService> pumpSwap(
      WidgetTester tester,
      ActiveSwap swap, {
      _OneClick? oneClick,
      SwapService? swapService,
      FakeSenoti? senoti,
    }) async {
      final restored = !swap.awaitingDeposit;
      final settings = restored ? settingsWith(swap) : FakeSettingsService(activeAccount: RegularAccount(account));
      final screen = SwapProgressScreen(swapId: swap.id, account: account);
      var started = false;
      await tester.pumpApp(
        restored
            ? screen
            : StatefulBuilder(
                builder: (context, setState) => started
                    ? screen
                    : TextButton(
                        onPressed: () {
                          ProviderScope.containerOf(context).read(activeSwapsProvider.notifier).start(swap);
                          setState(() => started = true);
                        },
                        child: const Text('open'),
                      ),
              ),
        overrides: overrides(swapService ?? (oneClick ?? _OneClick(dryOut: BigInt.one)).service(), settings: settings),
        walletCore: senoti == null ? null : testWalletCoreOverrides(senoti: senoti.client),
      );
      if (!restored) await tester.tap(find.text('open'));
      await settle(tester);
      return settings;
    }

    Future<void> pumpOrder(WidgetTester tester, SwapOrder order, {SwapService? swapService, FakeSenoti? senoti}) =>
        pumpSwap(tester, activeSwap(order), swapService: swapService, senoti: senoti);

    StepRowState stepState(WidgetTester tester, String label) =>
        tester.widget<QuantusStepRow>(find.widgetWithText(QuantusStepRow, label)).state;

    Finder banner(String prefix) => find.byWidgetPredicate((w) => w is QuantusBanner && w.message.startsWith(prefix));

    /// The poll notice and its Retry lead the screen, above [content].
    void expectNoticeAbove(WidgetTester tester, Finder content) =>
        expect(tester.getBottomLeft(find.text(l10n.commonRetry)).dy, lessThanOrEqualTo(tester.getTopLeft(content).dy));

    testWidgets('shows what arrived where once the swap succeeds', (tester) async {
      await pumpOrder(
        tester,
        SwapOrder(quote: liveQuote, status: SwapStatus.success, amountOut: BigInt.from(24900000)),
      );

      expect(find.text(l10n.swapCompleteTitle), findsOneWidget);
      expect(find.text('24.9 USDC'), findsOneWidget);
      expect(find.text('Ethereum'), findsOneWidget);
    });

    testWidgets('tells a refunded swap out that the QTC went back to the account', (tester) async {
      await pumpOrder(tester, SwapOrder(quote: liveQuote, status: SwapStatus.refunded));

      expect(find.text(l10n.swapFailedTitle), findsOneWidget);
      expect(find.text('REFUNDED'), findsOneWidget);
      expect(find.text(l10n.swapRefundedBody('250 QTC', account.name, 'USDC')), findsOneWidget);
      expect(find.text(l10n.swapStartNew), findsOneWidget);
    });

    testWidgets('a swap that did not pay out says how it ended: too small a deposit, a failure, a refund and why', (
      tester,
    ) async {
      Finder says(String message) => find.byWidgetPredicate((w) => w is QuantusBanner && w.message == message);

      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.incompleteDeposit)),
        oneClick: _OneClick(dryOut: BigInt.one)..status = SwapStatus.incompleteDeposit.wire,
      );
      expect(find.text(l10n.swapDepositIncompleteTitle), findsOneWidget);
      expect(says(l10n.swapDepositIncompleteBody), findsOneWidget);

      await pumpOrder(tester, SwapOrder(quote: liveQuote, status: SwapStatus.failed));
      expect(find.text(l10n.swapFailedTitle), findsOneWidget);
      expect(says(l10n.swapDepositFailedBody(_deposit)), findsOneWidget);

      await pumpOrder(
        tester,
        SwapOrder(quote: liveQuote, status: SwapStatus.refunded, refundReason: 'PARTIAL_DEPOSIT'),
      );
      expect(find.text(l10n.swapFailedTitle), findsOneWidget);
      expect(
        says(
          '${l10n.swapRefundedBody('250 QTC', account.name, 'USDC')}\n\n'
          '${l10n.swapDepositRefundReason('PARTIAL_DEPOSIT')}',
        ),
        findsOneWidget,
      );
    });

    testWidgets('follows the status through the steps, says so when a poll fails, and retries', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one);
      final settings = await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.pendingDeposit)),
        oneClick: oneClick,
      );
      expect(stepState(tester, l10n.swapStepSent('QTC')), StepRowState.done);
      expect(stepState(tester, l10n.swapStepConfirming('Quantus')), StepRowState.active);
      expect(stepState(tester, l10n.swapStepSwapping), StepRowState.pending);

      oneClick.status = 'PROCESSING';
      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(stepState(tester, l10n.swapStepConfirming('Quantus')), StepRowState.done);
      expect(stepState(tester, l10n.swapStepSwapping), StepRowState.active);
      final kept = settings.activeSwaps.single;
      expect(kept.order.status, SwapStatus.processing);

      oneClick.statusCode = 503;
      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(banner(l10n.swapProgressStatusUnavailable(l10n.swapUnexpectedError)), findsOneWidget);
      expectNoticeAbove(tester, find.byType(SwapAmountsCard));
      expect(stepState(tester, l10n.swapStepSwapping), StepRowState.active);
      expect(find.text(l10n.swapProgressFooter), findsOneWidget);

      oneClick.statusCode = 200;
      oneClick.status = 'SUCCESS';
      await tester.tap(find.text(l10n.commonRetry));
      await settle(tester);
      expect(find.text(l10n.swapCompleteTitle), findsOneWidget);
      expect(containerOf(tester).read(activeSwapsProvider).single.settledAt, isNotNull);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/status'), hasLength(3));
    });

    testWidgets('an unknown status shows a plain notice, not the exception, and is polled past', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one)..status = 'SETTLING';
      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)),
        oneClick: oneClick,
      );

      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(banner(l10n.swapProgressStatusUnavailable(l10n.swapUnexpectedError)), findsOneWidget);
      expect(find.textContaining('SETTLING'), findsNothing);

      oneClick.status = 'SUCCESS';
      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(find.text(l10n.swapCompleteTitle), findsOneWidget);
    });

    testWidgets('leaving a running swap keeps following it', (tester) async {
      await pumpSwap(tester, activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)));

      final container = containerOf(tester);
      await tester.tap(find.byType(AppBackButton));
      await settle(tester);
      expect(container.read(activeSwapsProvider), isNotEmpty);
      expect(container.read(settingsServiceProvider).getActiveSwaps(), isNotEmpty);
    });

    testWidgets('a deposit not seen by the deadline says so and can be dismissed, sent by the app or by hand', (
      tester,
    ) async {
      final past = clock.now().subtract(ActiveSwap.finishGrace + const Duration(minutes: 1));
      final late = _quote(
        from: _qtc,
        to: _usdc,
        amountIn: _unit * BigInt.from(250),
        amountOut: BigInt.from(24860000),
        refund: account.accountId,
        recipient: _external,
        depositAddress: _deposit,
        deadline: past,
      );
      await pumpSwap(
        tester,
        activeSwap(
          SwapOrder(quote: late, status: SwapStatus.pendingDeposit),
          age: const Duration(minutes: 5),
        ),
      );
      expect(find.text(l10n.swapInProgressTitle), findsOneWidget);
      expect(banner(l10n.swapProgressOverdue(account.name)), findsOneWidget);
      var container = containerOf(tester);
      await tester.tap(find.text(l10n.swapStopTracking));
      await settle(tester);
      expect(container.read(activeSwapsProvider), isEmpty);

      final lateIn = _quote(
        from: const SwapToken(assetId: 'nep141:btc', symbol: 'BTC', network: 'BTC', decimals: 8, usdPrice: 86000),
        to: _qtc,
        amountIn: BigInt.from(12345678),
        amountOut: _unit * BigInt.from(1000),
        refund: 'bc1qrefund',
        recipient: account.accountId,
        depositAddress: 'bc1qdeposit',
        deadline: past,
      );
      await pumpSwap(tester, activeSwap(SwapOrder(quote: lateIn, status: SwapStatus.pendingDeposit)).withDepositSent());
      expect(find.text(l10n.swapInProgressTitle), findsOneWidget);
      expect(banner(l10n.swapProgressOverdue('bc1qrefund')), findsOneWidget);
      container = containerOf(tester);
      await tester.tap(find.text(l10n.swapStopTracking));
      await settle(tester);
      expect(container.read(activeSwapsProvider), isEmpty);
    });

    testWidgets(
      'a swap 1Click has seen but not settled ten minutes past its deadline is overdue and can be dismissed',
      (tester) async {
        final late = _quote(
          from: _qtc,
          to: _usdc,
          amountIn: _unit * BigInt.from(250),
          amountOut: BigInt.from(24860000),
          refund: account.accountId,
          recipient: _external,
          depositAddress: _deposit,
          deadline: clock.now().subtract(ActiveSwap.finishGrace + const Duration(minutes: 1)),
        );
        await pumpSwap(tester, activeSwap(SwapOrder(quote: late, status: SwapStatus.processing)));
        expect(banner(l10n.swapProgressOverdue(account.name)), findsOneWidget);
        final container = containerOf(tester);
        await tester.tap(find.text(l10n.swapStopTracking));
        await settle(tester);
        expect(container.read(activeSwapsProvider), isEmpty);
      },
    );

    testWidgets('the details sheet stops tracking a running swap once confirmed', (tester) async {
      await pumpSwap(tester, activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)));
      final container = containerOf(tester);
      expect(find.text(l10n.swapStopTracking), findsNothing);

      await tester.tap(svg('assets/v2/swap_list.svg'));
      await settle(tester);
      await tester.tap(find.text(l10n.swapStopTracking));
      await settle(tester);
      await tester.tap(find.text(l10n.commonCancel));
      await settle(tester);
      expect(container.read(activeSwapsProvider), isNotEmpty);

      await tester.tap(find.text(l10n.swapStopTracking));
      await settle(tester);
      await tester.tap(find.text(l10n.swapStopTracking).last);
      await settle(tester);
      expect(container.read(activeSwapsProvider), isEmpty);
    });

    testWidgets("I've sent it during a status poll stays sent, whatever the poll answers", (tester) async {
      for (final statusCode in [200, 503]) {
        final oneClick = _OneClick(dryOut: BigInt.one)
          ..statusCode = statusCode
          ..holdStatus = Completer<void>();
        final inQuote = _quote(
          from: const SwapToken(assetId: 'nep141:btc', symbol: 'BTC', network: 'BTC', decimals: 8, usdPrice: 86000),
          to: _qtc,
          amountIn: BigInt.from(12345678),
          amountOut: _unit * BigInt.from(1000),
          refund: 'bc1qrefund',
          recipient: account.accountId,
          depositAddress: 'bc1qdeposit',
        );
        await pumpSwap(
          tester,
          activeSwap(SwapOrder(quote: inQuote, status: SwapStatus.pendingDeposit)),
          oneClick: oneClick,
        );
        await tester.pump(SwapService.statusPollInterval);
        expect(oneClick.requests.where((r) => r.url.path == '/v0/status'), hasLength(1));

        await tester.tap(find.text(l10n.swapDepositSent));
        await settle(tester);
        expect(find.text(l10n.swapInProgressTitle), findsOneWidget);

        oneClick.holdStatus!.complete();
        await settle(tester);
        expect(
          containerOf(tester).read(activeSwapsProvider).single.depositSent,
          isTrue,
          reason: 'poll answered $statusCode',
        );
        expect(find.text(l10n.swapInProgressTitle), findsOneWidget);
      }
    });

    for (final (who, account) in [
      ('a Keystone account', makeAccount(2, accountType: AccountType.keystone)),
      ('an account without a key here', null),
    ]) {
      testWidgets('opened from $who, a failed swap can be put away but not replaced', (tester) async {
        await tester.pumpApp(
          SwapProgressScreen(swapId: _deposit, account: account),
          overrides: overrides(
            _OneClick(dryOut: BigInt.one).service(),
            settings: settingsWith(activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.failed))),
          ),
        );
        await settle(tester);

        expect(button(tester, l10n.swapStartNew).isDisabled, isTrue);
        final container = containerOf(tester);
        await tester.tap(find.byType(AppBackButton));
        await settle(tester);
        expect(container.read(activeSwapsProvider), isEmpty);
      });
    }

    testWidgets('a poll failure shows on the deposit screen too, and Retry moves it on', (tester) async {
      final inQuote = _quote(
        from: _usdc,
        to: _qtc,
        amountIn: BigInt.from(25000000),
        amountOut: _unit * BigInt.from(248),
        refund: _external,
        recipient: account.accountId,
        depositAddress: _external,
      );
      final oneClick = _OneClick(dryOut: BigInt.one)..statusCode = 503;
      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: inQuote, status: SwapStatus.pendingDeposit)),
        oneClick: oneClick,
      );
      expect(find.text(l10n.swapDepositSent), findsOneWidget);

      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(banner(l10n.swapProgressStatusUnavailable(l10n.swapUnexpectedError)), findsOneWidget);
      expectNoticeAbove(tester, find.byType(QuantusQr));
      expect(find.text(l10n.swapDepositSent), findsOneWidget);

      oneClick.statusCode = 200;
      oneClick.status = 'KNOWN_DEPOSIT_TX';
      await tester.tap(find.text(l10n.commonRetry));
      await settle(tester);
      expect(find.text(l10n.swapInProgressTitle), findsOneWidget);
      expect(stepState(tester, l10n.swapStepConfirming('Ethereum')), StepRowState.active);
      expect(banner(l10n.swapProgressStatusUnavailable('')), findsNothing);
    });

    testWidgets('a poll failure on an expired deposit shows above why the swap ended', (tester) async {
      final late = _quote(
        from: _usdc,
        to: _qtc,
        amountIn: BigInt.from(25000000),
        amountOut: _unit * BigInt.from(248),
        refund: _external,
        recipient: account.accountId,
        depositAddress: _external,
        deadline: clock.now().subtract(const Duration(minutes: 1)),
      );
      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: late, status: SwapStatus.pendingDeposit)),
        oneClick: _OneClick(dryOut: BigInt.one)..statusCode = 503,
      );
      expect(find.text(l10n.swapDepositExpiredTitle), findsOneWidget);

      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(banner(l10n.swapProgressStatusUnavailable(l10n.swapUnexpectedError)), findsOneWidget);
      expectNoticeAbove(tester, banner(l10n.swapDepositExpiredBody));
    });

    testWidgets('the harness words a status failure as a real one is worded', (tester) async {
      await tester.pumpApp(const SwapDebugScreen(), overrides: overrides(_OneClick(dryOut: BigInt.one).service()));
      await settle(tester);

      await tester.scrollUntilVisible(find.text('Status unreachable'), 200);
      await tester.tap(find.text('Status unreachable'));
      await settle(tester);

      expect(banner(l10n.swapProgressStatusUnavailable('Service unavailable')), findsOneWidget);
      expect(find.textContaining('SwapApiException'), findsNothing);
    });

    testWidgets('a status request that never answers times out, shows the notice and is polled again', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one)
        ..status = 'PROCESSING'
        ..holdStatus = Completer<void>();
      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)),
        oneClick: oneClick,
      );
      Iterable<http.Request> polls() => oneClick.requests.where((r) => r.url.path == '/v0/status');

      await tester.pump(SwapService.statusPollInterval);
      expect(polls(), hasLength(1));
      await tester.pump(OneClickService.requestTimeout);
      await settle(tester);
      expect(banner(l10n.swapProgressStatusUnavailable(l10n.swapRequestTimedOut)), findsOneWidget);
      expect(find.text(l10n.commonRetry), findsOneWidget);

      await tester.pump(SwapService.statusPollInterval);
      expect(polls(), hasLength(2));
      oneClick.holdStatus!.complete();
      await settle(tester);
      expect(banner(l10n.swapProgressStatusUnavailable('')), findsNothing);
    });

    testWidgets(
      'on iOS polls pause in the background and one goes out on the return to the foreground',
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
      (tester) async {
        final oneClick = _OneClick(dryOut: BigInt.one)..status = 'PROCESSING';
        await pumpSwap(
          tester,
          activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)),
          oneClick: oneClick,
        );
        Iterable<http.Request> polls() => oneClick.requests.where((r) => r.url.path == '/v0/status');
        final lifecycle = containerOf(tester).read(appLifecycleStateProvider.notifier);

        lifecycle.state = AppLifecycleState.hidden;
        await tester.pump(SwapService.statusPollInterval * 3);
        expect(polls(), isEmpty);

        lifecycle.state = AppLifecycleState.resumed;
        await settle(tester);
        expect(polls(), hasLength(1));
        await tester.pump(SwapService.statusPollInterval);
        await settle(tester);
        expect(polls(), hasLength(2));
      },
    );

    testWidgets(
      'on Android polls keep going in the background',
      variant: TargetPlatformVariant.only(TargetPlatform.android),
      (tester) async {
        final oneClick = _OneClick(dryOut: BigInt.one)..status = 'PROCESSING';
        await pumpSwap(
          tester,
          activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)),
          oneClick: oneClick,
        );
        Iterable<http.Request> polls() => oneClick.requests.where((r) => r.url.path == '/v0/status');

        containerOf(tester).read(appLifecycleStateProvider.notifier).state = AppLifecycleState.paused;
        await tester.pump(SwapService.statusPollInterval);
        await settle(tester);
        expect(polls(), hasLength(1));
      },
    );

    testWidgets('polls stop once the swap is overdue, and one goes out on each return to the foreground', (
      tester,
    ) async {
      final oneClick = _OneClick(dryOut: BigInt.one)..status = 'PENDING_DEPOSIT';
      final soon = _quote(
        from: _qtc,
        to: _usdc,
        amountIn: _unit * BigInt.from(250),
        amountOut: BigInt.from(24860000),
        refund: account.accountId,
        recipient: _external,
        depositAddress: _deposit,
        deadline: clock.now().subtract(ActiveSwap.finishGrace).add(SwapService.statusPollInterval * 1.5),
      );
      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: soon, status: SwapStatus.pendingDeposit)),
        oneClick: oneClick,
      );
      Iterable<http.Request> polls() => oneClick.requests.where((r) => r.url.path == '/v0/status');

      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(polls(), hasLength(1));
      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(polls(), hasLength(2));
      expect(banner(l10n.swapProgressOverdue(account.name)), findsOneWidget);

      await tester.pump(SwapService.statusPollInterval * 5);
      expect(polls(), hasLength(2));

      final lifecycle = containerOf(tester).read(appLifecycleStateProvider.notifier);
      lifecycle.state = AppLifecycleState.hidden;
      lifecycle.state = AppLifecycleState.resumed;
      await settle(tester);
      expect(polls(), hasLength(3));
      await tester.pump(SwapService.statusPollInterval * 3);
      expect(polls(), hasLength(3));
    });

    testWidgets('a swap that is overdue when the app opens is polled once and then left alone', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one)..status = 'PENDING_DEPOSIT';
      final late = _quote(
        from: _qtc,
        to: _usdc,
        amountIn: _unit * BigInt.from(250),
        amountOut: BigInt.from(24860000),
        refund: account.accountId,
        recipient: _external,
        depositAddress: _deposit,
        deadline: clock.now().subtract(ActiveSwap.finishGrace + const Duration(minutes: 1)),
      );
      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: late, status: SwapStatus.pendingDeposit)),
        oneClick: oneClick,
      );
      await tester.pump(SwapService.statusPollInterval * 5);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/status'), hasLength(1));
    });

    testWidgets('polls run one at a time, and an answer that arrives after the swap was put away is dropped', (
      tester,
    ) async {
      final oneClick = _OneClick(dryOut: BigInt.one)
        ..status = 'SUCCESS'
        ..holdStatus = Completer<void>();
      final settings = await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)),
        oneClick: oneClick,
      );
      final notifier = containerOf(tester).read(activeSwapsProvider.notifier);
      final first = notifier.refresh();
      final second = notifier.refresh();
      await tester.pump(SwapService.statusPollInterval);
      expect(identical(first, second), isTrue);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/status'), hasLength(1));

      await notifier.remove(_deposit);
      oneClick.holdStatus!.complete();
      await settle(tester);
      expect(containerOf(tester).read(activeSwapsProvider), isEmpty);
      expect(settings.activeSwaps, isEmpty);
      expect(oneClick.requests.where((r) => r.url.path == '/v0/status'), hasLength(1));
    });

    testWidgets('a swap started while the dismissed one still awaits its answer is polled once that answer is in', (
      tester,
    ) async {
      final oneClick = _OneClick(dryOut: BigInt.one)
        ..status = 'PROCESSING'
        ..holdStatus = Completer<void>();
      await pumpSwap(
        tester,
        activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing)),
        oneClick: oneClick,
      );
      final notifier = containerOf(tester).read(activeSwapsProvider.notifier);
      unawaited(notifier.refresh());
      await notifier.remove(_deposit);

      final other = _quote(
        from: _qtc,
        to: _usdc,
        amountIn: liveQuote.amountIn,
        amountOut: liveQuote.amountOut,
        refund: account.accountId,
        recipient: _external,
        depositAddress: 'qzother',
      );
      notifier.start(activeSwap(SwapOrder(quote: other, status: SwapStatus.processing)));
      await tester.pump(SwapService.statusPollInterval);
      Iterable<String> polled() => oneClick.requests
          .where((r) => r.url.path == '/v0/status')
          .map((r) => r.url.queryParameters['depositAddress']!);
      expect(polled(), [_deposit]);

      oneClick.holdStatus!.complete();
      await settle(tester);
      expect(containerOf(tester).read(activeSwapsProvider).single.order.depositAddress, 'qzother');

      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      expect(polled(), [_deposit, 'qzother']);
    });

    testWidgets('two followed swaps are polled in turn, each merging its own answer', (tester) async {
      final oneClick = _OneClick(dryOut: BigInt.one)..status = 'SUCCESS';
      final other = activeSwap(
        SwapOrder(
          quote: _quote(
            from: _qtc,
            to: _usdc,
            amountIn: liveQuote.amountIn,
            amountOut: liveQuote.amountOut,
            refund: account.accountId,
            recipient: _external,
            depositAddress: 'qzother',
          ),
          status: SwapStatus.processing,
        ),
      );
      final first = activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing));
      await tester.pumpApp(
        SwapProgressScreen(swapId: _deposit, account: account),
        overrides: overrides(
          oneClick.service(),
          settings: FakeSettingsService(activeAccount: RegularAccount(account), activeSwaps: [first, other]),
        ),
      );
      await settle(tester);
      await tester.pump(SwapService.statusPollInterval);
      await settle(tester);
      final polled = oneClick.requests
          .where((r) => r.url.path == '/v0/status')
          .map((r) => r.url.queryParameters['depositAddress']);
      expect(polled, [_deposit, 'qzother']);
      expect(containerOf(tester).read(activeSwapsProvider).map((s) => s.order.status), [
        SwapStatus.success,
        SwapStatus.success,
      ]);
      expect(find.text(l10n.swapCompleteTitle), findsOneWidget);
    });

    testWidgets('a deposit by hand never sent is dropped at launch, though its window is still open', (tester) async {
      final unpaid = activeSwap(
        SwapOrder(
          quote: _quote(
            from: const SwapToken(assetId: 'nep141:btc', symbol: 'BTC', network: 'BTC', decimals: 8, usdPrice: 86000),
            to: _qtc,
            amountIn: BigInt.from(12345678),
            amountOut: _unit * BigInt.from(1000),
            refund: 'bc1qrefund',
            recipient: account.accountId,
            depositAddress: 'bc1qunpaid',
          ),
          status: SwapStatus.pendingDeposit,
        ),
      );
      final live = activeSwap(SwapOrder(quote: liveQuote, status: SwapStatus.processing));
      final settings = FakeSettingsService(activeAccount: RegularAccount(account), activeSwaps: [unpaid, live]);
      await tester.pumpApp(
        SwapProgressScreen(swapId: _deposit, account: account),
        overrides: overrides(_OneClick(dryOut: BigInt.one).service(), settings: settings),
      );
      await settle(tester);
      expect(containerOf(tester).read(activeSwapsProvider).map((s) => s.id), [_deposit]);
      expect(settings.activeSwaps.map((s) => s.id), [_deposit]);
    });

    testWidgets('leaving the deposit screen before the deposit is sent drops the swap', (tester) async {
      final inQuote = _quote(
        from: const SwapToken(assetId: 'nep141:btc', symbol: 'BTC', network: 'BTC', decimals: 8, usdPrice: 86000),
        to: _qtc,
        amountIn: BigInt.from(12345678),
        amountOut: _unit * BigInt.from(1000),
        refund: 'bc1qrefund',
        recipient: account.accountId,
        depositAddress: 'bc1qdeposit',
      );
      final settings = await pumpSwap(tester, activeSwap(SwapOrder(quote: inQuote, status: SwapStatus.pendingDeposit)));
      final container = containerOf(tester);
      await tester.tap(find.byType(AppBackButton));
      await settle(tester);
      expect(container.read(activeSwapsProvider), isEmpty);
      expect(settings.activeSwaps, isEmpty);
    });

    testWidgets('Done on a completed swap and Start new on a failed one put the swap away', (tester) async {
      await pumpOrder(tester, SwapOrder(quote: liveQuote, status: SwapStatus.success));
      var container = containerOf(tester);
      await tester.tap(find.text(l10n.commonDone));
      await settle(tester);
      expect(container.read(activeSwapsProvider), isEmpty);

      await pumpOrder(tester, SwapOrder(quote: liveQuote, status: SwapStatus.failed));
      container = containerOf(tester);
      await tester.tap(find.text(l10n.swapStartNew));
      await settle(tester);
      expect(container.read(activeSwapsProvider), isEmpty);
      expect(find.byType(SwapScreen), findsOneWidget);
    });

    testWidgets('Support with this swap on a failed swap sends a Senoti receipt and opens the pre-filled 1Click form', (
      tester,
    ) async {
      final opened = recordOpenedUrls();
      final senoti = FakeSenoti();
      await pumpOrder(
        tester,
        SwapOrder(quote: liveQuote, status: SwapStatus.failed),
        senoti: senoti,
      );

      expect(find.text(l10n.commonSupportScamWarning), findsOneWidget);
      await tester.tap(find.text(l10n.swapSupportButton));
      await settle(tester);

      expect(find.text(l10n.swapSupportSheetTitle), findsOneWidget);
      await tester.ensureVisible(find.byType(TextField));
      await tester.enterText(find.byType(TextField), 'Funds stuck for 20 min');
      await tester.ensureVisible(find.text(l10n.swapSupportContinue));
      await tester.tap(find.text(l10n.swapSupportContinue));
      await settle(tester);

      expect(senoti.swapSupportReports, hasLength(1));
      final receipt = senoti.swapSupportReports.single;
      expect(receipt['app'], 'mobile');
      expect(receipt['deposit_address'], _deposit);
      expect(receipt['correlation_id'], liveQuote.correlationId);
      expect(receipt['refund_address'], account.accountId);
      expect(receipt['recipient_address'], _external);
      expect(receipt['swap_status'], 'FAILED');
      expect(receipt['user_note'], 'Funds stuck for 20 min');

      expect(opened, hasLength(1));
      final uri = Uri.parse(opened.single);
      expect(uri.host, 'near.com');
      expect(uri.path, '/support');
      expect(uri.queryParameters['transactionLink'], 'https://explorer.near-intents.org/transactions/$_deposit');
      expect(uri.queryParameters['description'], contains(_deposit));
      expect(uri.queryParameters['description'], contains(_external));
      expect(uri.queryParameters['description'], contains('Funds stuck for 20 min'));
    });

    testWidgets('Support with this swap is visible while in progress and still opens 1Click support if Senoti fails', (
      tester,
    ) async {
      final opened = recordOpenedUrls();
      final senoti = FakeSenoti()..answer = 500;
      await pumpOrder(
        tester,
        SwapOrder(quote: liveQuote, status: SwapStatus.processing),
        senoti: senoti,
      );

      await tester.tap(find.text(l10n.swapSupportButton));
      await settle(tester);

      await tester.ensureVisible(find.text(l10n.swapSupportContinue));
      await tester.tap(find.text(l10n.swapSupportContinue));
      await settle(tester);

      expect(senoti.swapSupportReports, hasLength(1));
      expect(opened, hasLength(1));
      expect(Uri.parse(opened.single).path, '/support');
    });

    testWidgets('copying the 1Click Swap ID in the support sheet says what was copied', (tester) async {
      final copied = <String>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') copied.add((call.arguments as Map)['text'] as String);
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
      final toasts = _recordToasts();
      await pumpOrder(tester, SwapOrder(quote: liveQuote, status: SwapStatus.failed));

      await tester.tap(find.text(l10n.swapSupportButton));
      await settle(tester);
      final copy = find.descendant(of: find.byType(BottomSheetContainer), matching: find.byType(CopyIconButton));
      await tester.ensureVisible(copy);
      await tester.tap(copy);
      await tester.pump();

      expect(copied, [_deposit]);
      expect(toasts, [l10n.swapSupportSwapIdCopied]);
    });

    testWidgets('dismissing the support sheet during quote lookup or receipt upload cancels cleanly', (tester) async {
      final opened = recordOpenedUrls();
      final quoteHold = Completer<void>();
      final senoti = FakeSenoti();
      await pumpOrder(
        tester,
        SwapOrder(quote: liveQuote, status: SwapStatus.failed),
        swapService: _HeldQuotesSwapService(quoteHold),
        senoti: senoti,
      );

      await tester.tap(find.text(l10n.swapSupportButton));
      await settle(tester);
      await tester.ensureVisible(find.text(l10n.swapSupportContinue));
      await tester.tap(find.text(l10n.swapSupportContinue));
      await tester.pump();

      // Dismiss while saved-quote lookup is still awaiting.
      await tester.tap(find.byIcon(Icons.close));
      await settle(tester);
      quoteHold.complete();
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(senoti.swapSupportReports, isEmpty);
      expect(opened, isEmpty);

      // Now let quote lookup finish and dismiss via barrier tap while the Senoti upload is awaiting.
      final uploadHold = Completer<void>();
      senoti.hold = uploadHold;
      await tester.tap(find.text(l10n.swapSupportButton));
      await settle(tester);
      await tester.ensureVisible(find.text(l10n.swapSupportContinue));
      await tester.tap(find.text(l10n.swapSupportContinue));
      await tester.pump();

      await tester.tapAt(const Offset(10, 10));
      await settle(tester);
      uploadHold.complete();
      await settle(tester);

      expect(tester.takeException(), isNull);
      expect(senoti.swapSupportReports, hasLength(1));
      expect(opened, isEmpty);
    });

    testWidgets('shows the deposit address and exact amount while a swap in waits', (tester) async {
      final inQuote = _quote(
        from: const SwapToken(assetId: 'nep141:btc', symbol: 'BTC', network: 'BTC', decimals: 8, usdPrice: 86000),
        to: _qtc,
        amountIn: BigInt.from(12345678),
        amountOut: _unit * BigInt.from(1000),
        refund: 'bc1qrefund',
        recipient: account.accountId,
        depositAddress: 'bc1qdeposit',
      );
      final settings = await pumpSwap(tester, activeSwap(SwapOrder(quote: inQuote, status: SwapStatus.pendingDeposit)));

      expect(find.text(l10n.swapDepositTitle), findsOneWidget);
      expect(find.text('bc1qde\nposit'), findsOneWidget);
      expect(find.text(l10n.commonAmountBalance('0.12345678', 'BTC')), findsOneWidget);
      expect(find.text(l10n.swapDepositOnly('BTC', 'Bitcoin')), findsOneWidget);
      expect(find.text(l10n.swapDepositMemoNotice), findsNothing);
      expect(find.text(l10n.swapInProgressTitle), findsNothing);

      await tester.tap(find.text(l10n.swapDepositSent));
      await settle(tester);
      expect(find.text(l10n.swapInProgressTitle), findsOneWidget);
      expect(find.text(l10n.swapStepDeposited('BTC')), findsOneWidget);
      expect(containerOf(tester).read(activeSwapsProvider).single.depositSent, isTrue);
      expect(settings.activeSwaps.single.depositSent, isTrue);
    });

    testWidgets('a deposit address takes two lines, scaled down when they are wider than the phone', (tester) async {
      phoneView(tester);
      final inQuote = _quote(
        from: _usdc,
        to: _qtc,
        amountIn: BigInt.from(10000000),
        amountOut: _unit * BigInt.from(10),
        refund: _external,
        recipient: account.accountId,
        depositAddress: 'addr1${'q' * 98}',
      );
      await pumpOrder(tester, SwapOrder(quote: inQuote, status: SwapStatus.pendingDeposit));

      final address = find.text('addr1${'q' * 47}\n${'q' * 51}');
      final shown = tester.getRect(address);
      expect(shown.width, lessThan(tester.getSize(address).width));
      expect(shown.left, greaterThan(0));
      expect(tester.getRect(find.byType(CopyIconButton)).right, lessThan(402));
    });

    testWidgets('shows the memo a deposit must carry', (tester) async {
      final inQuote = _quote(
        from: const SwapToken(assetId: 'nep245:xlm', symbol: 'XLM', network: 'STELLAR', decimals: 7, usdPrice: 0.2),
        to: _qtc,
        amountIn: BigInt.from(50000000),
        amountOut: _unit * BigInt.from(10),
        refund: 'GREFUND',
        recipient: account.accountId,
        depositAddress: 'GDEPOSIT',
        depositMemo: '4183920',
      );
      await pumpOrder(tester, SwapOrder(quote: inQuote, status: SwapStatus.pendingDeposit));

      expect(find.text('MEMO'), findsOneWidget);
      expect(find.text('4183920'), findsOneWidget);
      expect(find.text(l10n.swapDepositMemoNotice), findsOneWidget);
    });
  });
}

class _HeldQuotesSwapService extends SwapService {
  _HeldQuotesSwapService(this._hold);

  final Completer<void> _hold;

  @override
  Future<List<Map<String, dynamic>>> getSavedLiveQuotes() async {
    await _hold.future;
    return const [];
  }
}
