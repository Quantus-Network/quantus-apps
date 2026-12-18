import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/multisig_providers.dart';
import 'package:wallet_core/providers/pending_multisig_creations_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/providers/wallet_settings_providers.dart';
import 'package:wallet_core/services/remote_notifications_registration.dart';
import 'package:quantus_desktop_wallet/providers/sidebar_order_provider.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/open_wallets_provider.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/providers/wallet_slots_provider.dart';
import 'package:quantus_desktop_wallet/utils/cold_wallet_target.dart';
import 'package:quantus_desktop_wallet/utils/managed_multisigs.dart';
import 'package:quantus_desktop_wallet/utils/wallet_disconnect.dart';
import 'package:quantus_desktop_wallet/utils/wallet_names.dart';
import 'package:wallet_core/utils/account_menu.dart';
import 'package:wallet_core/utils/account_utils.dart';
import 'package:wallet_core/utils/accounts_grouping.dart';

/// What can be copied from an account's menu.
enum CopiedValue { address, innerHash }

/// One thing an account's menu does, as the menu bar's Account menu asks
/// for it on the active account ([AccountManager.runOnActive]).
enum AccountAction { getInfo, copyAddress, copyInnerHash, rename, showRecoveryPhrase, showSigners, disconnect }

/// A short note about an account, shown on its own row, as the HIG has
/// status shown by what it is about: "Address copied", or why a copy failed.
class AccountNote {
  const AccountNote({required this.accountId, required this.message, required this.isError});

  final String accountId;
  final String message;
  final bool isError;
}

/// The note showing, if any. One shows at a time: a new one replaces it.
final accountNoteProvider = NotifierProvider<AccountNoteNotifier, AccountNote?>(AccountNoteNotifier.new);

class AccountNoteNotifier extends Notifier<AccountNote?> {
  /// How long a note shows; a failure shows longer, to be read.
  static const shownFor = Duration(milliseconds: 1500);
  static const failureShownFor = Duration(seconds: 4);

  Timer? _clear;

  @override
  AccountNote? build() {
    ref.onDispose(() => _clear?.cancel());
    return null;
  }

  void show(AccountNote note) {
    _clear?.cancel();
    state = note;
    _clear = Timer(note.isError ? failureShownFor : shownFor, () => state = null);
  }
}

/// Where the Info sheet opens: on the account's details, with its name ready
/// to be typed over, or straight on its recovery phrase or on disconnecting.
enum AccountInfoStart { info, rename, recoveryPhrase, disconnect }

/// The account the Info sheet is about, which need not be the active one,
/// and where it opens.
class AccountInfoTarget {
  const AccountInfoTarget(this.accountId, {this.start = AccountInfoStart.info});

  final String accountId;
  final AccountInfoStart start;
}

/// What the Info sheet opens on. It is set before the sheet opens, and the
/// sheet reads it once.
final accountInfoTargetProvider = NotifierProvider<AccountInfoTargetNotifier, AccountInfoTarget?>(
  AccountInfoTargetNotifier.new,
);

class AccountInfoTargetNotifier extends Notifier<AccountInfoTarget?> {
  @override
  AccountInfoTarget? build() => null;

  void set(AccountInfoTarget target) => state = target;
}

/// What is being renamed in the sidebar: an account's row, or a wallet's
/// heading, which shows a name field in place of its name.
@immutable
sealed class RenameTarget {
  const RenameTarget();
}

final class RenameAccount extends RenameTarget {
  const RenameAccount(this.accountId);

  final String accountId;

  @override
  bool operator ==(Object other) => other is RenameAccount && other.accountId == accountId;

  @override
  int get hashCode => accountId.hashCode;
}

final class RenameWallet extends RenameTarget {
  const RenameWallet(this.walletIndex);

  final int walletIndex;

  @override
  bool operator ==(Object other) => other is RenameWallet && other.walletIndex == walletIndex;

  @override
  int get hashCode => walletIndex.hashCode;
}

/// The name being typed over in the sidebar, if any. One at a time: starting
/// another ends the first, which keeps what was typed as it loses the focus.
/// Switching to another account ends it too, as a click elsewhere does.
final sidebarRenameProvider = NotifierProvider<SidebarRenameNotifier, RenameTarget?>(SidebarRenameNotifier.new);

class SidebarRenameNotifier extends Notifier<RenameTarget?> {
  /// The active account last known; none while it loads, which is no switch.
  String? _activeId;

