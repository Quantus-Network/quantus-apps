import 'dart:async';

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_settings_providers.dart';
import 'package:wallet_core/services/remote_notifications_registration.dart';
import 'package:wallet_core/utils/account_menu.dart';
import 'package:resonance_network_wallet/v2/components/menu_row.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/account_details_screen.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/accounts_navigation.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/edit_account_screen.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/inner_hash_screen.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/zk_wallet_screen.dart';
import 'package:resonance_network_wallet/v2/screens/settings/recovery_phrase_confirmation_screen.dart';

class AccountMenuScreen extends ConsumerWidget {
  final Account initialAccount;

  /// When true, this screen is shown right after creating an account: it shows a
  /// Done button (instead of a back button) that returns to the accounts list.
  final bool isPostCreation;

  const AccountMenuScreen({super.key, required this.initialAccount, this.isPostCreation = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);

    final accounts = ref.watch(accountsProvider);
    final account = accounts.value?.firstWhereOrNull((a) => a.accountId == initialAccount.accountId) ?? initialAccount;
    final isEncrypted = account.accountType == AccountType.encrypted;
    final canShowRecoveryPhrase = account.accountType == AccountType.local;

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.accountMenuTitle, showBackButton: !isPostCreation),
      mainContent: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 8),
          _ProfileHeader(account: account),
          const SizedBox(height: 68),
          MenuRow(
            label: l10n.accountMenuAccountName,
            value: account.name,
            onTap: isEncrypted ? null : () => openNameEditor(context, ref, account),
          ),
          const SizedBox(height: 4),
          const MenuDivider(),
          const SizedBox(height: 12),
          if (account.coldBacked)
            MenuRow(label: l10n.zkSync, onTap: () => openAddressDetails(context, account))
          else if (isEncrypted)
            MenuRow(label: l10n.accountMenuInnerHash, onTap: () => openInnerHash(context, account))
          else
            MenuRow(label: l10n.accountMenuAddressDetails, onTap: () => openAddressDetails(context, account)),
          if (canShowRecoveryPhrase) ...[
            const SizedBox(height: 4),
            const MenuDivider(),
            const SizedBox(height: 12),
            MenuRow(label: l10n.accountMenuShowRecoveryPhrase, onTap: () => openRecoveryPhrase(context, account)),
          ],
        ],
      ),
      bottomContent: _buildBottomContent(context, ref, l10n, account),
    );
  }

  Widget? _buildBottomContent(BuildContext context, WidgetRef ref, AppLocalizations l10n, Account account) {
    if (isPostCreation) {
      return ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: l10n.accountMenuDone,
          onTap: () => returnToAccountsScreen(context, ref, highlightAccountId: account.accountId),
        ),
      );
    }
    if (!canDisconnect(ref, account)) return null;
    return ScaffoldBaseBottomContent(
      child: QuantusButton.simple(
        label: l10n.accountMenuDisconnect,
        variant: ButtonVariant.danger,
        onTap: () => disconnect(context, ref, account),
      ),
    );
  }

  static DisconnectPlan? _planOf(WidgetRef ref, Account account) =>
      disconnectPlanOf(account, ref.read(accountsProvider).requireValue);

  /// Whether [account] can be disconnected; see [disconnectPlanOf].
  static bool canDisconnect(WidgetRef ref, Account account) => _planOf(ref, account) != null;

  static Future<void> disconnect(BuildContext context, WidgetRef ref, Account account) {
    return switch (_planOf(ref, account)) {
      DisconnectHardware() => _onDisconnectHardware(context, ref, account),
      DisconnectAccount() => _onDisconnectAccount(context, ref, account),
      DisconnectWallet(:final walletIndex, :final walletNumber) => _onDisconnectWallet(
        context,
        ref,
        account,
        walletIndex: walletIndex,
        walletNumber: walletNumber,
      ),
      null => throw StateError('${account.accountId} cannot be disconnected'),
    };
  }

  static Future<void> _onDisconnectHardware(BuildContext context, WidgetRef ref, Account account) async {
    final l10n = ref.read(l10nProvider);
    final confirmed = await showConfirmActionSheet(
      context,
      title: l10n.accountMenuDisconnectHardwareTitle,
      message: l10n.accountMenuDisconnectHardwareMessage(account.name),
      confirmLabel: l10n.accountMenuDisconnect,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await _performRemoveAccount(context, ref, account);
  }

  static Future<void> _onDisconnectAccount(BuildContext context, WidgetRef ref, Account account) async {
    final l10n = ref.read(l10nProvider);
    final confirmed = await showConfirmActionSheet(
      context,
      title: l10n.accountMenuDisconnectAccountTitle,
      message: l10n.accountMenuDisconnectAccountMessage(account.name),
      confirmLabel: l10n.accountMenuDisconnect,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await _performRemoveAccount(context, ref, account);
  }

  /// The last account of its wallet takes the entire wallet (and its recovery
  /// phrase) with it, after a second confirmation.
  static Future<void> _onDisconnectWallet(
    BuildContext context,
    WidgetRef ref,
    Account account, {
    required int walletIndex,
    required int walletNumber,
  }) async {
    final l10n = ref.read(l10nProvider);
    final confirmWallet = await showConfirmActionSheet(
      context,
      title: l10n.accountMenuDisconnectWalletTitle(walletNumber),
      message: l10n.accountMenuDisconnectWalletMessage(account.name, walletNumber),
      confirmLabel: l10n.accountMenuDisconnectWalletConfirm,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (!confirmWallet || !context.mounted) return;

    final confirmDelete = await showConfirmActionSheet(
      context,
      title: l10n.accountMenuDeleteWalletTitle,
      message: l10n.accountMenuDeleteWalletMessage(walletNumber),
      confirmLabel: l10n.accountMenuDeleteWalletConfirm,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (!confirmDelete || !context.mounted) return;

    await _performRemoveWallet(context, ref, walletIndex);
  }

  static Future<void> _performRemoveAccount(BuildContext context, WidgetRef ref, Account account) async {
    final l10n = ref.read(l10nProvider);
    try {
      await AccountsService().removeAccount(account);
      // Not waited for: the push service may be slow to answer, or not answer.
      unawaited(unregisterRemovedAddressesBestEffort(ref.read, accounts: [account]));
      invalidateAccountProviders(ref);
      // Read again: a hardware wallet goes with its last account, and the
      // next wallet added takes its index.
      walletSettingsProviders(account.walletIndex).forEach(ref.invalidate);
      if (context.mounted) returnToAccountsScreen(context, ref);
    } catch (e, st) {
      quantusPrint('[AccountMenu] disconnect account error: $e\n$st');
      if (context.mounted) context.showErrorToaster(message: l10n.accountMenuDisconnectError);
    }
  }

  static Future<void> _performRemoveWallet(BuildContext context, WidgetRef ref, int walletIndex) async {
    final l10n = ref.read(l10nProvider);
    try {
      final accounts = AccountsService();
      final removed = (await accounts.getAccounts()).where((a) => a.walletIndex == walletIndex).toList();
      await accounts.removeWallet(walletIndex);
      // Not waited for: the push service may be slow to answer, or not answer.
      unawaited(unregisterRemovedAddressesBestEffort(ref.read, accounts: removed));
      invalidateAccountProviders(ref);
      walletSettingsProviders(walletIndex).forEach(ref.invalidate);
      if (context.mounted) returnToAccountsScreen(context, ref);
    } catch (e, st) {
      quantusPrint('[AccountMenu] disconnect wallet error: $e\n$st');
      if (context.mounted) context.showErrorToaster(message: l10n.accountMenuDisconnectError);
    }
  }

  static Future<void> openNameEditor(BuildContext context, WidgetRef ref, Account current) async {
    await Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => EditAccountScreen(initialAccount: current)));
    if (!context.mounted) return;
    ref.invalidate(accountsProvider);
  }

  static void openRecoveryPhrase(BuildContext context, Account account) {
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => RecoveryPhraseConfirmationScreen(walletIndex: account.walletIndex)));
  }

  static void openAddressDetails(BuildContext context, Account account) {
    if (account.coldBacked) {
      ZkWalletScreen.open(context, account);
      return;
    }
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => AccountDetailsScreen(accountId: account.accountId)));
  }

  static void openInnerHash(BuildContext context, Account account) {
    Navigator.of(
      context,
    ).push<void>(MaterialPageRoute(builder: (_) => InnerHashScreen(walletIndex: account.walletIndex)));
  }
}

class _ProfileHeader extends StatelessWidget {
  final Account account;

  const _ProfileHeader({required this.account});

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return Column(
      children: [
        if (account.accountType == AccountType.encrypted)
          const EncryptedLockBadge(size: 96)
        else
          AccountBadge.account(account: account, isActive: true, size: 96, textStyle: text.titleHero),
        const SizedBox(height: 12),
        Text(
          account.name,
          style: text.titleHero.copyWith(color: colors.textContent),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
