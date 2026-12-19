import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/app_lifecycle_state_provider.dart';
import 'package:wallet_core/providers/senoti_client_provider.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/swap_harness_service.dart';
import 'package:wallet_core/services/telemetry.dart';

import '../fakes.dart';

const _usdc = SwapToken(assetId: 'nep141:usdc.omft.near', symbol: 'USDC', network: 'ETH', decimals: 6, usdPrice: 1);
const _qtc = SwapToken(
  assetId: 'nep141:qtc.omft.near',
  symbol: 'QTC',
  network: SwapToken.quantusNetwork,
  decimals: AppConstants.decimals,
  usdPrice: 0.1,
  isQuantus: true,
);

/// A swap into QTC whose deposit goes to [depositAddress] by hand, its window
/// still open: awaited until [sent], then under way.
ActiveSwap _swapIn(String depositAddress, {required bool sent}) => ActiveSwap(
  order: SwapOrder(
    quote: SwapQuote(
      fromToken: _usdc,
      toToken: _qtc,
      amountIn: BigInt.from(25000000),
      minAmountIn: BigInt.from(25000000),
      amountOut: BigInt.from(248),
      minAmountOut: BigInt.from(245),
      amountInUsd: 25,
      amountOutUsd: 24.8,
      slippageBps: 100,
      refundAddress: '0xrefund',
      recipient: 'qzaccount',
      deadline: clock.now().add(const Duration(minutes: 20)),
      timeEstimate: const Duration(minutes: 1),
      correlationId: 'c',
      signature: 's',
      depositAddress: depositAddress,
    ),
    status: SwapStatus.pendingDeposit,
  ),
  accountId: 'qzaccount',
  accountName: 'Main',
  startedAt: clock.now(),
  depositByHand: true,
  depositSent: sent,
);

/// A swap out of QTC the app sent the deposit of to [depositAddress], with
/// 1Click: still within its time, or [overdue], ten minutes and more past
/// its deadline with nothing settled, or overdue once [overdueIn] has passed.
/// It is under way unless its [status] says otherwise, worth [amountInUsd],
/// and paid with [depositMemo] where one is given.
ActiveSwap _swapOut(
  String depositAddress, {
  required bool overdue,
  Duration? overdueIn,
  SwapStatus status = SwapStatus.processing,
  double amountInUsd = 25,
  String? depositMemo,
  bool simulated = false,
}) {
  final deadline = overdueIn != null
      ? clock.now().subtract(ActiveSwap.finishGrace).add(overdueIn)
      : overdue
      ? clock.now().subtract(ActiveSwap.finishGrace + const Duration(minutes: 1))
      : clock.now().add(const Duration(minutes: 20));
  return ActiveSwap(
    order: SwapOrder(
      quote: SwapQuote(
        fromToken: _qtc,
        toToken: _usdc,
        amountIn: BigInt.from(250),
        minAmountIn: BigInt.from(250),
        amountOut: BigInt.from(25000000),
        minAmountOut: BigInt.from(24700000),
        amountInUsd: amountInUsd,
        amountOutUsd: 24.8,
        slippageBps: 100,
        refundAddress: 'qzaccount',
        recipient: '0xrecipient',
        deadline: deadline,
        timeEstimate: const Duration(minutes: 1),
        correlationId: 'c',
        signature: 's',
        depositAddress: depositAddress,
        depositMemo: depositMemo,
      ),
      status: status,
    ),
    accountId: 'qzaccount',
    accountName: 'Main',
    startedAt: deadline.subtract(const Duration(minutes: 20)),
    depositByHand: false,
    depositTxHash: '0xhash',
    simulated: simulated,
  );
}

/// 1Click, answering each status asked for with the order as it is, or as
/// complete for a deposit address in [completed], and keeping the deposit
/// addresses asked about, in order.
class _OneClick extends Fake implements SwapService {
  final polled = <String>[];
  final completed = <String>{};

