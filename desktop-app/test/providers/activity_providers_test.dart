import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/providers/activity_providers.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/pending_encrypted_sends_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/telemetry.dart';

import '../fakes.dart';

class _RecordingTelemetry implements Telemetry {
  final errors = <String>[];

  @override
  void sendEvent(String eventName, {Map<String, String>? parameters}) {}

  @override
  void sendError(String errorName, {required Object error}) => errors.add(errorName);
}

void main() {
  group("the Transaction panel's width", () {
    ({ProviderContainer container, FakeSettingsService settings, _RecordingTelemetry telemetry}) open({String? saved}) {
      final settings = FakeSettingsService();
      if (saved != null) settings.strings[InspectorWidthNotifier.settingsKey] = saved;
      final telemetry = _RecordingTelemetry();
      final container = ProviderContainer(
        overrides: [
          settingsServiceProvider.overrideWithValue(settings),
          telemetryProvider.overrideWithValue(telemetry),
        ],
      );
      addTearDown(container.dispose);
      return (container: container, settings: settings, telemetry: telemetry);
    }

    test('starts 380 wide and keeps within 360 and 480', () {
      final (:container, settings: _, telemetry: _) = open();
      final width = container.read(inspectorWidthProvider.notifier);

      expect(container.read(inspectorWidthProvider), 380);
      width.resizeTo(500);
      expect(container.read(inspectorWidthProvider), 480);
      width.resizeTo(300);
      expect(container.read(inspectorWidthProvider), 360);
    });

    test('is kept for the next start', () async {
      final (:container, :settings, telemetry: _) = open();

      container.read(inspectorWidthProvider.notifier).resizeTo(420);
      await container.read(inspectorWidthProvider.notifier).save();

      expect(settings.strings[InspectorWidthNotifier.settingsKey], '420.0');
      expect(open(saved: '420.0').container.read(inspectorWidthProvider), 420);
      expect(open(saved: '900').container.read(inspectorWidthProvider), 480);
    });

    test('saved unreadable, it starts at 380 and the stray value is reported', () {
      final (:container, settings: _, :telemetry) = open(saved: 'wide');

      expect(container.read(inspectorWidthProvider), 380);
      expect(telemetry.errors, ['The saved transaction panel width is unreadable']);
    });
  });

  group('the swaps followed', () {
    const otherAddress = '0x1111111111111111111111111111111111111111';
    const thirdAddress = '0x2222222222222222222222222222222222222222';

    Future<ProviderContainer> following(WidgetTester tester, List<ActiveSwap> swaps) async {
      final container = ProviderContainer(
        overrides: [
          ...shellOverrides(
            accounts: const [mainAccount, savingsAccount],
            settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount))..activeSwaps = swaps,
            balances: oneTokenEach,
          ),
          // As the app has it: a swap awaiting its deposit is kept at launch.
          keepsUnpaidSwapsProvider.overrideWithValue(true),
        ],
      );
      container.listen(openedActivityViewProvider, (_, _) {});
      // Listened to, as the sidebar does, so the accounts have loaded before
      // the swaps are read against them.
      container.listen(accountsProvider, (_, _) {});
      await tester.pump(const Duration(milliseconds: 20));
      return container;
    }

    Future<void> close(WidgetTester tester, ProviderContainer container) async {
      container.dispose();
      await tester.pump(const Duration(minutes: 1));
    }

    testWidgets("an account's swaps are its own, newest first, one awaiting its deposit among them", (tester) async {
      final first = fakeActiveSwap();
      final ofSavings = fakeActiveSwap(account: savingsAccount, depositAddress: otherAddress);
      final awaited = fakeActiveSwap(swapOut: false, status: SwapStatus.pendingDeposit, depositAddress: thirdAddress);
      final container = await following(tester, [first, ofSavings, awaited]);

      expect(container.read(accountSwapsProvider(mainAccount.accountId)).map((s) => s.id), [awaited.id, first.id]);
      expect(container.read(accountSwapsProvider(savingsAccount.accountId)).map((s) => s.id), [ofSavings.id]);
      expect(container.read(accountSwapsProvider(encryptedAccount.accountId)), isEmpty);

      await close(tester, container);
    });

    testWidgets('while the accounts load, no swap is taken for one whose account is gone', (tester) async {
      final loaded = Completer<List<Account>>();
      final ofSavings = fakeActiveSwap(account: savingsAccount);
      final container = ProviderContainer(
        overrides: shellOverrides(
          loadAccounts: () => loaded.future,
          settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount))..activeSwaps = [ofSavings],
          balances: oneTokenEach,
        ),
      );
      container.listen(accountSwapsProvider(mainAccount.accountId), (_, _) {});
      await tester.pump(const Duration(milliseconds: 20));
      expect(container.read(accountSwapsProvider(mainAccount.accountId)), isEmpty);

      loaded.complete(const [mainAccount, savingsAccount]);
      await tester.pump(const Duration(milliseconds: 20));
      expect(container.read(accountSwapsProvider(mainAccount.accountId)), isEmpty);
      expect(container.read(accountSwapsProvider(savingsAccount.accountId)).map((s) => s.id), [ofSavings.id]);

      await close(tester, container);
    });

    testWidgets('a swap stays open while it is followed, and is no longer once it is put away, whatever else is', (
      tester,
    ) async {
      final first = fakeActiveSwap();
      final second = fakeActiveSwap(depositAddress: otherAddress);
      final container = await following(tester, [first, second]);

      container.read(openedActivityProvider.notifier).open(OpenedSwap(first.id));
      expect(container.read(openedActivityViewProvider), OpenedSwap(first.id));

      await container.read(activeSwapsProvider.notifier).remove(second.id);
      expect(container.read(openedActivityViewProvider), OpenedSwap(first.id));

      container.read(openedActivityProvider.notifier).open(OpenedSwap(second.id));
      expect(container.read(openedActivityViewProvider), isNull, reason: 'it was put away');

      container.read(openedActivityProvider.notifier).open(OpenedSwap(first.id));
      await container.read(activeSwapsProvider.notifier).remove(first.id);
      expect(container.read(openedActivityViewProvider), isNull);

      await close(tester, container);
    });

    testWidgets('a swap that is not followed is not open', (tester) async {
      final container = await following(tester, const []);

      container.read(openedActivityProvider.notifier).open(const OpenedSwap(swapDepositAddress));
      expect(container.read(openedActivityViewProvider), isNull);

      await close(tester, container);
    });
  });

  testWidgets('an Encrypted send is in progress until it settles, and once opened is followed there by its hash', (
    tester,
  ) async {
    var history = <TransactionEvent>[];
    final container = ProviderContainer(
      overrides: [
        ...shellOverrides(
          accounts: const [mainAccount, encryptedAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(encryptedAccount)),
          balances: oneTokenEach,
        ),
        encryptedHistoryProvider.overrideWith((ref, walletIndex) => AsyncValue.data(history)),
      ],
    );
    container.listen(activityViewProvider, (_, _) {});
    container.listen(openedActivityViewProvider, (_, _) {});
    final sends = container.read(pendingEncryptedSendsProvider.notifier);
    final id = sends.add(
      walletIndex: encryptedAccount.walletIndex,
      accountId: encryptedAccount.accountId,
      recipient: 'qzBob',
      amount: oneToken,
      fee: FakeSendChain.usualFee,
    );
    sends
      ..handedOver(id, '0xsent')
      ..end(id, txHashes: const ['0xsent'], amount: oneToken, fee: FakeSendChain.usualFee);
    for (var i = 0; i < 100 && container.read(activityViewProvider).value == null; i++) {
      await tester.pump();
    }

    final sending = container.read(activityViewProvider).requireValue;
    expect(sending.inProgress.map((tx) => tx.id), [id]);
    expect(sending.settled, isEmpty);
    container.read(openedActivityProvider.notifier).open(OpenedTransaction(sending.inProgress.single));

    history = [
      WormholeTransferEvent(
        id: '0xsent',
        from: encryptedAccount.accountId,
        to: 'qzBob',
        amount: oneToken,
        timestamp: DateTime.now(),
        fee: FakeSendChain.usualFee,
        extrinsicHash: '0xsent',
        blockNumber: 1,
        batches: [
          WormholeSendBatch(
            extrinsicId: '0xsent',
            blockHeight: 1,
            timestamp: DateTime.now(),
            inputs: const [],
            sentToken: oneToken,
            changeToken: BigInt.zero,
            feeToken: FakeSendChain.usualFee,
          ),
        ],
      ),
    ];
    container.invalidate(encryptedHistoryProvider);
    await tester.pump();

    final settled = container.read(activityViewProvider).requireValue;
    expect(settled.inProgress, isEmpty);
    expect(settled.settled.map((tx) => tx.id), ['0xsent']);
    expect(container.read(openedActivityViewProvider)?.id, '0xsent');
    // Inside the test, so nothing it started is still waiting when it ends.
    container.dispose();
    await tester.pump(const Duration(minutes: 1));
  });

  testWidgets('rows are kept over a reload only for their own account: one still loading shows as loading', (
    tester,
  ) async {
    final chain = FakeSendChain()
      ..historyPages = [
        [
          TransferEvent(
            id: 'main-tx',
            from: 'qzMain',
            to: 'qzBob',
            amount: oneToken,
            timestamp: DateTime.now(),
            fee: FakeSendChain.usualFee,
            extrinsicHash: '0xmain-tx',
            blockNumber: 1,
            blockHash: '0xblock',
          ),
        ],
      ];
    final container = ProviderContainer(
      overrides: shellOverrides(
        accounts: const [mainAccount, savingsAccount],
        settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
        balances: oneTokenEach,
        chain: chain,
      ),
    );
    container.listen(activityViewProvider, (_, _) {});
    for (var i = 0; i < 100 && container.read(activityViewProvider).value == null; i++) {
      await tester.pump();
    }
    expect(container.read(activityViewProvider).value?.settled.map((tx) => tx.id), ['main-tx']);

    chain.holdHistory = Completer<void>();
    await container.read(activeAccountProvider.notifier).setActiveAccount(const RegularAccount(savingsAccount));
    await tester.pump();

    final view = container.read(activityViewProvider);
    expect(view.isLoading, isTrue);
    expect(view.hasValue, isFalse, reason: "Main's rows are not Savings'");

    chain.holdHistory!.complete();
    await tester.pump();
    // Inside the test, so nothing it started is still waiting when it ends.
    container.dispose();
    await tester.pump(const Duration(minutes: 1));
  });
}
