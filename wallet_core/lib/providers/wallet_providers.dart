import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/app_locale.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/pending_multisig_approvals_provider.dart';
import 'package:wallet_core/providers/pending_multisig_cancellations_provider.dart';
import 'package:wallet_core/providers/pending_multisig_creations_provider.dart';
import 'package:wallet_core/providers/pending_multisig_executions_provider.dart';
import 'package:wallet_core/providers/pending_multisig_proposals_provider.dart';
import 'package:wallet_core/providers/pending_transactions_provider.dart';

final settingsServiceProvider = Provider<SettingsService>((ref) {
  return SettingsService();
});

/// Hardware-backed sealed key store when enabled (mobile-app); null on desktop.
final sealedKeyStoreProvider = Provider<SealedWalletKeyStore?>((ref) {
  return ref.watch(settingsServiceProvider).sealedKeyStore;
});

final accountsServiceProvider = Provider<AccountsService>((ref) {
  return AccountsService();
});

final chainHistoryServiceProvider = Provider<ChainHistoryService>((ref) {
  return ChainHistoryService();
});

final substrateServiceProvider = Provider<SubstrateService>((ref) {
  return SubstrateService();
});

final recentAddressesServiceProvider = Provider<RecentAddressesService>((ref) {
  return RecentAddressesService();
});

final localeNumberConfigProvider = Provider<LocaleNumberConfig>((ref) {
  final appLocale = ref.watch(selectedAppLocaleProvider);
  return LocaleNumberConfig.fromLocale(appLocale.numberFormatLocale);
});

final numberFormattingServiceProvider = Provider<NumberFormattingService>((ref) {
  final localeConfig = ref.watch(localeNumberConfigProvider);

  return NumberFormattingService(localeConfig: localeConfig);
});

final reversibleTransfersServiceProvider = Provider<ReversibleTransfersService>((ref) {
  return ReversibleTransfersService();
});

final balancesServiceProvider = Provider<BalancesService>((ref) {
  return BalancesService();
});

final highSecurityServiceProvider = Provider<HighSecurityService>((ref) {
  return HighSecurityService();
});

final hdWalletServiceProvider = Provider<HdWalletService>((ref) {
  return HdWalletService();
});

/// The chain scan that finds a wallet's accounts on import.
final accountDiscoveryServiceProvider = Provider<AccountDiscoveryService>((ref) {
  return AccountDiscoveryService(ref.watch(hdWalletServiceProvider));
});

final wormholeUtxoServiceProvider = Provider<WormholeUtxoService>((ref) {
  return WormholeUtxoService();
});

/// One encrypted-account service per wallet: derives wormhole key pairs on
/// demand (never cached — M11) and owns the persisted next-index /
/// pending-spend state.
final encryptedAccountServiceProvider = Provider.family<EncryptedAccountService, int>((ref, walletIndex) {
  final settings = ref.watch(settingsServiceProvider);
  final sealedKeyStore = ref.watch(sealedKeyStoreProvider);
  final accounts = ref.read(accountsProvider).value ?? const <Account>[];
  final fallbackOwner = accounts
      .where((a) => a.walletIndex == walletIndex && a.accountType == AccountType.encrypted)
      .firstOrNull
      ?.accountId;
  final service = EncryptedAccountService(
    walletIndex: walletIndex,
    getMnemonic: () => settings.getMnemonic(walletIndex),
    sealedKeyStore: sealedKeyStore,
    fallbackOwnerAddress: fallbackOwner,
  );
  // Invalidation (e.g. logout) must quiesce in-flight loads/sends so they
  // cannot write stale state after the session is torn down.
  ref.onDispose(service.dispose);
  return service;
});

/// Discovered UTXO set + pending change for a wallet's encrypted account.
final encryptedStateProvider = FutureProvider.family<EncryptedAccountState, int>((ref, walletIndex) {
  return ref.watch(encryptedAccountServiceProvider(walletIndex)).load();
});

