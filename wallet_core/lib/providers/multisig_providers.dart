import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/remote_notifications_registration.dart';
import 'package:wallet_core/services/wallet_session.dart';

final multisigServiceProvider = Provider<MultisigService>((ref) => MultisigService());

class MultisigAccountsNotifier extends StateNotifier<AsyncValue<List<MultisigAccount>>> {
  final Ref _ref;
  final SettingsService _settingsService;

  MultisigAccountsNotifier(this._ref, this._settingsService) : super(const AsyncValue.loading()) {
    _load();
  }

  /// A list replaced while it loads answers no one: the one that replaced it
  /// loads for itself.
  Future<void> _load() async {
    try {
      final accounts = await _settingsService.getMultisigAccounts();
      if (!mounted) return;
      state = AsyncValue.data(accounts);
    } catch (e, st) {
      if (!mounted) return;
      quantusPrint('multisig accounts load error: $e $st');
      state = AsyncValue.error(e, st);
    }
  }

  /// Adds [account]. False if a reset wiped the wallet while it was being added.
  Future<bool> add(MultisigAccount account) async {
    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    await _settingsService.addMultisigAccount(account);
    if (!await session.survivesReset(ticket, dropping: 'registering ${account.accountId}')) return false;
    await registerForRemoteNotificationsBestEffort(_ref.read, insertAddress: account.accountId);
    if (!await session.survivesReset(ticket, dropping: 'adding ${account.accountId}')) return false;

    final current = state.value ?? [];
    state = AsyncValue.data([...current, account]);
    return true;
  }

  Future<void> updateName(MultisigAccount account, String name) async {
    if (name.isEmpty) {
      throw Exception("Multisig name can't be empty");
    }
    final updated = account.copyWith(name: name);
    await _settingsService.updateMultisigAccount(updated);

    final current = state.value ?? [];
    state = AsyncValue.data(current.map((a) => a.accountId == updated.accountId ? updated : a).toList());
  }

  Future<void> remove(String accountId) async {
    final removed = (await _settingsService.getMultisigAccounts()).where((a) => a.accountId == accountId).toList();
    await _settingsService.removeMultisigAccount(accountId);

    final current = state.value ?? [];
    state = AsyncValue.data(current.where((a) => a.accountId != accountId).toList());
    // Not waited for: the push service may be slow to answer, or not answer.
    unawaited(unregisterRemovedAddressesBestEffort(_ref.read, multisigs: removed));
  }

  void reset() {
    state = const AsyncValue.data([]);
  }
}

final multisigAccountsProvider = StateNotifierProvider<MultisigAccountsNotifier, AsyncValue<List<MultisigAccount>>>((
  ref,
) {
  final settings = ref.watch(settingsServiceProvider);
  return MultisigAccountsNotifier(ref, settings);
});

final discoveredMultisigsProvider = FutureProvider.autoDispose<List<MultisigAccount>>((ref) async {
  final service = ref.watch(multisigServiceProvider);
  final accountsAsync = ref.watch(accountsProvider);

  final List<Account> accounts;
  switch (accountsAsync) {
    case AsyncData(:final value):
      accounts = value;
    case AsyncError(:final error, :final stackTrace):
      Error.throwWithStackTrace(error, stackTrace);
    case AsyncLoading():
      accounts = await ref.read(accountsServiceProvider).getAccounts();
  }

  final ids = accounts.map((a) => a.accountId).toList();
  return service.discoverForUser(ids);
});

/// Open proposals for a multisig, filtered server-side by status.
final multisigOpenProposalsProvider = FutureProvider.autoDispose.family<List<MultisigProposal>, MultisigAccount>((
  ref,
  msig,
) async {
  final service = ref.watch(multisigServiceProvider);
  return service.getOpenProposals(msig);
});

/// Past proposals for a multisig activity feed, filtered server-side by status.
final multisigPastProposalsProvider = FutureProvider.autoDispose.family<List<MultisigProposal>, MultisigAccount>((
  ref,
  msig,
) async {
  final service = ref.watch(multisigServiceProvider);
  return service.getPastProposals(msig);
});

/// A single proposal resolved by its on-chain id within [msig].
///
/// Used when only the multisig and proposal id are known (e.g. a push
/// notification tap), so the detail sheet can show a loader while fetching.
final multisigProposalByIdProvider = FutureProvider.autoDispose
    .family<MultisigProposal?, ({MultisigAccount msig, int id})>((ref, args) async {
      final service = ref.watch(multisigServiceProvider);
      return service.getProposal(args.msig, args.id);
    });

/// Invalidates open, past, and block providers after a proposal state change.
void invalidateMultisigProposals(Ref ref, MultisigAccount msig) {
  ref.invalidate(multisigOpenProposalsProvider(msig));
  ref.invalidate(multisigPastProposalsProvider(msig));
  ref.invalidate(multisigCurrentBlockProvider);
}

/// As [invalidateMultisigProposals], and waits until the open and the past
/// proposals are read again: what stands for an action under way goes only
/// once the lists show what it did, or that action is offered again in
/// between. A proposal it ended leaves the open list and is found among the
/// past only once those are in. A read that fails is logged, and the list
/// says so itself.
Future<void> rereadMultisigProposals(Ref ref, MultisigAccount msig) async {
  final lists = {'open': multisigOpenProposalsProvider(msig), 'past': multisigPastProposalsProvider(msig)};
  invalidateMultisigProposals(ref, msig);
  // Kept while they are read, though nothing may be watching them.
  final kept = [for (final list in lists.values) ref.listen(list, (_, _) {})];
  try {
    await Future.wait([
      for (final MapEntry(key: name, value: list) in lists.entries)
        ref
            .read(list.future)
            .then<void>(
              (_) {},
              onError: (Object e) => quantusPrint('[Multisig] $name proposals of ${msig.accountId} not read again: $e'),
            ),
    ]);
  } finally {
    for (final subscription in kept) {
      subscription.close();
    }
  }
}

/// Current best block number, used to derive proposal expiry.
final multisigCurrentBlockProvider = FutureProvider.autoDispose<int>((ref) async {
  final service = ref.watch(multisigServiceProvider);
  return service.currentBlockNumber();
});
