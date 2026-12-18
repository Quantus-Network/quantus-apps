import 'dart:async';

import 'package:clock/clock.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/combined_transactions_list.dart';
import 'package:resonance_network_wallet/shared/constants/e2e_keys.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:resonance_network_wallet/v2/screens/home/backup_reminder_banner.dart';
import 'package:wallet_core/swap/swap_progress.dart';
import 'package:wallet_core/models/fiat_currency.dart';
import 'package:wallet_core/providers/active_account_transactions_provider.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/connectivity_provider.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:resonance_network_wallet/providers/local_auth_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/route_intent_providers.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/exchange_rate_service.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/open_accounts_management_button.dart';
import 'package:resonance_network_wallet/v2/screens/home/home_screen.dart';
import 'package:resonance_network_wallet/v2/screens/send/input_amount_screen.dart';
import 'package:resonance_network_wallet/v2/screens/send/select_recipient_screen.dart';
import 'package:wallet_core/providers/keystone_sign_cache.dart';
import 'package:wallet_core/send/multisig_propose_strategy.dart';
import 'package:wallet_core/send/regular_send_strategy.dart';
import 'package:resonance_network_wallet/v2/screens/send/send_providers.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_activity_row.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_progress.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_progress_screen.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_screen.dart';

import '../extensions.dart';
import '../fakes.dart';

class _AccountsNeverLoad extends Fake implements AccountsService {
  @override
  Future<List<Account>> getAccounts() => Completer<List<Account>>().future;
}