final encryptedBalanceProvider = Provider.family<AsyncValue<BigInt>, int>((ref, walletIndex) {
  return ref.watch(encryptedStateProvider(walletIndex)).whenData((s) => s.balance);
});

/// Exact max sendable (inputs net of the wormhole volume fee).
final encryptedSpendableProvider = Provider.family<AsyncValue<BigInt>, int>((ref, walletIndex) {
  return ref.watch(encryptedStateProvider(walletIndex)).whenData((s) => s.maxSendable);
});

/// Spendable UTXOs before the volume fee — the balance a send draws on.
final encryptedAvailableProvider = Provider.family<AsyncValue<BigInt>, int>((ref, walletIndex) {
  return ref.watch(encryptedStateProvider(walletIndex)).whenData((s) => s.availableToken);
});

/// Change of submitted sends the indexer has not returned yet: part of the
/// balance, not yet spendable.
final encryptedPendingProvider = Provider.family<AsyncValue<BigInt>, int>((ref, walletIndex) {
  return ref.watch(encryptedStateProvider(walletIndex)).whenData((s) => s.pendingChangeToken);
});

/// Pending change of the active account; zero unless it is an encrypted
/// account whose last snapshot still has change on the way.
final activeEncryptedPendingProvider = Provider<BigInt>((ref) {
  final account = ref.watch(activeAccountProvider).value?.account;
  if (!isEncryptedAccount(account)) return BigInt.zero;
  return ref.watch(encryptedPendingProvider((account as Account).walletIndex)).value ?? BigInt.zero;
});

/// Activity of a wallet's encrypted account, newest first. A poll reload keeps
/// the last snapshot on screen instead of flashing the loading state.
final encryptedHistoryProvider = Provider.family<AsyncValue<List<TransactionEvent>>, int>((ref, walletIndex) {
  final state = ref.watch(encryptedStateProvider(walletIndex));
  final settled = state.isLoading && state.hasValue ? AsyncValue.data(state.requireValue) : state;
  return settled.whenData((s) => s.history());
});

bool isEncryptedAccount(BaseAccount? account) => account is Account && account.accountType == AccountType.encrypted;

/// Backfills the per-wallet encrypted (wormhole) account for every software
/// wallet, gated by the feature flag. Idempotent; returns true if any were
/// added (callers invalidate [accountsProvider] then).
Future<bool> ensureEncryptedAccounts(WidgetRef ref, {Map<int, String>? mnemonicByWallet}) async {
  if (!ref.read(remoteConfigProvider).enableEncryptedAccount) return false;
  final name = ref.read(l10nProvider).createAccountEncryptedDefaultName;
  final accountsService = ref.read(accountsServiceProvider);
  if (ref.read(sealedKeyStoreProvider) != null && mnemonicByWallet != null && mnemonicByWallet.isNotEmpty) {
    var created = false;
    for (final entry in mnemonicByWallet.entries) {
      if (await accountsService.ensureEncryptedAccountFromMnemonic(
        walletIndex: entry.key,
        name: name,
        mnemonic: entry.value,
      )) {
        created = true;
      }
    }
    return created;
  }
  return accountsService.ensureEncryptedAccountsForSoftwareWallets(name: name);
}

/// Gives every encrypted (wormhole) account the chosen language's default
/// name. An encrypted account cannot be renamed, so its name follows the
/// language, whatever the feature flag says. Returns true if any name changed
/// (callers invalidate the account providers then).
Future<bool> renameEncryptedAccounts(WidgetRef ref) {
  final name = ref.read(l10nProvider).createAccountEncryptedDefaultName;
  return ref.read(accountsServiceProvider).renameEncryptedAccounts(name: name);
}