  /// While set, the status of the swap at this deposit address waits for
  /// [release].
  String? held;
  final release = Completer<void>();

  @override
  Future<SwapOrder> getSwapStatus(SwapOrder order) async {
    polled.add(order.depositAddress);
    if (order.depositAddress == held) await release.future;
    if (completed.contains(order.depositAddress)) return SwapOrder(quote: order.quote, status: SwapStatus.success);
    return order;
  }
}

void main() {
  group('polling, with an overdue swap followed beside a running one', () {
    late _OneClick oneClick;
    late ProviderContainer container;

    /// Launches following [swaps], an overdue swap at 0xold and a running
    /// one at 0xnow unless said, and lets the launch's poll end.
    Future<void> launch(WidgetTester tester, {List<ActiveSwap>? swaps}) async {
      oneClick = _OneClick();
      container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(
            FakeSettingsService()
              ..activeSwaps.addAll(swaps ?? [_swapOut('0xold', overdue: true), _swapOut('0xnow', overdue: false)]),
          ),
          swapServiceProvider.overrideWithValue(oneClick),
        ],
      );
      container.read(activeSwapsProvider);
      await tester.pump(Duration.zero);
    }

    /// Ends the container inside the test, so no timer of its is still
    /// waiting when the test ends.
    Future<void> close(WidgetTester tester) async {
      container.dispose();
      await tester.pump(const Duration(minutes: 1));
    }

    Future<void> interval(WidgetTester tester) => tester.pump(SwapService.statusPollInterval);

    testWidgets('the overdue swap is polled at launch, and then left out of every interval', (tester) async {
      await launch(tester);
      expect(oneClick.polled, ['0xold', '0xnow']);

      await interval(tester);
      await interval(tester);
      await interval(tester);

      expect(oneClick.polled, ['0xold', '0xnow', '0xnow', '0xnow', '0xnow']);
      await close(tester);
    });

    testWidgets('a swap that turns overdue between intervals is polled on the one already begun, and on none after', (
      tester,
    ) async {
      await launch(
        tester,
        swaps: [
          _swapOut('0xturning', overdue: false, overdueIn: SwapService.statusPollInterval * 1.5),
          _swapOut('0xnow', overdue: false),
        ],
      );
      expect(oneClick.polled, isEmpty, reason: 'nothing is overdue at launch');

      await interval(tester);
      expect(oneClick.polled, ['0xturning', '0xnow']);

      // It turned overdue half an interval ago: what settled just before is
      // still learned of.
      await interval(tester);
      expect(oneClick.polled, ['0xturning', '0xnow', '0xturning', '0xnow']);

      await interval(tester);
      await interval(tester);
      expect(oneClick.polled, ['0xturning', '0xnow', '0xturning', '0xnow', '0xnow', '0xnow']);
      await close(tester);
    });

    testWidgets('a return to the foreground polls the overdue swap once more', (tester) async {
      await launch(tester);
      await interval(tester);
      oneClick.polled.clear();

      container.read(appLifecycleStateProvider.notifier).state = AppLifecycleState.paused;
      container.read(appLifecycleStateProvider.notifier).state = AppLifecycleState.resumed;
      await tester.pump();
      expect(oneClick.polled, ['0xold', '0xnow']);

      await interval(tester);
      expect(oneClick.polled, ['0xold', '0xnow', '0xnow']);
      await close(tester);
    });

    testWidgets('a refresh asked for polls the overdue swap too', (tester) async {
      await launch(tester);
      await interval(tester);
      oneClick.polled.clear();

      await container.read(activeSwapsProvider.notifier).refresh();

      expect(oneClick.polled, ['0xold', '0xnow']);
      await close(tester);
    });

    testWidgets("a refresh asked for while an interval's poll is out polls the overdue swap once that poll ends", (
      tester,
    ) async {
      await launch(tester);
      oneClick.polled.clear();
      oneClick.held = '0xnow';
      await interval(tester);
      expect(oneClick.polled, ['0xnow'], reason: "the interval's poll is out");

      final refreshed = container.read(activeSwapsProvider.notifier).refresh();
      final again = container.read(activeSwapsProvider.notifier).refresh();
      await tester.pump();
      expect(oneClick.polled, ['0xnow'], reason: 'nothing more goes out while it is');

      oneClick.held = null;
      oneClick.release.complete();
      await refreshed;
      await again;

      expect(oneClick.polled, ['0xnow', '0xold'], reason: 'asked for twice, the overdue swap is polled once');
      await close(tester);
    });
  });

  group('polling with the app in the background', () {
    /// Launches following a running swap at 0xnow, with polls in the
    /// background as [pollsInBackground] says, or as the app's platform does
    /// by default, and sends the app to the background once launched.
    Future<(ProviderContainer, _OneClick)> inBackground(WidgetTester tester, {bool? pollsInBackground}) async {
      final oneClick = _OneClick();
      final container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(
            FakeSettingsService()..activeSwaps.add(_swapOut('0xnow', overdue: false)),
          ),
          swapServiceProvider.overrideWithValue(oneClick),
          if (pollsInBackground != null) swapsPollInBackgroundProvider.overrideWithValue(pollsInBackground),
        ],
      );
      container.read(activeSwapsProvider);
      await tester.pump(Duration.zero);
      container.read(appLifecycleStateProvider.notifier).state = AppLifecycleState.hidden;
      await tester.pump();
      return (container, oneClick);
    }

    Future<void> close(WidgetTester tester, ProviderContainer container) async {
      container.dispose();
      await tester.pump(const Duration(minutes: 1));
    }

    testWidgets('where the app polls in the background, a running swap is still polled at each interval', (
      tester,
    ) async {
      final (container, oneClick) = await inBackground(tester, pollsInBackground: true);

      await tester.pump(SwapService.statusPollInterval);
      await tester.pump(SwapService.statusPollInterval);

      expect(oneClick.polled, ['0xnow', '0xnow']);
      await close(tester, container);
    }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));

    testWidgets('by default, an app away from Android stops polling in the background', (tester) async {
      final (container, oneClick) = await inBackground(tester);

      await tester.pump(SwapService.statusPollInterval);
      await tester.pump(SwapService.statusPollInterval);

      expect(oneClick.polled, isEmpty);
      await close(tester, container);
    }, variant: const TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.macOS}));
  });

  group('swap_started telemetry', () {
    /// The size range swap_started sends for a swap worth [usd].
    String sizeSentFor(double usd) {
      final telemetry = FakeTelemetry();
      final container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(FakeSettingsService()),
          swapServiceProvider.overrideWithValue(_OneClick()),
          telemetryProvider.overrideWithValue(telemetry),
          telemetryIdentityProvider.overrideWithValue(FakeTelemetryIdentity()),
          senotiClientProvider.overrideWithValue(FakeSenoti().client),
        ],
      );
      addTearDown(container.dispose);

      container.read(activeSwapsProvider.notifier).start(_swapOut('0xsized', overdue: false, amountInUsd: usd));

      expect(telemetry.events, ['swap_started']);
      return telemetry.parameters.single!['size_usd']!;
    }

    const ranges = [
      (99.99, '<100'),
      (100.0, '<1000'),
      (999.99, '<1000'),
      (1000.0, '<10000'),
      (9999.99, '<10000'),
      (10000.0, '<50000'),
      (49999.99, '<50000'),
      (50000.0, '<100000'),
      (99999.99, '<100000'),
      (100000.0, '100000+'),
      (250000.0, '100000+'),
    ];
    for (final (usd, range) in ranges) {
      test('puts a swap worth \$$usd in range $range', () => expect(sizeSentFor(usd), range));
    }
  });

  group('asking Senoti to report how a started swap ends', () {
    late FakeTelemetry telemetry;
    late FakeSenoti senoti;

    /// The swaps, with the app's telemetry user [identity].
    ActiveSwapsNotifier swaps({TelemetryIdentity? identity}) {
      telemetry = FakeTelemetry();
      senoti = FakeSenoti();
      final container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(FakeSettingsService()),
          swapServiceProvider.overrideWithValue(_OneClick()),
          telemetryProvider.overrideWithValue(telemetry),
          telemetryIdentityProvider.overrideWithValue(identity ?? FakeTelemetryIdentity()),
          senotiClientProvider.overrideWithValue(senoti.client),
        ],
      );
      addTearDown(container.dispose);
      return container.read(activeSwapsProvider.notifier);
    }

    test(
      'a started swap is registered once, as the app\'s telemetry user, with what swap_started said of it',
      () async {
        final notifier = swaps(
          identity: FakeTelemetryIdentity(app: 'mobile', clientUser: 'c' * 64, testMode: false),
        );

        notifier.start(_swapOut('0xstarted', overdue: false));
        await pumpEventQueue();

        final started = telemetry.parameters.single!;
        expect(started.keys, unorderedEquals(['from', 'from_network', 'to', 'to_network', 'size_usd', 'rate']));
        expect(senoti.swapOutcomes, [
          {
            'deposit_address': '0xstarted',
            'deposit_memo': null,
            'app': 'mobile',
            'client_user': 'c' * 64,
            'test_mode': false,
            ...started,
          },
        ]);
      },
    );

    test('a swap whose deposit carries a memo is registered with it', () async {
      final notifier = swaps();

      notifier.start(_swapOut('0xmemo', overdue: false, depositMemo: '4242'));
      await pumpEventQueue();

      expect(senoti.swapOutcomes.single['deposit_memo'], '4242');
    });

    test(
      'a simulated swap, a swap through the test harness and a swap on a lapsed ticket are not registered',
      () async {
        final simulated = swaps();
        simulated.start(_swapOut('0xsimulated', overdue: false, simulated: true));
        await pumpEventQueue();
        expect(senoti.requests, isEmpty, reason: 'simulated');

        final harnessed = swaps();
        final made = SwapHarnessService.quoteFor(
          from: SwapHarnessService.usdc,
          to: SwapHarnessService.qtc,
          amount: BigInt.from(25000000),
          refundAddress: '0xrefund',
          recipient: 'qzaccount',
          deadline: clock.now().add(SwapService.depositWindow),
          depositAddress: '0xharness',
        );
        harnessed.start(
          ActiveSwap(
            order: SwapOrder(quote: made, status: SwapStatus.pendingDeposit),
            accountId: 'qzaccount',
            accountName: 'Main',
            startedAt: clock.now(),
            depositByHand: true,
          ),
        );
        await pumpEventQueue();
        expect(senoti.requests, isEmpty, reason: 'harness');

        final lapsed = swaps();
        expect(lapsed.start(_swapOut('0xlapsed', overdue: false), ticket: Object()), isFalse);
        await pumpEventQueue();
        expect(senoti.requests, isEmpty, reason: 'lapsed ticket');
      },
    );

    test('the swap is followed while its registration still waits for Senoti', () async {
      final notifier = swaps();
      final hold = Completer<void>();
      senoti.hold = hold;

      expect(notifier.start(_swapOut('0xwaiting', overdue: false)), isTrue);
      await pumpEventQueue();

      expect(senoti.requests, hasLength(1));
      expect(notifier.state.map((s) => s.id), ['0xwaiting']);
      hold.complete();
      await pumpEventQueue();
    });

    test('a registration Senoti refuses leaves the swap followed and swap_started sent', () async {
      final notifier = swaps();
      senoti.answer = 400;

      expect(notifier.start(_swapOut('0xrefused', overdue: false)), isTrue);
      await pumpEventQueue();

      expect(senoti.requests, hasLength(1));
      expect(notifier.state.map((s) => s.id), ['0xrefused']);
      expect(telemetry.events, ['swap_started']);
    });

    test('a telemetry user that cannot be read registers nothing, and leaves the swap followed', () async {
      final notifier = swaps(
        identity: FakeTelemetryIdentity(error: PlatformException(code: 'not_started')),
      );

      expect(notifier.start(_swapOut('0xnouser', overdue: false)), isTrue);
      await pumpEventQueue();

      expect(senoti.requests, isEmpty);
      expect(notifier.state.map((s) => s.id), ['0xnouser']);
      expect(telemetry.events, ['swap_started']);
    });
  });

  group('the limit on swaps followed', () {
    /// Launches following [swaps], with the 1Click that answers for them.
    (ProviderContainer, _OneClick) following(List<ActiveSwap> swaps) {
      final oneClick = _OneClick();
      final container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(FakeSettingsService()..activeSwaps.addAll(swaps)),
          swapServiceProvider.overrideWithValue(oneClick),
        ],
      );
      addTearDown(container.dispose);
      return (container, oneClick);
    }

    List<ActiveSwap> running(int count) => [for (var i = 0; i < count; i++) _swapOut('0xrunning$i', overdue: false)];

    test('is not reached while fewer swaps run than can be followed, however many have ended', () {
      final (container, _) = following([
        ...running(ActiveSwapsNotifier.maxFollowed - 1),
        _swapOut('0xcomplete', overdue: false, status: SwapStatus.success),
        _swapOut('0xrefunded', overdue: false, status: SwapStatus.refunded),
      ]);

      expect(container.read(swapsAtLimitProvider), isFalse);
    });

    test('is reached with as many running as can be followed, until one of them settles', () async {
      final (container, oneClick) = following(running(ActiveSwapsNotifier.maxFollowed));
      expect(container.read(swapsAtLimitProvider), isTrue);

      oneClick.completed.add('0xrunning3');
      await container.read(activeSwapsProvider.notifier).refresh();

      expect(container.read(swapsAtLimitProvider), isFalse);
    });

    test('is reached no more once one of the swaps running is put away', () async {
      final (container, _) = following(running(ActiveSwapsNotifier.maxFollowed));
      expect(container.read(swapsAtLimitProvider), isTrue);

      await container.read(activeSwapsProvider.notifier).remove('0xrunning0');

      expect(container.read(swapsAtLimitProvider), isFalse);
    });
  });

  late FakeSettingsService settings;

  setUp(() {
    settings = FakeSettingsService()
      ..activeSwaps.addAll([_swapIn('0xunpaid', sent: false), _swapIn('0xsent', sent: true)]);
  });

  ProviderContainer launch({bool? keepsUnpaid}) {
    final container = ProviderContainer(
      overrides: [
        settingsServiceProvider.overrideWithValue(settings),
        if (keepsUnpaid != null) keepsUnpaidSwapsProvider.overrideWithValue(keepsUnpaid),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  List<String> ids(Iterable<ActiveSwap> swaps) => [for (final swap in swaps) swap.id];

  test('a swap still awaiting its deposit by hand is dropped at launch, from the device too', () async {
    final container = launch();

    expect(ids(container.read(activeSwapsProvider)), ['0xsent']);
    await Future<void>.delayed(Duration.zero);
    expect(ids(settings.activeSwaps), ['0xsent']);
  });

  test('where the app keeps unpaid swaps, one awaiting its deposit is still followed after launch', () async {
    final container = launch(keepsUnpaid: true);

    expect(ids(container.read(activeSwapsProvider)), ['0xunpaid', '0xsent']);
    await Future<void>.delayed(Duration.zero);
    expect(ids(settings.activeSwaps), ['0xunpaid', '0xsent']);
  });
}