  @override
  RenameTarget? build() {
    // A switch from the menu bar or a shortcut leaves the focus in the field,
    // so it would stay open on an account no longer shown (finding 75).
    ref.listen(activeAccountProvider.select((active) => active.value?.account.accountId), (_, id) {
      if (id == null) return;
      if (_activeId != null && id != _activeId) state = null;
      _activeId = id;
    }, fireImmediately: true);
    return null;
  }

  void start(RenameTarget target) => state = target;

  /// Ends renaming [target], unless another rename has started since.
  void end(RenameTarget target) {
    if (state == target) state = null;
  }
}

/// The wallet whose recovery phrase Settings opens on, and whether its backup
/// reminder asked for it.
typedef RecoveryPhraseTarget = ({int walletIndex, BackupPrompt? prompt});

/// The recovery phrase Settings opens on, when it is opened for one: Settings
/// takes it on opening, and clears it.
final recoveryPhraseTargetProvider = NotifierProvider<RecoveryPhraseTargetNotifier, RecoveryPhraseTarget?>(
  RecoveryPhraseTargetNotifier.new,
);

class RecoveryPhraseTargetNotifier extends Notifier<RecoveryPhraseTarget?> {
  @override
  RecoveryPhraseTarget? build() => null;

  void set(int walletIndex, {required BackupPrompt? prompt}) => state = (walletIndex: walletIndex, prompt: prompt);

  void clear() => state = null;
}

/// The wallet the Disconnect Wallet sheet is about, by its index: the sheet
/// takes it on opening.
final disconnectWalletTargetProvider = NotifierProvider<DisconnectWalletTargetNotifier, int?>(
  DisconnectWalletTargetNotifier.new,
);

class DisconnectWalletTargetNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void set(int walletIndex) => state = walletIndex;
}

/// A software wallet: what it is called, and its accounts' names.
typedef SoftwareWallet = ({int walletIndex, String name, List<String> accounts});

/// The software wallets, whose recovery phrases this app holds, in the
/// sidebar's order: what each is called, and its accounts' names.
final softwareWalletsProvider = Provider<List<SoftwareWallet>>((ref) {
  final l10n = ref.watch(l10nProvider);
  final grouping = groupWallets(
    accounts: ref.watch(accountsProvider).value ?? const [],
    multisigs: ref.watch(multisigAccountsProvider).value ?? const [],
  );
  return [
    for (final wallet in grouping.wallets)
      if (wallet.kind == WalletKind.software)
        (
          walletIndex: wallet.walletIndex,
          name: walletDisplayName(l10n, wallet, ref.watch(walletNameProvider(wallet.walletIndex))),
          accounts: [
            for (final account in wallet.accounts) account.name,
            if (wallet.encryptedAccount case final encrypted?) encrypted.name,
          ],
        ),
  ];
});

/// What the wallet at [walletIndex] is called where it is named: its own
/// name, or "Wallet 2" / "Cold Wallet" by its number, as the sidebar's
/// headings say. Null while the accounts are being read, as after a change,
/// and once the wallet is gone, as just after it was disconnected.
final walletLabelProvider = Provider.family<String?, int>((ref, walletIndex) {
  final l10n = ref.watch(l10nProvider);
  final accounts = ref.watch(accountsProvider).value;
  final multisigs = ref.watch(multisigAccountsProvider).value;
  if (accounts == null || multisigs == null) return null;
  final grouping = groupWallets(accounts: accounts, multisigs: multisigs);
  final wallet = grouping.wallets.where((w) => w.walletIndex == walletIndex).firstOrNull;
  if (wallet == null) return null;
  return walletDisplayName(l10n, wallet, ref.watch(walletNameProvider(walletIndex)));
});

/// What the account menus and the Info sheet do to an account: copy from it,
/// rename it, disconnect it. The rules for what each account allows are
/// wallet_core's ([accountMenuOf], [disconnectPlanOf], [nameEditOf]); this
/// carries them out on the device's storage and refreshes what shows it.
final accountManagerProvider = Provider<AccountManager>(AccountManager.new);

/// How an account would be disconnected changed between its disconnect being
/// agreed to and its turn coming: nothing was removed. [current] is how it
/// would go now, for the user to be shown and asked again; null when it can
/// no longer be disconnected, or is gone.
class DisconnectPlanChanged implements Exception {
  const DisconnectPlanChanged(this.current);

  final DisconnectPlan? current;

  @override
  String toString() => 'DisconnectPlanChanged(now: $current)';
}