/// Makes [locale] the app's language, and the encrypted accounts' names
/// follow it ([renameEncryptedAccounts]), in [inQueue] when given. The
/// accounts are refreshed when a name changed, even if the widget of [ref] is
/// gone by then.
Future<void> selectAppLocale(
  WidgetRef ref,
  AppLocale locale, {
  Future<bool> Function(Future<bool> Function() rename)? inQueue,
}) async {
  final container = ProviderScope.containerOf(ref.context, listen: false);
  await container.read(selectedAppLocaleProvider.notifier).select(locale);
  final name = container.read(l10nProvider).createAccountEncryptedDefaultName;
  final accounts = container.read(accountsServiceProvider);
  Future<bool> rename() => accounts.renameEncryptedAccounts(name: name);
  if (!await (inQueue == null ? rename() : inQueue(rename))) return;
  container.invalidate(accountsProvider);
  container.invalidate(activeAccountProvider);
}

final isHighSecurityProvider = FutureProvider.family<bool, Account>((ref, account) async {
  final highSecurityService = ref.watch(highSecurityServiceProvider);
  return await highSecurityService.isHighSecurity(account);
});

final balanceProviderFamily = FutureProvider.family<BigInt, String>((ref, accountId) async {
  final substrateService = ref.watch(substrateServiceProvider);
  quantusPrint('query balance for $accountId');
  return await substrateService.queryBalance(accountId);
});

/// Chain balance minus pending outgoing for any [accountId].
final effectiveBalanceProviderFamily = Provider.family<AsyncValue<BigInt>, String>((ref, accountId) {
  final balanceAsync = ref.watch(balanceProviderFamily(accountId));
  final pendingTransactions = ref.watch(pendingTransactionsProvider);
  final pendingMultisigProposals = ref.watch(pendingMultisigProposalsProvider);
  final pendingMultisigApprovals = ref.watch(pendingMultisigApprovalsProvider);
  final pendingMultisigExecutions = ref.watch(pendingMultisigExecutionsProvider);
  final pendingMultisigCancellations = ref.watch(pendingMultisigCancellationsProvider);
  final pendingMultisigCreations = ref.watch(pendingMultisigCreationsProvider);

  // AsyncError/AsyncLoading preserve the previously fetched balance; keep
  // using it so a transient refresh error can't zero out spendable-balance
  // checks mid-send. Errors before any successful fetch still propagate.
  final blockchainBalance = balanceAsync.value;
  if (blockchainBalance == null) {
    return balanceAsync.isLoading
        ? const AsyncValue.loading()
        : AsyncValue.error(balanceAsync.error!, balanceAsync.stackTrace!);
  }
  final pendingOutgoing = _calculatePendingOutgoing(
    pendingTransactions,
    pendingMultisigProposals,
    pendingMultisigApprovals,
    pendingMultisigExecutions,
    pendingMultisigCancellations,
    pendingMultisigCreations,
    accountId,
  );
  final effectiveBalance = blockchainBalance - pendingOutgoing;
  return AsyncValue.data(effectiveBalance >= BigInt.zero ? effectiveBalance : BigInt.zero);
});

// Raw blockchain balance (without pending transaction adjustments)
final balanceProviderRaw = Provider<AsyncValue<BigInt>>((ref) {
  final activeAccountAsyncValue = ref.watch(activeAccountProvider);

  return activeAccountAsyncValue.when(
    data: (activeAccount) {
      if (activeAccount == null) {
        return AsyncValue.data(BigInt.zero);
      }
      return ref.watch(balanceProviderFamily(activeAccount.account.accountId));
    },
    loading: () => const AsyncValue.loading(),
    error: (err, stack) => AsyncValue.error(err, stack),
  );
});

// Store for cached balance to return on error
BigInt _cachedBalance = BigInt.zero;

