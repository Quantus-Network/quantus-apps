import 'package:clock/clock.dart';
import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:resonance_network_wallet/v2/components/dotted_border.dart';
import 'package:resonance_network_wallet/v2/components/shared_address_action_sheet.dart';
import 'package:wallet_core/services/global_history_polling_service.dart';
import 'package:resonance_network_wallet/services/swap_live_activity.dart';
import 'package:resonance_network_wallet/services/telemetry_service.dart';
import 'package:resonance_network_wallet/shared/constants/e2e_keys.dart';
import 'package:wallet_core/utils/account_utils.dart';
import 'package:wallet_core/utils/multisig_local_signers.dart';
import 'package:resonance_network_wallet/v2/components/amount_display_with_conversion.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/open_accounts_management_button.dart';
import 'package:resonance_network_wallet/v2/screens/activity/transaction_detail_sheet.dart';
import 'package:resonance_network_wallet/v2/screens/receive/receive_screen.dart';
import 'package:resonance_network_wallet/v2/screens/multisig/multisig_activity_section.dart';
import 'package:resonance_network_wallet/v2/screens/multisig/multisig_proposal_detail_sheet.dart';
import 'package:wallet_core/send/encrypted_send_strategy.dart';
import 'package:resonance_network_wallet/v2/screens/send/input_amount_screen.dart';
import 'package:wallet_core/send/multisig_propose_strategy.dart';
import 'package:wallet_core/send/regular_send_strategy.dart';
import 'package:resonance_network_wallet/v2/screens/send/select_recipient_screen.dart';
import 'package:wallet_core/send/send_strategy.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_screen.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_progress_screen.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_screen.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/active_account_transactions_provider.dart';
import 'package:resonance_network_wallet/providers/local_auth_provider.dart';
import 'package:wallet_core/providers/multisig_providers.dart';
import 'package:wallet_core/providers/route_intent_providers.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/v2/screens/send/send_providers.dart';
import 'package:resonance_network_wallet/v2/components/global_toast_listener.dart';
import 'package:resonance_network_wallet/v2/screens/home/activity_section.dart';
import 'package:resonance_network_wallet/v2/screens/home/backup_reminder_banner.dart';
import 'package:resonance_network_wallet/v2/screens/home/encrypted_sync_banner.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  @override
  void initState() {
    super.initState();

    ref.listenManual<TransactionEvent?>(transactionIntentProvider, _onTransactionIntent);
    ref.listenManual<PaymentIntent?>(paymentIntentProvider, _onPaymentIntent);
    ref.listenManual<String?>(sharedAccountIntentProvider, _onSharedIntent);
    ref.listenManual<ProposalIntent?>(proposalIntentProvider, _onProposalIntent);
    ref.listenManual<bool>(swapProgressIntentProvider, _onSwapProgressIntent);
    ref.listenManual<AsyncValue<DisplayAccount?>>(activeAccountProvider, (_, async) {
      if (async.value == null) return;
      // Accounts may still be loading when an intent arrives on a cold start;
      // retry once they are available.
      _drainPendingIntents();
    });
    // Multisig accounts may still be loading when a proposal intent arrives on a
    // cold start; retry once they are available.
    ref.listenManual<AsyncValue<List<MultisigAccount>>>(multisigAccountsProvider, (_, async) {
      if (async.value == null) return;
      _onProposalIntent(null, ref.read(proposalIntentProvider));
    });
    // Intents are only consumed while unlocked: anything arriving beneath the
    // lock overlay stays queued in its provider and is drained after unlock.
    ref.listenManual<LocalAuthState>(localAuthProvider, (prev, next) {
      if (_isAuthStateUnlocked(next) && (prev == null || !_isAuthStateUnlocked(prev))) {
        _drainPendingIntents();
      }
    });

    Future.microtask(_drainPendingIntents);
  }

  bool _isAuthStateUnlocked(LocalAuthState auth) => auth.isAuthenticated && !auth.isVisuallyLocked;

  bool get _isUnlocked => _isAuthStateUnlocked(ref.read(localAuthProvider));

  /// A send in flight must never be interrupted: intents that would start
  /// another flow or switch the active account are dropped, not queued.
  bool _consumeIfSendInFlight<T>(StateProvider<T?> provider, String label) {
    if (!ref.read(sendFlowActiveProvider)) return false;
    ref.read(provider.notifier).state = null;
    quantusPrint('$label intent ignored: send flow active');
    return true;
  }

  void _drainPendingIntents() {
    if (!mounted) return;
    _onTransactionIntent(null, ref.read(transactionIntentProvider));
    _onPaymentIntent(null, ref.read(paymentIntentProvider));
    _onSharedIntent(null, ref.read(sharedAccountIntentProvider));
    _onProposalIntent(null, ref.read(proposalIntentProvider));
    _onSwapProgressIntent(null, ref.read(swapProgressIntentProvider));
  }

  void _onSwapProgressIntent(bool? _, bool open) {
    if (!open || !mounted || !_isUnlocked) return;
    if (ref.read(sendFlowActiveProvider)) {
      ref.read(swapProgressIntentProvider.notifier).state = false;
      quantusPrint('swap progress intent ignored: send flow active');
      return;
    }
    ref.read(swapProgressIntentProvider.notifier).state = false;
    final swap = swapOnCard(ref.read(activeSwapsProvider), clock.now());
    if (swap == null) return;
    final navigator = Navigator.of(context);
    var topIsSwap = false;
    navigator.popUntil((route) {
      topIsSwap = route.settings.name == SwapProgressScreen.routeName && route.settings.arguments == swap.id;
      return true;
    });
    if (topIsSwap) return;
    final active = ref.read(activeAccountProvider).value;
    navigator.push(SwapProgressScreen.route(swap.id, account: active is RegularAccount ? active.account : null));
  }

  void _onTransactionIntent(TransactionEvent? _, TransactionEvent? transaction) {
    if (transaction == null || !mounted || !_isUnlocked) return;
    final active = ref.read(activeAccountProvider).value;
    if (active == null) return;
    ref.read(transactionIntentProvider.notifier).state = null;

    showTransactionDetailSheet(context, transaction, active.account.accountId);
  }

  void _onPaymentIntent(PaymentIntent? _, PaymentIntent? payment) {
    if (payment == null || !mounted || !_isUnlocked) return;
    if (_consumeIfSendInFlight(paymentIntentProvider, 'payment')) return;
    final active = ref.read(activeAccountProvider).value;
    // Still loading — the activeAccountProvider listener will retry.
    if (active == null) return;
    ref.read(paymentIntentProvider.notifier).state = null;
    if (active is! RegularAccount) {
      quantusPrint('payment intent: active account cannot send regular transfers');
      context.showWarningToaster(message: ref.read(l10nProvider).sendRegularAccountRequired);
      return;
    }

    final strategy = RegularSendStrategy(account: active.account);
    startSendFlow(
      context,
      strategy: strategy,
      screen: InputAmountScreen(
        strategy: strategy,
        recipientAddress: payment.to,
        initialAmount: payment.amount,
        isPayMode: true,
      ),
    );
  }

  void _onSharedIntent(String? _, String? shared) {
    if (shared == null || !mounted || !_isUnlocked) return;
    if (_consumeIfSendInFlight(sharedAccountIntentProvider, 'shared account')) return;
    ref.read(sharedAccountIntentProvider.notifier).state = null;

    showSharedAddressActionSheet(context, shared);
  }

  /// Handles a proposal push notification tap: selects the owning multisig as
  /// the active account, then opens the detail sheet immediately. The sheet
  /// shows a loader while it resolves the proposal by id.
  Future<void> _onProposalIntent(ProposalIntent? _, ProposalIntent? intent) async {
    if (intent == null || !mounted || !_isUnlocked) return;
    if (_consumeIfSendInFlight(proposalIntentProvider, 'proposal')) return;

    final multisigAccounts = ref.read(multisigAccountsProvider).value;
    // Still loading — the multisigAccountsProvider listener will retry.
    if (multisigAccounts == null) return;

    final msig = multisigAccounts.firstWhereOrNull((m) => m.accountId == intent.multisigAddress);
    // The intent is consumed regardless: a missing multisig is not recoverable
    // by waiting, and we don't want to retry a malformed payload.
    ref.read(proposalIntentProvider.notifier).state = null;
    if (msig == null) {
      quantusPrint('proposal intent: no local multisig for ${intent.multisigAddress}');
      return;
    }

    await ref.read(activeAccountProvider.notifier).setActiveAccount(MultisigDisplayAccount(msig));
    if (!mounted) return;

    showMultisigProposalDetailSheetById(context, msig: msig, proposalId: intent.proposalId);
  }

  Future<void> _refresh() async {
    try {
      await ref.read(globalHistoryPollingServiceProvider).triggerManualRefresh();
    } catch (e) {
      quantusPrint('home refresh error: $e');
      TelemetryService().sendError('Home refresh failed', error: e);
    }
  }

  Future<void> _toggleBalanceHidden() async {
    final notifier = ref.read(isBalanceHiddenProvider.notifier);
    await notifier.setIsBalanceHidden(!ref.read(isBalanceHiddenProvider));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final accountAsync = ref.watch(activeAccountProvider);
    final txAsync = ref.watch(activeAccountTransactionsProvider(TransactionFilter.all));
    final isBalanceHidden = ref.watch(isBalanceHiddenProvider);
    // Watched before the account is known, so swaps saved on the device are
    // picked up and polled again whichever account is selected.
    ref.watch(activeSwapsProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return GlobalToastListener(
      key: const Key(E2EKeys.homeScreen),
      child: accountAsync.when(
        loading: () => const ScaffoldBase(mainContent: Center(child: Loader())),
        error: (e, _) => ScaffoldBase(
          mainContent: Center(
            child: Text(l10n.homeError(e.toString()), style: text.caption.copyWith(color: colors.semanticEmber)),
          ),
        ),
        data: (active) {
          if (active == null) {
            return ScaffoldBase(
              mainContent: Center(
                child: Text(l10n.homeNoActiveAccount, style: text.body.copyWith(color: colors.textMuted)),
              ),
            );
          }
          return ScaffoldBase.refreshable(
            onRefresh: _refresh,
            slivers: [
              _buildContent(active, colors, text, l10n, isBalanceHidden),
              if (active is MultisigDisplayAccount)
                MultisigActivitySection(
                  msig: active.account,
                  txAsync: txAsync,
                  onRetry: _refresh,
                  isHidden: isBalanceHidden,
                )
              else
                ActivitySection(
                  txAsync: txAsync,
                  activeAccount: active.account,
                  onRetry: _refresh,
                  isHidden: isBalanceHidden,
                ),
              const SizedBox(height: 58),
            ],
            bottomContent: _buildBottomContent(l10n, active),
          );
        },
      ),
    );
  }

  Widget _buildContent(
    DisplayAccount active,
    AppColorsV3 colors,
    AppTextThemeV3 text,
    AppLocalizations l10n,
    bool isBalanceHidden,
  ) {
    final backupPrompt = ref.watch(backupReminderProvider);
    final encryptedWalletIndex = isEncryptedAccount(active.account) ? (active.account as Account).walletIndex : null;
    final encryptedNeedsSync =
        encryptedWalletIndex != null &&
        (ref.watch(encryptedStateProvider(encryptedWalletIndex)).value?.needsSync ?? false);
    final actions = _buildActionButtons(l10n, active);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 16),
        _buildTopBar(isBalanceHidden),
        const SizedBox(height: 40),
        _buildBalance(colors, text, l10n, isBalanceHidden),
        const SizedBox(height: 40),
        if (actions != null) ...[actions, SizedBox(height: encryptedNeedsSync || backupPrompt != null ? 24 : 40)],
        if (encryptedNeedsSync) ...[EncryptedSyncBanner(walletIndex: encryptedWalletIndex), const SizedBox(height: 24)],
        if (backupPrompt != null) ...[BackupReminderBanner(prompt: backupPrompt), const SizedBox(height: 24)],
        DottedBorder(
          dashLength: 3,
          gapLength: 5,
          color: colors.borderHairline,
          child: const SizedBox(width: double.infinity, height: 1),
        ),
      ],
    );
  }

  Widget? _buildBottomContent(AppLocalizations l10n, DisplayAccount active) {
    final notice = switch (active) {
      RegularAccount(:final account) when isEncryptedAccount(account) => (
        l10n.createAccountEncryptedDefaultName,
        l10n.privateSendSubtitle,
      ),
      MultisigDisplayAccount(:final account) when _proposers(account)?.isEmpty ?? false => (
        l10n.multisigViewOnlyTitle,
        l10n.multisigViewOnlyBody,
      ),
      _ => null,
    };
    if (notice == null) return null;
    return ScaffoldBaseBottomContent(
      child: PrivateActivityNotice(title: notice.$1, subtitle: notice.$2, showCard: true),
    );
  }

  Widget _buildTopBar(bool isBalanceHidden) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        const Flexible(child: OpenAccountsManagementButton()),
        Row(
          children: [
            QuantusIconButton.circular(
              style: IconButtonStyle.glass,
              quantusIcon: isBalanceHidden ? QuantusIcons.eyeSlash : QuantusIcons.eye,
              onTap: _toggleBalanceHidden,
              isActive: isBalanceHidden,
              size: IconButtonSize.large,
            ),
            const SizedBox(width: 12),
            QuantusIconButton.circular(
              key: const Key(E2EKeys.homeSettingsButton),
              style: IconButtonStyle.glass,
              quantusIcon: QuantusIcons.gear,
              onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreenV2())),
              size: IconButtonSize.large,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBalance(AppColorsV3 colors, AppTextThemeV3 text, AppLocalizations l10n, bool isBalanceHidden) {
    final currencyAsync = ref.watch(balanceDisplayProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        currencyAsync.when(
          data: (display) {
            return AmountDisplayWithConversion(
              amountDisplay: display,
              alignment: CrossAxisAlignment.center,
              useTokenLogo: true,
              isHidden: isBalanceHidden,
            );
          },
          loading: () => const Column(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [Skeleton(width: 200, height: 36)]),
            ],
          ),
          error: (_, _) =>
              Text(l10n.homeErrorLoadingBalance, style: text.caption.copyWith(color: colors.semanticEmber)),
        ),
      ],
    );
  }

  Widget? _buildActionButtons(AppLocalizations l10n, DisplayAccount active) {
    final cards = [
      ...switch (active) {
        RegularAccount(:final account) => [_receiveCard(l10n), _sendCard(l10n, account)],
        MultisigDisplayAccount(:final account) => [_receiveCard(l10n), _proposeCard(l10n, account)],
        EntrustedDisplayAccount() => const <Widget>[],
      },
      ?_swapCard(l10n, active),
    ];
    return cards.isEmpty ? null : Row(spacing: 20, children: cards);
  }

  Widget _receiveCard(AppLocalizations l10n) => _actionCard(
    icon: QuantusIcons.actionReceive,
    label: l10n.homeReceive,
    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const ReceiveScreen())),
  );

  Widget _sendCard(AppLocalizations l10n, Account account) {
    final SendStrategy strategy = isEncryptedAccount(account)
        ? EncryptedSendStrategy(account: account)
        : RegularSendStrategy(account: account);
    return _actionCard(
      key: const Key(E2EKeys.homeSendButton),
      icon: QuantusIcons.actionSend,
      label: l10n.homeSend,
      onTap: () => startSendFlow(
        context,
        strategy: strategy,
        screen: SelectRecipientScreen(strategy: strategy),
      ),
    );
  }

  /// The accounts in the app that can propose for [msig]. Null until the
  /// accounts are loaded.
  List<Account>? _proposers(MultisigAccount msig) => switch (ref.watch(accountsProvider).value) {
    final accounts? => proposersFor(msig, accounts),
    null => null,
  };

  Widget _proposeCard(AppLocalizations l10n, MultisigAccount msig) {
    final proposers = _proposers(msig);
    return _actionCard(
      icon: QuantusIcons.actionSend,
      label: l10n.multisigProposeTitle,
      isDisabled: proposers?.isEmpty ?? false,
      onTap: () {
        final proposer = proposers?.firstOrNull;
        if (proposer == null) {
          quantusPrint('propose ignored: the accounts are not loaded');
          return;
        }
        final strategy = MultisigProposeStrategy(msig: msig, proposerId: proposer.accountId);
        startSendFlow(
          context,
          strategy: strategy,
          screen: SelectRecipientScreen(strategy: strategy),
        );
      },
    );
  }

  /// Only a transparent account with a key here can swap; the button stays,
  /// disabled, for the other regular accounts so the layout doesn't change
  /// between them. The swaps being followed are reached from the activity.
  Widget? _swapCard(AppLocalizations l10n, DisplayAccount active) {
    final starter = active is RegularAccount ? active.account : null;
    if (starter == null || !ref.watch(remoteConfigProvider).swapAvailable) return null;
    return _actionCard(
      icon: QuantusIcons.actionSwap,
      label: l10n.homeSwap,
      isDisabled: !starter.signsLocally,
      onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => SwapScreen(account: starter))),
    );
  }

  Widget _actionCard({
    Key? key,
    required QuantusIcons icon,
    required String label,
    required VoidCallback onTap,
    bool isDisabled = false,
  }) {
    return Expanded(
      child: ActionCard(key: key, icon: icon, label: label, onTap: onTap, isDisabled: isDisabled),
    );
  }
}