/// The address being connected is already an account or multisig in this app.
class ColdWalletAlreadyInApp implements Exception {
  const ColdWalletAlreadyInApp();
}

class AccountManager {
  AccountManager(this._ref);

  final Ref _ref;

  /// Whether the providers it works on are still there: false once the app
  /// that held them has gone, as when the window closes while a name is
  /// being typed.
  bool get isMounted => _ref.mounted;

  /// Opens the Info sheet on [account], at [start]. Like any sheet, it does
  /// not open over another.
  Future<void> openInfo(BaseAccount account, {AccountInfoStart start = AccountInfoStart.info}) {
    _ref.read(accountInfoTargetProvider.notifier).set(AccountInfoTarget(account.accountId, start: start));
    return _ref.read(shellSheetProvider.notifier).open(ShellSheet.accountInfo);
  }

  /// Starts renaming [account]: in its row when the sidebar shows, or else
  /// in Get Info, on its name.
  Future<void> startRename(BaseAccount account) async {
    if (!_ref.read(sidebarVisibleProvider)) return openInfo(account, start: AccountInfoStart.rename);
    _ref.read(sidebarRenameProvider.notifier).start(RenameAccount(account.accountId));
  }

  /// Starts renaming the wallet at [walletIndex], in its heading.
  void startRenameWallet(int walletIndex) => _ref.read(sidebarRenameProvider.notifier).start(RenameWallet(walletIndex));

  /// Names the wallet at [walletIndex] [entered], trimmed. A blank name
  /// clears its own name, so it is called by its number again, as on the
  /// phone; the name it is shown by, unchanged, is not written. A write that
  /// fails is thrown.
  Future<void> renameWallet(int walletIndex, String entered) async {
    final name = entered.trim();
    if (name.isEmpty) {
      if (_ref.read(walletNameProvider(walletIndex)) == null) return;
    } else if (name == _ref.read(walletLabelProvider(walletIndex))) {
      return;
    }
    await _ref.read(settingsServiceProvider).setWalletName(walletIndex, name.isEmpty ? null : name);
    _ref.invalidate(walletNameProvider(walletIndex));
  }

  /// Adds a Transparent account to the software wallet at [walletIndex],
  /// after the navigation asked for before and once no wallet is being
  /// removed ([walletSlotsProvider]), one at a time so two never take the
  /// same slot. It becomes the active account with its name ready to be
  /// typed over. One that cannot be added says so on the active account.
  Future<void> createAccount(int walletIndex) =>
      _ref.read(shellNavigationProvider.notifier).run(() => _create(walletIndex));

  /// [createAccount] in the wallet of the account active when its turn comes,
  /// as ⌘N is meant for the account a switch still being saved ends on. On a
  /// Cold Wallet account it opens Connect Cold Wallet instead, where a further
  /// account is scanned, as on the phone. In no wallet, as on a multisig,
  /// nothing is done.
  Future<void> createInActiveWallet() => _ref.read(shellNavigationProvider.notifier).run(() async {
    if (!_ref.mounted) return;
    final activeId = _ref.read(activeAccountProvider).value?.account.accountId;
    final WalletGroup? wallet;
    try {
      // From storage: the list may still be reloading after the last one added.
      final accounts = await _ref.read(accountsServiceProvider).getAccounts();
      final multisigs = _ref.read(multisigAccountsProvider).value ?? const <MultisigAccount>[];
      wallet = groupWallets(
        accounts: accounts,
        multisigs: multisigs,
      ).wallets.where((w) => activeId != null && w.contains(activeId)).firstOrNull;
    } catch (e) {
      await _noteNotAdded(e);
      return;
    }
    switch (wallet?.kind) {
      case WalletKind.software:
        await _create(wallet!.walletIndex);
      case WalletKind.keystone:
        if (_ref.mounted) _ref.read(shellSheetProvider.notifier).openInStep(ShellSheet.connectColdWallet);
      case null:
        quantusPrint('The active account is in no wallet; no account is added.');
    }
  });