void main() {
  Future<ProviderContainer> pumpHome(
    WidgetTester tester, {
    required FakeSettingsService settings,
    required TestLocalAuthController auth,
    bool geoNearAllowed = true,
    BigInt Function()? walletBalance,
    AsyncValue<CombinedTransactionsList>? activity,
    AccountsNotifier Function()? accounts,
  }) async {
    await tester.pumpApp(
      const HomeScreen(),
      overrides: [
        settingsServiceProvider.overrideWithValue(settings),
        localAuthProvider.overrideWith((ref) => auth),
        isOnlineProvider.overrideWith((ref) => true),
        activeAccountTransactionsProvider.overrideWith(
          (ref, filter) => activity ?? AsyncValue.data(CombinedTransactionsList.empty),
        ),
        balanceProvider.overrideWithValue(AsyncValue.data(BigInt.from(10).pow(15))),
        balanceProviderFamily.overrideWith((ref, accountId) async => walletBalance?.call() ?? BigInt.from(10).pow(15)),
        balanceDisplayProvider.overrideWithValue(
          const AsyncValue.data(
            CurrencyDisplayState(primaryAmount: '10', secondaryAmount: '10', selectedFiat: FiatCurrency.usd),
          ),
        ),
        if (accounts != null) accountsProvider.overrideWith((_) => accounts()),
        if (walletBalance != null) ...[
          accountsProvider.overrideWith(
            (_) => AccountsNotifier(AccountsService(), initialAccounts: [settings.activeAccount!.account as Account]),
          ),
          tokenUsdPriceProvider.overrideWith((_) => const Stream.empty()),
        ] else
          backupReminderProvider.overrideWithValue(null),
        exchangeRateServiceProvider.overrideWithValue(ExchangeRateService(rates: {})),
        balancesServiceProvider.overrideWithValue(FakeBalancesService()),
        substrateServiceProvider.overrideWithValue(FakeSubstrateService()),
        remoteConfigProvider.overrideWith((ref) {
          final config = RemoteConfigModel.fromJson({'geoNearAllowed': geoNearAllowed});
          return RemoteConfigNotifier(FakeRemoteConfigService(config, remote: config));
        }),
      ],
    );
    // Let the active account and multisig list finish their async load, then
    // the remote config sync.
    await tester.pump();
    await tester.pump();
    return ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
  }

  /// A swap out of [account] into USDC, as the app follows it, [age] old;
  /// [byHand], a swap into QTC whose deposit is still to be sent.
  ActiveSwap swapOf(
    Account account,
    SwapStatus status, {
    Duration age = const Duration(minutes: 3, seconds: 7),
    bool byHand = false,
    String depositAddress = 'qzdeposit',
  }) {
    const usdc = SwapToken(assetId: 'nep141:usdc.omft.near', symbol: 'USDC', network: 'ETH', decimals: 6, usdPrice: 1);
    const qtc = SwapToken(
      assetId: 'nep141:qtc.omft.near',
      symbol: 'QTC',
      network: SwapToken.quantusNetwork,
      decimals: AppConstants.decimals,
      usdPrice: 0.1,
      isQuantus: true,
    );
    final now = clock.now();
    return ActiveSwap(
      order: SwapOrder(
        quote: SwapQuote(
          fromToken: qtc,
          toToken: usdc,
          amountIn: BigInt.from(10).pow(AppConstants.decimals),
          minAmountIn: BigInt.from(10).pow(AppConstants.decimals),
          amountOut: BigInt.from(100000),
          minAmountOut: BigInt.from(99000),
          amountInUsd: 0.1,
          amountOutUsd: 0.1,
          slippageBps: 100,
          refundAddress: account.accountId,
          recipient: '0xrecipient',
          deadline: now.add(const Duration(minutes: 20)),
          timeEstimate: const Duration(minutes: 1),
          correlationId: 'c',
          signature: 's',
          depositAddress: depositAddress,
        ),
        status: status,
      ),
      accountId: account.accountId,
      accountName: account.name,
      startedAt: now.subtract(age),
      settledAt: status.isFinal ? now : null,
      depositByHand: byHand,
      depositTxHash: byHand ? null : '0xtx',
    );
  }

  FakeSettingsService settingsFollowing(Account account, ActiveSwap swap) =>
      FakeSettingsService(activeAccount: RegularAccount(account), activeSwaps: [swap]);

  Color dotColor(WidgetTester tester, int index) {
    final dots = find.descendant(of: find.byType(SwapProgressDots), matching: find.byType(Container));
    return (tester.widget<Container>(dots.at(index)).decoration as BoxDecoration).color!;
  }

  testWidgets('an incoming balance keeps the swap open and leaves its reminder on Home', (tester) async {
    final account = makeAccount(1);
    var balance = BigInt.zero;
    final container = await pumpHome(
      tester,
      settings: settingsFollowing(account, swapOf(account, SwapStatus.processing)),
      auth: TestLocalAuthController(authenticated: true),
      walletBalance: () => balance,
    );
    for (final control in [
      find.byKey(const Key(E2EKeys.homeSettingsButton)),
      find.text('Nudge Testing'),
      find.text('Balance exceeds 100 QTC for the first time'),
    ]) {
      await tester.ensureVisible(control);
      await tester.pumpAndSettle();
      await tester.tap(control);
      await tester.pumpAndSettle();
    }
    expect(find.text('Is your recovery phrase backed up?'), findsOneWidget);
    expect(container.read(backupReminderProvider), isNull);
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byType(AppBackButton));
      await tester.pumpAndSettle();
    }
    expect(container.read(backupReminderProvider), isNull);
    expect(find.byType(BackupReminderBanner), findsNothing);
    await tester.tap(find.text('Swapping'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SwapProgressScreen), findsOneWidget);
    balance = BigInt.one;
    expect(await container.refresh(balanceProviderFamily(account.accountId).future), balance);
    await tester.pump();
    expect(find.byType(SwapProgressScreen), findsOneWidget);
    expect(find.byType(BackupReminderBanner), findsNothing);
    Navigator.of(tester.element(find.byType(SwapProgressScreen))).pop();
    await tester.pumpAndSettle();
    expect(container.read(backupReminderProvider)?.simulated, isFalse);
    expect(find.text('Back up your recovery phrase'), findsOneWidget);
  });

  testWidgets('a swap whose deposit is with 1Click is pinned above the activity and opens from there', (tester) async {
    final account = makeAccount(1);
    final settings = settingsFollowing(account, swapOf(account, SwapStatus.processing));
    await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

    expect(find.text('1 QTC → 0.1 USDC'), findsOneWidget);
    expect(find.text('Swapping'), findsOneWidget);
    expect(find.text('3:07'), findsOneWidget);
    final colors = tester.element(find.byType(SwapActivityRows)).colorsV3;
    expect(
      [for (var i = 0; i < swapStepCount; i++) dotColor(tester, i)],
      [colors.semanticSage, colors.semanticSage, colors.semanticSage, colors.bgSurface2],
    );

    await tester.pump(const Duration(seconds: 1));
    expect(find.text('3:08'), findsOneWidget);

    await tester.tap(find.text('3:08'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SwapProgressScreen), findsOneWidget);
    expect(find.byType(SwapScreen), findsNothing);
  });

  testWidgets('a swap whose deposit by hand was never sent is dropped at launch, and the swap button opens the form', (
    tester,
  ) async {
    final account = makeAccount(1);
    final settings = settingsFollowing(account, swapOf(account, SwapStatus.pendingDeposit, byHand: true));
    final container = await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

    expect(find.byType(SwapProgressDots), findsNothing);
    expect(container.read(activeSwapsProvider), isEmpty);
    expect(settings.activeSwaps, isEmpty);
    await tester.tap(find.text('Swap'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SwapScreen), findsOneWidget);
  });

  testWidgets('a settled swap stays pinned until it is opened', (tester) async {
    final account = makeAccount(1);
    final settings = settingsFollowing(account, swapOf(account, SwapStatus.refunded));
    await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

    expect(find.text('Swap Failed'), findsOneWidget);
    expect(find.text('3:07'), findsOneWidget);
    expect(dotColor(tester, 2), tester.element(find.byType(SwapActivityRows)).colorsV3.semanticEmber);

    await tester.tap(find.text('3:07'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SwapProgressScreen), findsOneWidget);
    await tester.tap(find.byType(AppBackButton));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(SwapProgressDots), findsNothing);
  });

  testWidgets('every followed swap is pinned, newest first', (tester) async {
    final account = makeAccount(1);
    final settings = FakeSettingsService(
      activeAccount: RegularAccount(account),
      activeSwaps: [
        swapOf(account, SwapStatus.processing),
        swapOf(account, SwapStatus.knownDepositTx, depositAddress: 'qzlater'),
      ],
    );
    await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

    expect(find.byType(SwapProgressDots), findsNWidgets(2));
    expect(
      tester.getTopLeft(find.text('Confirming on Quantus')).dy,
      lessThan(tester.getTopLeft(find.text('Swapping')).dy),
    );
  });

  testWidgets('a tap on the lock-screen card opens the swap it shows, once', (tester) async {
    final account = makeAccount(1);
    final settings = FakeSettingsService(
      activeAccount: RegularAccount(account),
      activeSwaps: [
        swapOf(account, SwapStatus.processing),
        swapOf(account, SwapStatus.refunded, depositAddress: 'qzlater'),
      ],
    );
    final container = await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

    for (var tap = 0; tap < 2; tap++) {
      container.read(swapProgressIntentProvider.notifier).state = true;
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }
    expect(tester.widget<SwapProgressScreen>(find.byType(SwapProgressScreen)).swapId, 'qzdeposit');
    expect(container.read(swapProgressIntentProvider), isFalse);
  });

  testWidgets('a swap whose hand deposit 1Click has seen is pinned, on a multisig home too', (tester) async {
    final account = makeAccount(1);
    final settings = settingsFollowing(account, swapOf(account, SwapStatus.knownDepositTx, byHand: true))
      ..activeAccount = MultisigDisplayAccount(makeMultisigAccount())
      ..multisigs = [makeMultisigAccount()];
    await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

    expect(find.text('1 QTC → 0.1 USDC'), findsOneWidget);
    expect(find.text('Confirming on Quantus'), findsOneWidget);
    await tester.tap(find.text('3:07'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(SwapProgressScreen), findsOneWidget);
  });

  final feeds = <(String, AsyncValue<CombinedTransactionsList>)>[
    ('fails', AsyncValue.error(StateError('indexer down'), StackTrace.empty)),
    ('is still loading', const AsyncValue.loading()),
  ];
  for (final (state, feed) in feeds) {
    for (final multisig in [false, true]) {
      testWidgets(
        'a followed swap is pinned on a ${multisig ? 'multisig' : 'regular'} home while the activity $state',
        (tester) async {
          final account = makeAccount(1);
          final settings = settingsFollowing(account, swapOf(account, SwapStatus.processing));
          if (multisig) {
            settings
              ..activeAccount = MultisigDisplayAccount(makeMultisigAccount())
              ..multisigs = [makeMultisigAccount()];
          }
          await pumpHome(
            tester,
            settings: settings,
            auth: TestLocalAuthController(authenticated: true),
            activity: feed,
          );

          expect(find.text('Swapping'), findsOneWidget);
          expect(find.text('Error loading transactions'), state == 'fails' ? findsOneWidget : findsNothing);
          await tester.tap(find.text('3:07'));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 400));
          expect(find.byType(SwapProgressScreen), findsOneWidget);
        },
      );
    }
  }

  // The swap being followed belongs to the wallet, not the selected account:
  // it shows and opens from any home, while only an account with a key here
  // may start the next one.
  final entrusted = EntrustedAccount(
    parentAccountId: makeAccount(1).accountId,
    index: 0,
    name: 'Entrusted',
    accountId: 'qzentrusted${'x' * 40}',
  );
  for (final (kind, active) in [
    ('multisig', MultisigDisplayAccount(makeMultisigAccount())),
    ('entrusted', EntrustedDisplayAccount(entrusted)),
  ]) {
    testWidgets('a swap being followed shows on a $kind home and opens, though no swap can start there', (
      tester,
    ) async {
      final account = makeAccount(1);
      final settings = settingsFollowing(account, swapOf(account, SwapStatus.failed))
        ..activeAccount = active
        ..multisigs = [makeMultisigAccount()];
      await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

      expect(find.text('Send'), findsNothing);
      expect(find.text('Propose'), kind == 'multisig' ? findsOneWidget : findsNothing);
      expect(find.text('Swap Failed'), findsOneWidget);
      expect(find.text('Swap'), findsNothing);

      await tester.tap(find.text('3:07'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(SwapProgressScreen), findsOneWidget);
      QuantusButton button(String label) =>
          tester.widget<QuantusButton>(find.ancestor(of: find.text(label), matching: find.byType(QuantusButton)));
      expect(button('Start a New Swap').isDisabled, isTrue);
      expect(button('Support with this swap').isDisabled, isFalse);

      await tester.tap(find.byType(AppBackButton));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SwapProgressScreen), findsNothing);
      expect(find.byType(SwapProgressDots), findsNothing);
    });
  }

  for (final geoNearAllowed in [true, false]) {
    testWidgets('home actions show receive and send, and swap when the location allows NEAR is $geoNearAllowed', (
      tester,
    ) async {
      final settings = FakeSettingsService(activeAccount: RegularAccount(makeAccount(1)));
      final auth = TestLocalAuthController(authenticated: true);
      await pumpHome(tester, settings: settings, auth: auth, geoNearAllowed: geoNearAllowed);

      expect(find.text('Receive'), findsOneWidget);
      expect(find.text('Send'), findsOneWidget);
      expect(find.text('Swap'), geoNearAllowed ? findsOneWidget : findsNothing);
    });
  }

  testWidgets('intent arriving while locked stays queued and drains on unlock', (tester) async {
    final settings = FakeSettingsService(activeAccount: RegularAccount(makeAccount(1)));
    final auth = TestLocalAuthController(authenticated: false);
    final container = await pumpHome(tester, settings: settings, auth: auth);

    container.read(proposalIntentProvider.notifier).state = const ProposalIntent(
      multisigAddress: 'unknown-msig',
      proposalId: 1,
    );
    await tester.pump();
    expect(container.read(proposalIntentProvider), isNotNull);

    auth.setAuthenticated(true);
    await tester.pump();
    expect(container.read(proposalIntentProvider), isNull);
  });

  testWidgets('payment intent queued while locked opens the send flow bound to the active account on unlock', (
    tester,
  ) async {
    final active = makeAccount(1);
    final settings = FakeSettingsService(activeAccount: RegularAccount(active));
    final auth = TestLocalAuthController(authenticated: false);
    final container = await pumpHome(tester, settings: settings, auth: auth);

    // A cached QR from an earlier flow must not survive into the new session.
    container
        .read(keystoneSignCacheProvider.notifier)
        .store(
          key: KeystoneSignCacheKey.fromSendParams(
            accountId: active.accountId,
            recipientAddress: makeAccount(9).accountId,
            amount: BigInt.one,
          ),
          unsignedData: makeUnsignedTransactionData(),
          urParts: const ['ur:part'],
        );

    container.read(paymentIntentProvider.notifier).state = PaymentIntent(to: makeAccount(9).accountId, amount: '1.5');
    await tester.pump();
    expect(find.byType(InputAmountScreen), findsNothing);
    expect(container.read(paymentIntentProvider), isNotNull);

    auth.setAuthenticated(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(container.read(paymentIntentProvider), isNull);
    expect(find.byType(InputAmountScreen), findsOneWidget);
    final screen = tester.widget<InputAmountScreen>(find.byType(InputAmountScreen));
    expect((screen.strategy as RegularSendStrategy).account.accountId, active.accountId);
    expect(container.read(sendFlowActiveProvider), isTrue);
    expect(container.read(keystoneSignCacheProvider), isNull);
  });

  testWidgets('payment intent stays queued until the visual lock clears', (tester) async {
    final active = makeAccount(1);
    final settings = FakeSettingsService(activeAccount: RegularAccount(active));
    final auth = TestLocalAuthController(authenticated: true)..setVisuallyLocked(true);
    final container = await pumpHome(tester, settings: settings, auth: auth);

    container.read(paymentIntentProvider.notifier).state = PaymentIntent(to: makeAccount(9).accountId, amount: '1.5');
    await tester.pump();

    expect(container.read(paymentIntentProvider), isNotNull);
    expect(find.byType(InputAmountScreen), findsNothing);

    auth.setVisuallyLocked(false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(container.read(paymentIntentProvider), isNull);
    expect(find.byType(InputAmountScreen), findsOneWidget);
    expect(container.read(sendFlowActiveProvider), isTrue);
  });

  testWidgets('intent arriving during a send flow is dropped', (tester) async {
    final settings = FakeSettingsService(activeAccount: RegularAccount(makeAccount(1)));
    final auth = TestLocalAuthController(authenticated: true);
    final container = await pumpHome(tester, settings: settings, auth: auth);

    container.read(paymentIntentProvider.notifier).state = PaymentIntent(to: makeAccount(9).accountId, amount: '1.5');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(InputAmountScreen), findsOneWidget);
    expect(container.read(sendFlowActiveProvider), isTrue);

    container.read(proposalIntentProvider.notifier).state = const ProposalIntent(
      multisigAddress: 'unknown-msig',
      proposalId: 7,
    );
    await tester.pump();
    expect(container.read(proposalIntentProvider), isNull);

    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.byType(InputAmountScreen), findsNothing);
    expect(container.read(sendFlowActiveProvider), isFalse);
  });

  group('Propose on a multisig home', () {
    final member = makeAccount(1);
    final other = makeAccount(2);
    final msig = makeMultisigAccount().copyWith(signers: [member.accountId, other.accountId]);
    AccountsNotifier holding(List<Account> accounts) => AccountsNotifier(AccountsService(), initialAccounts: accounts);

    Future<void> pumpMultisigHome(WidgetTester tester, AccountsNotifier Function() accounts) => pumpHome(
      tester,
      settings: FakeSettingsService(activeAccount: MultisigDisplayAccount(msig), multisigs: [msig]),
      auth: TestLocalAuthController(authenticated: true),
      accounts: accounts,
    );

    Future<void> tapPropose(WidgetTester tester) async {
      await tester.tap(find.text('Propose'), warnIfMissed: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    bool proposeDisabled(WidgetTester tester) =>
        tester.widget<ActionCard>(find.widgetWithText(ActionCard, 'Propose')).isDisabled;

    testWidgets('with no signer left in the app it is disabled and the home says why', (tester) async {
      await pumpMultisigHome(
        tester,
        () => holding([makeAccount(3), makeAccount(2, accountType: AccountType.encrypted)]),
      );

      expect(proposeDisabled(tester), isTrue);
      expect(find.text('View only'), findsOneWidget);
      expect(
        find.text(
          'No account in this app can sign for this multisig. Add one of its signer accounts to propose transfers.',
        ),
        findsOneWidget,
      );
      await tapPropose(tester);
      expect(find.byType(SelectRecipientScreen), findsNothing);
    });

    testWidgets('with its member gone, another signer in the app proposes', (tester) async {
      await pumpMultisigHome(tester, () => holding([other]));

      expect(proposeDisabled(tester), isFalse);
      expect(find.text('View only'), findsNothing);
      await tapPropose(tester);
      final screen = tester.widget<SelectRecipientScreen>(find.byType(SelectRecipientScreen));
      expect((screen.strategy as MultisigProposeStrategy).proposerId, other.accountId);
    });

    testWidgets('with its member in the app, the member proposes', (tester) async {
      await pumpMultisigHome(tester, () => holding([other, member]));

      expect(find.text('View only'), findsNothing);
      await tapPropose(tester);
      final screen = tester.widget<SelectRecipientScreen>(find.byType(SelectRecipientScreen));
      expect((screen.strategy as MultisigProposeStrategy).proposerId, member.accountId);
    });

    testWidgets('while the accounts load it is not disabled, says nothing, and opens nothing', (tester) async {
      await pumpMultisigHome(tester, () => AccountsNotifier(_AccountsNeverLoad()));

      expect(proposeDisabled(tester), isFalse);
      expect(find.text('View only'), findsNothing);
      await tapPropose(tester);
      expect(find.byType(SelectRecipientScreen), findsNothing);
    });
  });

  group('top bar', () {
    testWidgets('the account pill names the active account and offers the switcher caret', (tester) async {
      final account = makeAccount(1);
      final settings = FakeSettingsService(activeAccount: RegularAccount(account));
      await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

      final pill = find.byType(OpenAccountsManagementButton);
      expect(find.descendant(of: pill, matching: find.text(account.name)), findsOneWidget);
      expect(
        find.descendant(
          of: pill,
          matching: find.byWidgetPredicate((w) => w is QuantusIcon && w.icon == QuantusIcons.caretUpDown),
        ),
        findsOneWidget,
      );
    });

    for (final width in [375.0, 390.0]) {
      testWidgets('a long account name shrinks the pill instead of overflowing at ${width.toInt()}px', (tester) async {
        tester.view.physicalSize = Size(width * 2, 1334);
        tester.view.devicePixelRatio = 2.0;
        addTearDown(tester.view.reset);

        final account = makeAccount(1).copyWith(name: 'My long savings account');
        final settings = FakeSettingsService(activeAccount: RegularAccount(account));
        await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

        expect(tester.takeException(), isNull);
        expect(find.text('My long savings account'), findsOneWidget);
        final pill = tester.getRect(find.byType(OpenAccountsManagementButton));
        final gear = tester.getRect(find.byWidgetPredicate((w) => w is QuantusIcon && w.icon == QuantusIcons.gear));
        expect(pill.right, lessThanOrEqualTo(gear.left));
        expect(gear.right, lessThanOrEqualTo(width - 24));
      });
    }

    testWidgets('the eye hides the balance and turns into a crossed eye', (tester) async {
      final settings = FakeSettingsService(activeAccount: RegularAccount(makeAccount(1)));
      await pumpHome(tester, settings: settings, auth: TestLocalAuthController(authenticated: true));

      Finder glyph(QuantusIcons icon) => find.byWidgetPredicate((w) => w is QuantusIcon && w.icon == icon);
      expect(glyph(QuantusIcons.eye), findsOneWidget);
      expect(glyph(QuantusIcons.gear), findsOneWidget);
      expect(find.text('1,250'), findsNothing);
      expect(find.text('10'), findsOneWidget);

      await tester.tap(glyph(QuantusIcons.eye));
      await tester.pump();
      expect(glyph(QuantusIcons.eyeSlash), findsOneWidget);
      expect(find.text('10'), findsNothing);
    });
  });
}