final balanceProvider = Provider<AsyncValue<BigInt>>((ref) {
  final activeAccount = ref.watch(activeAccountProvider).value;
  final balanceAsync = ref.watch(balanceProviderRaw);
  final pendingTransactions = ref.watch(pendingTransactionsProvider);
  final pendingMultisigProposals = ref.watch(pendingMultisigProposalsProvider);
  final pendingMultisigApprovals = ref.watch(pendingMultisigApprovalsProvider);
  final pendingMultisigExecutions = ref.watch(pendingMultisigExecutionsProvider);
  final pendingMultisigCancellations = ref.watch(pendingMultisigCancellationsProvider);
  final pendingMultisigCreations = ref.watch(pendingMultisigCreationsProvider);

  return balanceAsync.when(
    data: (blockchainBalance) {
      if (activeAccount == null) {
        _cachedBalance = BigInt.zero;
        return AsyncValue.data(BigInt.zero);
      }

      final pendingOutgoing = _calculatePendingOutgoing(
        pendingTransactions,
        pendingMultisigProposals,
        pendingMultisigApprovals,
        pendingMultisigExecutions,
        pendingMultisigCancellations,
        pendingMultisigCreations,
        activeAccount.account.accountId,
      );
      final effectiveBalance = blockchainBalance - pendingOutgoing;
      final result = effectiveBalance >= BigInt.zero ? effectiveBalance : BigInt.zero;
      _cachedBalance = result;
      return AsyncValue.data(result);
    },
    loading: () => const AsyncValue.loading(),
    error: (err, stack) {
      return AsyncValue.data(_cachedBalance);
    },
  );
});

/// Balance of the active account from the source that applies to it: the
/// encrypted snapshot for an encrypted account, [balanceProvider] otherwise.
final activeBalanceProvider = Provider<AsyncValue<BigInt>>((ref) {
  final active = ref.watch(activeAccountProvider);
  if (active.isLoading) return const AsyncValue.loading();
  final account = active.value?.account;
  if (isEncryptedAccount(account)) return ref.watch(encryptedBalanceProvider((account as Account).walletIndex));
  return ref.watch(balanceProvider);
});

/// Calculates the total amount of pending outgoing transactions for a
/// specific account
/// What [accountId] has sent or committed that the chain may not have
/// settled yet, as the effective balance leaves it out of the chain's. It
/// waits for the creations stored when the app last quit to load.
Future<BigInt> pendingOutgoingOf(Ref ref, String accountId) async {
  await ref.read(pendingMultisigCreationsProvider.notifier).ready;
  return _calculatePendingOutgoing(
    ref.read(pendingTransactionsProvider),
    ref.read(pendingMultisigProposalsProvider),
    ref.read(pendingMultisigApprovalsProvider),
    ref.read(pendingMultisigExecutionsProvider),
    ref.read(pendingMultisigCancellationsProvider),
    ref.read(pendingMultisigCreationsProvider),
    accountId,
  );
}

BigInt _calculatePendingOutgoing(
  List<PendingTransactionEvent> pendingTransactions,
  List<PendingMultisigProposalEvent> pendingMultisigProposals,
  List<PendingMultisigApprovalEvent> pendingMultisigApprovals,
  List<PendingMultisigExecutionEvent> pendingMultisigExecutions,
  List<PendingMultisigCancellationEvent> pendingMultisigCancellations,
  List<PendingMultisigCreationEvent> pendingMultisigCreations,
  String accountId,
) {
  BigInt totalOutgoing = BigInt.zero;

  for (final transaction in pendingTransactions) {
    // Only count outgoing transactions (where this account is the sender)
    if (transaction.from == accountId) {
      totalOutgoing += transaction.amount;

      // Add fee if available (for more accurate available balance)
      if (transaction.fee != null) {
        totalOutgoing += transaction.fee!;
      }
    }
  }

  for (final proposal in pendingMultisigProposals) {
    if (proposal.proposerId == accountId) {
      totalOutgoing += proposal.memberCost;
    }
  }

  for (final approval in pendingMultisigApprovals) {
    if (approval.approverId == accountId) {
      totalOutgoing += approval.memberCost;
    }
  }

  for (final execution in pendingMultisigExecutions) {
    if (execution.executorId == accountId) {
      totalOutgoing += execution.memberCost;
    }
  }

  for (final cancellation in pendingMultisigCancellations) {
    if (cancellation.proposerId == accountId) {
      totalOutgoing += cancellation.memberCost;
    }
  }

  for (final creation in pendingMultisigCreations) {
    if (creation.creatorId == accountId) {
      totalOutgoing += creation.totalCost;
    }
  }

  return totalOutgoing;
}