  /// [createAccount]'s work, once no wallet is being added or removed
  /// ([walletSlotsProvider]): a wallet whose removal has dropped its accounts
  /// still has its recovery phrase until the removal ends, and an account
  /// stored in it then would lose its phrase. Only a software wallet that
  /// storage still has by then gets the account.
  Future<void> _create(int walletIndex) async {
    if (!_ref.mounted) return;
    final l10n = _ref.read(l10nProvider);
    final service = _ref.read(accountsServiceProvider);
    final Account? account;
    try {
      account = await _ref.read(walletSlotsProvider).run(() async {
        // A sheet is for the account it opened on, so nothing moves under
        // it: asked once the removal waited for has finished.
        if (!_ref.mounted || _ref.read(shellSheetProvider) != null) return null;
        final accounts = await service.getAccounts();
        final inWallet = accounts.where((a) => a.walletIndex == walletIndex);
        if (!inWallet.any((a) => a.accountType != AccountType.encrypted)) {
          throw StateError('Wallet $walletIndex is no longer here');
        }
        if (inWallet.any((a) => a.accountType == AccountType.keystone)) {
          throw StateError('Wallet $walletIndex is a hardware wallet');
        }
        final draft = await service.createNewAccount(walletIndex: walletIndex);
        final account = draft.copyWith(name: nextDefaultAccountName(l10n, accounts));
        await service.addAccount(account);
        return account;
      });
    } catch (e) {
      await _noteNotAdded(e);
      return;
    }
    if (account == null || !_ref.mounted) return;

    _ref.read(keptOpenWalletsProvider.notifier).keepOpen(walletIndex);
    // Before the list reloads: the switch reads which wallet is being left.
    await _ref.read(sidebarNavigatorProvider).showInStep(RegularAccount(account));
    if (!_ref.mounted) return;
    _ref.invalidate(accountsProvider);
    unawaited(registerForRemoteNotificationsBestEffort(_ref.read, insertAddress: account.accountId));

    // A switch that failed has said so, and the account is there all the same.
    if (_ref.read(activeAccountProvider).value?.account.accountId != account.accountId) return;
    if (_ref.read(sidebarVisibleProvider)) {
      _ref.read(sidebarRenameProvider.notifier).start(RenameAccount(account.accountId));
    } else {
      _ref
          .read(accountInfoTargetProvider.notifier)
          .set(AccountInfoTarget(account.accountId, start: AccountInfoStart.rename));
      _ref.read(shellSheetProvider.notifier).openInStep(ShellSheet.accountInfo);
    }
  }

  /// Makes another software wallet with [create], which stores it under a
  /// new recovery phrase and returns its first account, after the navigation
  /// asked for before and once no wallet is being removed
  /// ([walletSlotsProvider]), one at a time so two never take the same slot.
  /// It is then shown as an imported one is ([finishImport]). One that cannot
  /// be made says so on the active account, and nothing is added.
  Future<void> createWallet(Future<Account> Function() create) =>
      _ref.read(shellNavigationProvider.notifier).run(() async {
        if (!_ref.mounted) return;
        final l10n = _ref.read(l10nProvider);
        final Account? root;
        try {
          root = await _ref.read(walletSlotsProvider).run(() async {
            // A sheet is for the account it opened on, so nothing moves under
            // it: asked once the removal waited for has finished.
            if (!_ref.mounted || _ref.read(shellSheetProvider) != null) return null;
            return create();
          });
        } catch (e) {
          await _noteNotAdded(e, message: l10n.desktopNewWalletFailed);
          return;
        }
        if (root == null || !_ref.mounted) return;
        await _showAddedWallet(RegularAccount(root), sidebarHiddenNote: l10n.desktopNewWalletDone);
      });

  /// Opens the Import Wallet sheet. Like any sheet, it does not open over
  /// another.
  Future<void> openImportWallet() => _ref.read(shellSheetProvider.notifier).open(ShellSheet.importWallet);

  /// Opens the Connect Cold Wallet sheet. Like any sheet, it does not open
  /// over another, and it opens only while cold wallets are offered.
  Future<void> openConnectColdWallet() => _ref.read(shellSheetProvider.notifier).open(ShellSheet.connectColdWallet);

