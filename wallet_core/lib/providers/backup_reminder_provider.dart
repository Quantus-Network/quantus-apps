import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/app_lifecycle_state_provider.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';
import 'package:wallet_core/providers/controllers/backup_reminder_controller.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/wallet_session.dart';
import 'package:wallet_core/utils/accounts_grouping.dart';
import 'package:wallet_core/utils/provider_reader.dart';

final backupAccountsProvider = Provider<List<Account>>((ref) {
  final accounts = ref.watch(accountsProvider).value ?? const [];
  return accounts.where((account) => account.accountType == AccountType.local || isEncryptedAccount(account)).toList();
});

final backupBalancesProvider = Provider<Map<int, BackupBalance>>((ref) {
  if (!ref.watch(appInForegroundProvider)) return {};
  if (kDebugMode && ref.watch(backupHarnessProvider.select((test) => test != null))) return {};
  final amounts = <({int wallet, BigInt amount})>[];
  final refreshing = <int>{};
  for (final account in ref.watch(backupAccountsProvider)) {
    final index = account.walletIndex;
    final balance = isEncryptedAccount(account)
        ? ref.watch(encryptedBalanceProvider(index))
        : ref.watch(balanceProviderFamily(account.accountId));
    if (balance.hasError) {
      quantusPrint('Reading a balance for backup reminders failed: ${balance.error}');
      continue;
    }
    final amount = balance.value;
    if (amount == null) continue;
    if (balance.isLoading) refreshing.add(index);
    amounts.add((wallet: index, amount: amount));
  }
  return BackupBalance.byWallet(
    accounts: amounts,
    imported: (index) => ref.watch(walletOriginProvider(index)) == WalletOrigin.imported,
    usdPrice: amounts.any((a) => a.amount > BigInt.zero) ? ref.watch(tokenUsdPriceProvider).value : null,
    refreshing: refreshing,
  );
});

final backupHistoryProvider = StateNotifierProvider.family<BackupReminderController, BackupHistory, int>((ref, index) {
  final controller = BackupReminderController(
    ref.watch(settingsServiceProvider),
    ref.watch(walletSessionProvider),
    index,
  );
  ref.listen(backupBalancesProvider.select((balances) => balances[index]), (_, balance) {
    if (balance != null) controller.observe(balance);
  }, fireImmediately: true);
  return controller;
});

final backupReminderProvider = Provider<BackupPrompt?>((ref) {
  if (kDebugMode) {
    final simulation = ref.watch(backupHarnessProvider);
    if (simulation != null) return simulation.prompt;
  }
  final balances = ref.watch(backupBalancesProvider);
  final histories = {for (final index in balances.keys) index: ref.watch(backupHistoryProvider(index))};
  final now = clock.now().toUtc();
  DateTime? wake;
  for (final history in histories.values) {
    final next = history.nextReminder;
    if (next != null && next.isAfter(now) && (wake == null || next.isBefore(wake))) wake = next;
  }
  if (wake != null) {
    final timer = Timer(wake.difference(now), ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  final active = ref.watch(activeAccountProvider).value;
  return nextBackupPrompt(
    activeWallet: active is RegularAccount ? active.account.walletIndex : null,
    balances: balances,
    histories: histories,
    now: now,
  );
});

final backupReminderTextProvider = Provider.family<String, BackupPrompt>((ref, prompt) {
  final l10n = ref.watch(l10nProvider);
  final message = prompt.canAcknowledge ? l10n.homeBackupFollowUp : l10n.homeBackupReminder;
  final wallet = ref.watch(backupLabelProvider(prompt));
  return wallet == null ? message : '$message · $wallet';
});

final backupLabelProvider = Provider.family<String?, BackupPrompt>((ref, prompt) {
  final l10n = ref.watch(l10nProvider);
  final index = prompt.walletIndex;
  if (kDebugMode && prompt.simulated) return 'TEST · ${l10n.settingsSelectWalletItem(index + 1)}';
  final accounts = ref.watch(accountsProvider).value ?? const [];
  final wallets = groupWallets(accounts: accounts, multisigs: const []).wallets;
  final active = ref.watch(activeAccountProvider).value;
  if (wallets.length == 1 && active is RegularAccount && active.account.walletIndex == index) return null;
  final wallet = wallets.where((w) => w.walletIndex == index).firstOrNull;
  if (wallet == null) return null;
  return ref.watch(walletNameProvider(index)) ?? l10n.accountsSheetWallet(wallet.number);
});

typedef BackupResponder = Future<bool> Function(BackupAction action);

BackupResponder backupResponder(ProviderReader read, int walletIndex, {bool simulated = false}) {
  if (kDebugMode && simulated) {
    final harness = read(backupHarnessProvider.notifier);
    return (action) => harness.respond(walletIndex, action);
  }
  return read(backupHistoryProvider(walletIndex).notifier).respond;
}