// fetch high security config
final highSecurityConfigProvider = FutureProvider.family<HighSecurityData?, BaseAccount?>((ref, account) async {
  if (account == null) {
    return null;
  }
  final service = ref.read(highSecurityServiceProvider);
  return service.getHighSecurityConfig(account.accountId);
});

final highSecurityEstimatedFeeProvider = FutureProvider.family<BigInt, Account>((ref, account) async {
  final highSecurityService = ref.read(highSecurityServiceProvider);
  // Invent fake parameters for estimation
  final feeData = await highSecurityService.getHighSecuritySetupFee(
    account,
    account.accountId, // Use self as dummy guardian
    const Duration(days: 14), // Fake duration
  );
  return feeData.fee;
});

final recoveryPhraseViewedProvider = Provider.family<bool, int>((ref, walletIndex) {
  return ref.watch(settingsServiceProvider).recoveryPhraseViewed(walletIndex);
});

final walletOriginProvider = Provider.family<WalletOrigin?, int>((ref, walletIndex) {
  return ref.watch(settingsServiceProvider).getWalletOrigin(walletIndex);
});

/// Optional user-set wallet name; null falls back to "Wallet {n}" display copy.
/// Invalidate after [SettingsService.setWalletName].
final walletNameProvider = Provider.family<String?, int>((ref, walletIndex) {
  return ref.watch(settingsServiceProvider).getWalletName(walletIndex);
});

/// 0.0001 tokens in smallest units; dust below this doesn't warrant a backup nudge.
final _backupNudgeBalanceThreshold = BigInt.from(10).pow(AppConstants.decimals - 4);

/// Wallet index needing a recovery phrase backup reminder, or null when none.
/// Only nudges mnemonic-backed wallets created on this device (or legacy wallets
/// of unknown origin). Never nudges multisig/entrusted accounts (not
/// [RegularAccount]), hardware (keystone) wallets, or imported wallets.
/// The phrase backs up the whole wallet, so every account of it (its
/// Encrypted one too) shows the reminder once its accounts together hold
/// more than the threshold; a balance not known yet counts as nothing.
final backupReminderWalletIndexProvider = Provider<int?>((ref) {
  final active = ref.watch(activeAccountProvider).value;
  if (active is! RegularAccount) return null;
  final type = active.account.accountType;
  if (type != AccountType.local && type != AccountType.encrypted) return null;

  final walletIndex = active.account.walletIndex;
  if (AppConstants.debugAlwaysShowBackupNudge) return walletIndex;

  if (ref.watch(walletOriginProvider(walletIndex)) == WalletOrigin.imported) return null;
  if (ref.watch(recoveryPhraseViewedProvider(walletIndex))) return null;

  final accounts = ref.watch(accountsProvider).value ?? const <Account>[];
  var total = BigInt.zero;
  for (final account in accounts.where((a) => a.walletIndex == walletIndex)) {
    final balance = isEncryptedAccount(account)
        ? ref.watch(encryptedBalanceProvider(walletIndex))
        : ref.watch(balanceProviderFamily(account.accountId));
    total += balance.value ?? BigInt.zero;
  }
  return total > _backupNudgeBalanceThreshold ? walletIndex : null;
});

final isBalanceHiddenProvider = StateNotifierProvider<IsBalanceHiddenNotifier, bool>((ref) {
  final settingsService = ref.watch(settingsServiceProvider);
  return IsBalanceHiddenNotifier(settingsService);
});

class IsBalanceHiddenNotifier extends StateNotifier<bool> {
  final SettingsService _settingsService;

  IsBalanceHiddenNotifier(this._settingsService) : super(_settingsService.isBalanceHidden());

  Future<void> setIsBalanceHidden(bool value) async {
    await _settingsService.setBalanceHidden(value);
    state = value;
  }
}