  /// Saves [address] as an account of the cold wallet [coldWalletTarget]
  /// picks, or of a new one, after the navigation asked for before and once
  /// no wallet is being removed ([walletSlotsProvider]), one at a time so two
  /// never take the same slot. Throws [ColdWalletAlreadyInApp] when the
  /// address is already here, checked against storage, and whatever a failed
  /// write throws.
  Future<Account> connectColdWallet(String address) async {
    Account? saved;
    await _ref
        .read(shellNavigationProvider.notifier)
        .run(
          () => _ref.read(walletSlotsProvider).run(() async {
            if (!_ref.mounted) return;
            final service = _ref.read(accountsServiceProvider);
            final settings = _ref.read(settingsServiceProvider);
            final accounts = await service.getAccounts();
            final multisigs = await settings.getMultisigAccounts();
            if (!_ref.mounted) return;
            if (accounts.any((account) => account.accountId == address) ||
                multisigs.any((multisig) => multisig.accountId == address) ||
                _ref.read(creatingMultisigsProvider).any((multisig) => multisig.accountId == address)) {
              throw const ColdWalletAlreadyInApp();
            }
            final target = coldWalletTarget(
              accounts,
              activeAccountId: (await settings.getActiveAccount())?.account.accountId,
            );
            final account = Account(
              walletIndex: target.walletIndex,
              index: await settings.getNextFreeAccountIndex(target.walletIndex),
              name: target.name,
              accountId: address,
              accountType: AccountType.keystone,
            );
            await service.addAccount(account);
            saved = account;
          }),
        );
    return saved ?? (throw StateError('The cold wallet $address was not saved.'));
  }

  /// Shows [account], just connected, once its sheet has closed: it becomes
  /// the active account with its wallet open. A switch that fails says so,
  /// and the account is there all the same.
  Future<void> finishConnectColdWallet(Account account) => _ref.read(shellNavigationProvider.notifier).run(() async {
    if (!_ref.mounted) return;
    _ref.read(keptOpenWalletsProvider.notifier).keepOpen(account.walletIndex);
    // Before the list reloads: the switch reads which wallet is being left.
    await _ref.read(sidebarNavigatorProvider).showInStep(RegularAccount(account));
    if (!_ref.mounted) return;
    _ref.invalidate(accountsProvider);
    unawaited(registerForRemoteNotificationsBestEffort(_ref.read, insertAddress: account.accountId));
  });

  /// Opens the Create Multisig sheet. Like any sheet, it does not open over
  /// another, and it opens only on an account that can create one.
  Future<void> openCreateMultisig() => _ref.read(shellSheetProvider.notifier).open(ShellSheet.createMultisig);

  /// Opens the Manage Multisigs sheet. Like any sheet, it does not open over
  /// another.
  Future<void> openManageMultisigs() => _ref.read(shellSheetProvider.notifier).open(ShellSheet.manageMultisigs);

  /// Adds [multisig] under the lowest default name that neither a saved
  /// multisig nor one being created has, after the navigation asked for
  /// before, one at a time so two never take the same name. A write that
  /// fails is thrown.
  Future<void> addMultisig(MultisigAccount multisig) => _ref.read(shellNavigationProvider.notifier).run(() async {
    if (!_ref.mounted) return;
    final saved = await _ref.read(settingsServiceProvider).getMultisigAccounts();
    final pending = _ref.read(pendingMultisigCreationsProvider.notifier);
    await pending.ready;
    if (!_ref.mounted) return;
    final name = nextDefaultMultisigName(_ref.read(l10nProvider), [
      ...saved,
      ...pending.records.map((record) => record.draft),
    ]);
    await _ref.read(multisigAccountsProvider.notifier).add(multisig.copyWith(name: name));
    if (_ref.mounted) _ref.read(keptOpenMultisigsProvider.notifier).keepOpen();
  });

  /// Removes [multisig] from this app, after the navigation asked for
  /// before. A write that fails is thrown.
  Future<void> removeMultisig(MultisigAccount multisig) => _ref.read(shellNavigationProvider.notifier).run(() async {
    if (_ref.mounted) await disconnect(multisig);
  });

  /// Shows the wallet of [root], just imported, once its sheet has closed:
  /// a field taking the focus under a sheet would lose it as the sheet left.
  /// Its first account becomes active, unless the chain scan chose another
  /// of its accounts because the first has no history. Its heading is then
  /// ready to be named; with the sidebar hidden there is none, so a note by
  /// the account's name says the wallet is in.
  Future<void> finishImport(Account root) => _ref.read(shellNavigationProvider.notifier).run(() async {
    if (!_ref.mounted) return;
    final walletIndex = root.walletIndex;
    final RegularAccount target;
    try {
      final active = await _ref.read(settingsServiceProvider).getActiveAccount();
      final chosenId = active is RegularAccount && active.account.walletIndex == walletIndex
          ? active.account.accountId
          : root.accountId;
      // From storage: the scan made its choice active under the name it was
      // found with, before the account was given its own.
      final accounts = await _ref.read(accountsServiceProvider).getAccounts();
      target = RegularAccount(accounts.firstWhere((account) => account.accountId == chosenId));
    } catch (e) {
      quantusPrint('Showing the imported wallet failed: $e');
      if (_ref.mounted) _ref.read(accountSwitchFailureProvider.notifier).report(RegularAccount(root), e);
      return;
    }
    if (!_ref.mounted) return;
    await _showAddedWallet(target, sidebarHiddenNote: _ref.read(l10nProvider).desktopImportDone);
  });

  /// Shows the wallet of [target], just added to the app: its group open and
  /// [target] the active account, with the wallet's heading ready to be
  /// named. With the sidebar hidden there is no heading, so
  /// [sidebarHiddenNote] by the account's name says the wallet is in.
  Future<void> _showAddedWallet(RegularAccount target, {required String sidebarHiddenNote}) async {
    final walletIndex = target.account.walletIndex;
    _ref.read(keptOpenWalletsProvider.notifier).keepOpen(walletIndex);
    await _ref.read(sidebarNavigatorProvider).showInStep(target);
    if (!_ref.mounted) return;

    // A switch that failed has said so, and the wallet is there all the same.
    if (_ref.read(activeAccountProvider).value?.account.accountId != target.account.accountId) return;
    if (_ref.read(sidebarVisibleProvider)) {
      startRenameWallet(walletIndex);
    } else {
      _ref
          .read(accountNoteProvider.notifier)
          .show(AccountNote(accountId: target.account.accountId, message: sidebarHiddenNote, isError: false));
    }
  }

  /// Says on the active account that what was being added is not: [message],
  /// or that the account could not be added. The active account is read from
  /// storage: just after a wallet's removal it is still being read again.
  Future<void> _noteNotAdded(Object error, {String? message}) async {
    quantusPrint('Adding an account or a wallet failed: $error');
    final String? activeId;
    try {
      activeId = (await _ref.read(settingsServiceProvider).getActiveAccount())?.account.accountId;
    } catch (e) {
      quantusPrint('The active account could not be read to say so: $e');
      return;
    }
    if (activeId == null || !_ref.mounted) return;
    _ref
        .read(accountNoteProvider.notifier)
        .show(
          AccountNote(
            accountId: activeId,
            message: message ?? _ref.read(l10nProvider).createAccountErrorCouldNotAdd,
            isError: true,
          ),
        );
  }

  /// Does [action] on the account active once the navigation asked for
  /// before has finished, as Receive and Send open on it: a shortcut pressed
  /// while an account switch is being saved is meant for the account switched
  /// to. Nothing is done when that account's menu does not offer [action], or
  /// when the switch failed ([ShellNavigation.cancelPending]); a sheet does
  /// not open over another.
  Future<void> runOnActive(AccountAction action) => _ref.read(shellNavigationProvider.notifier).run(() async {
    if (!_ref.mounted) return;
    final account = _ref.read(activeAccountProvider).value?.account;
    final accounts = _ref.read(accountsProvider).value;
    if (account == null || accounts == null || !_offers(account, accounts, action)) {
      quantusPrint('${action.name} is not offered on the active account; nothing is done.');
      return;
    }
    void showInfo(AccountInfoStart start) {
      _ref.read(accountInfoTargetProvider.notifier).set(AccountInfoTarget(account.accountId, start: start));
      _ref.read(shellSheetProvider.notifier).openInStep(ShellSheet.accountInfo);
    }

    switch (action) {
      case AccountAction.getInfo || AccountAction.showSigners:
        showInfo(AccountInfoStart.info);
      case AccountAction.copyAddress:
        await copy(account, CopiedValue.address);
      case AccountAction.copyInnerHash:
        await copy(account, CopiedValue.innerHash);
      case AccountAction.rename:
        // As [startRename]: in its row when the sidebar shows.
        if (_ref.read(sidebarVisibleProvider)) {
          _ref.read(sidebarRenameProvider.notifier).start(RenameAccount(account.accountId));
        } else {
          showInfo(AccountInfoStart.rename);
        }
      case AccountAction.showRecoveryPhrase:
        showInfo(AccountInfoStart.recoveryPhrase);
      case AccountAction.disconnect:
        showInfo(AccountInfoStart.disconnect);
    }
  });

  /// Whether [account]'s menu offers [action], by wallet_core's rules. An
  /// account no longer among [accounts], as just after a change, offers none.
  static bool _offers(BaseAccount account, List<Account> accounts, AccountAction action) {
    final items = switch (account) {
      final Account account when accounts.any((a) => a.accountId == account.accountId) => accountMenuOf(
        account,
        accounts,
      ),
      MultisigAccount() => multisigMenu,
      _ => const <AccountMenuItem>[],
    };
    return switch (action) {
      AccountAction.getInfo => items.contains(AccountMenuItem.showAddress) || items.contains(AccountMenuItem.innerHash),
      AccountAction.copyAddress => items.contains(AccountMenuItem.showAddress),
      AccountAction.copyInnerHash => items.contains(AccountMenuItem.innerHash),
      AccountAction.rename => items.contains(AccountMenuItem.rename),
      AccountAction.showRecoveryPhrase => items.contains(AccountMenuItem.recoveryPhrase),
      AccountAction.showSigners => items.contains(AccountMenuItem.multisigDetails),
      AccountAction.disconnect => items.contains(AccountMenuItem.disconnect),
    };
  }

  /// Opens Settings on the recovery phrase of the wallet at [walletIndex];
  /// [prompt] is set when the reminder was tapped.
  Future<void> openRecoveryPhrase(int walletIndex, {BackupPrompt? prompt}) {
    _ref.read(recoveryPhraseTargetProvider.notifier).set(walletIndex, prompt: prompt);
    return _ref.read(shellSheetProvider.notifier).open(ShellSheet.settings);
  }

  /// Copies [value] of [account] and notes it on the account's row. A copy
  /// that fails is noted as a failure, and the clipboard is left as it was.
  Future<void> copy(BaseAccount account, CopiedValue value) async {
    final l10n = _ref.read(l10nProvider);
    final notes = _ref.read(accountNoteProvider.notifier);
    try {
      final text = switch (value) {
        CopiedValue.address => account.accountId,
        CopiedValue.innerHash => await _innerHashOf(account),
      };
      await Clipboard.setData(ClipboardData(text: text));
    } catch (e) {
      quantusPrint('Copying from ${account.accountId} failed: $e');
      notes.show(
        AccountNote(accountId: account.accountId, message: l10n.desktopAccountCopyFailed(_reason(e)), isError: true),
      );
      return;
    }
    notes.show(
      AccountNote(
        accountId: account.accountId,
        message: switch (value) {
          CopiedValue.address => l10n.desktopAccountAddressCopied,
          CopiedValue.innerHash => l10n.desktopAccountInnerHashCopied,
        },
        isError: false,
      ),
    );
  }

  Future<String> _innerHashOf(BaseAccount account) async {
    if (account is! Account || account.accountType != AccountType.encrypted) {
      throw StateError('${account.accountId} has no inner hash');
    }
    final keyPair = await _ref.read(encryptedAccountServiceProvider(account.walletIndex)).receiveKeyPair();
    return keyPair.rewardsPreimageHex;
  }

  /// Renames [account] to [entered], trimmed. A blank or unchanged name is
  /// not written; what [entered] came to is returned either way. A write
  /// that fails is thrown.
  Future<NameEdit> rename(BaseAccount account, String entered) async {
    final edit = nameEditOf(account.name, entered);
    if (edit case NameChanged(:final name)) {
      switch (account) {
        case Account():
          await _ref.read(accountsServiceProvider).updateAccountName(account, name);
          _refreshAccounts();
        case MultisigAccount():
          await _ref.read(multisigAccountsProvider.notifier).updateName(account, name);
          _ref.invalidate(activeAccountProvider);
        default:
          throw StateError('${account.accountId} cannot be renamed');
      }
    }
    return edit;
  }

  /// Disconnects [account], or a multisig. Asking first, and asking for
  /// approval to delete a wallet, is the caller's: [approved] is how the
  /// account goes ([disconnectPlanOf]) as the user was shown it and agreed.
  /// A caller that shows none leaves it out, and it is then the plan as
  /// storage has the accounts when this is asked.
  ///
  /// An account is removed once no wallet is being added or removed
  /// ([walletSlotsProvider]), and through to its end before one may be: the
  /// last account of a wallet frees its number. If by its turn the account
  /// would go another way than was agreed, as when it has become its
  /// wallet's last and would take the recovery phrase with it, nothing is
  /// removed and [DisconnectPlanChanged] is thrown. A removal that fails is
  /// thrown, and nothing changes.
  Future<void> disconnect(BaseAccount account, {DisconnectPlan? approved}) async {
    switch (account) {
      case MultisigAccount():
        await _ref.read(multisigAccountsProvider.notifier).remove(account.accountId);
        _ref.invalidate(activeAccountProvider);
      case Account():
        final agreed =
            approved ??
            disconnectPlanOf(account, await _ref.read(accountsServiceProvider).getAccounts()) ??
            (throw StateError('${account.accountId} cannot be disconnected'));
        await _ref.read(walletSlotsProvider).run(() => _disconnectAccount(account, agreed));
      default:
        throw StateError('${account.accountId} cannot be disconnected');
    }
  }

  /// [disconnect] for an account of a wallet, in [walletSlotsProvider]'s turn.
  /// How it goes is read again then, from storage, as the accounts are once
  /// the change before it has finished, and is carried out only if it is
  /// still [agreed].
  Future<void> _disconnectAccount(Account account, DisconnectPlan agreed) async {
    final service = _ref.read(accountsServiceProvider);
    final accounts = await service.getAccounts();
    final current = accounts.any((a) => a.accountId == account.accountId) ? disconnectPlanOf(account, accounts) : null;
    if (current != agreed) {
      // What shows the accounts may have missed the change that caused this.
      _refreshAccounts();
      throw DisconnectPlanChanged(current);
    }
    switch (agreed) {
      case DisconnectAccount():
        await service.removeAccount(account);
      case DisconnectHardware():
        await service.removeAccount(account);
        // A hardware wallet goes with its last account, and its index
        // goes to the next wallet added.
        final walletRemains = accounts.any(
          (a) => a.walletIndex == account.walletIndex && a.accountId != account.accountId,
        );
        if (!walletRemains) _forgetWallet(account.walletIndex);
      case DisconnectWallet(:final walletIndex):
        await _removeWallet(walletIndex);
    }
    _refreshAccounts();
  }

  /// Opens the Disconnect Wallet sheet on the software wallet at
  /// [walletIndex]. Like any sheet, it does not open over another.
  Future<void> openDisconnectWallet(int walletIndex) {
    _ref.read(disconnectWalletTargetProvider.notifier).set(walletIndex);
    return _ref.read(shellSheetProvider.notifier).open(ShellSheet.disconnectWallet);
  }

  /// Disconnects the whole software wallet at [walletIndex]: every account
  /// in it, its Encrypted account and its recovery phrase. Asking first, and
  /// asking for approval, is the caller's. Only a wallet [canDisconnectWallet]
  /// allows goes, once no wallet is being added or removed
  /// ([walletSlotsProvider]), and through to its end before one may be. A
  /// removal that fails is thrown, and nothing changes.
  Future<void> disconnectWallet(int walletIndex) =>
      _ref.read(walletSlotsProvider).run(() => _disconnectWallet(walletIndex));

  Future<void> _disconnectWallet(int walletIndex) async {
    final accounts = await _ref.read(accountsServiceProvider).getAccounts();
    final multisigs = _ref.read(multisigAccountsProvider).value ?? const <MultisigAccount>[];
    final wallet = groupWallets(
      accounts: accounts,
      multisigs: multisigs,
    ).wallets.where((w) => w.walletIndex == walletIndex).firstOrNull;
    if (wallet == null || !canDisconnectWallet(wallet)) {
      throw StateError('Wallet $walletIndex cannot be disconnected');
    }
    await _removeWallet(walletIndex);
    _refreshAccounts();
  }

  /// Removes the wallet at [walletIndex] from the device's storage, and what
  /// this app kept for it ([_forgetWallet]).
  Future<void> _removeWallet(int walletIndex) async {
    await _ref.read(accountsServiceProvider).removeWallet(walletIndex);
    _forgetWallet(walletIndex);
  }

  /// What this app kept for the wallet at [walletIndex], just removed, goes:
  /// whether it was open, its place in the sidebar, and its settings, so the
  /// next wallet added at its index starts without them.
  void _forgetWallet(int walletIndex) {
    _ref.read(keptOpenWalletsProvider.notifier).forget(walletIndex);
    _ref.read(sidebarOrderProvider.notifier).forgetWallet(walletIndex);
    walletSettingsProviders(walletIndex).forEach(_ref.invalidate);
  }

  /// The accounts and the active one are read again, as after any change to
  /// them ([invalidateAccountProviders]).
  void _refreshAccounts() {
    _ref.invalidate(accountsProvider);
    _ref.invalidate(activeAccountProvider);
  }

  static String _reason(Object error) => switch (error) {
    PlatformException(:final message?) => message,
    _ => '$error',
  };
}
