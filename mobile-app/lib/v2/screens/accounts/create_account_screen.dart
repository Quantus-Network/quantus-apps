import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/services/remote_notifications_registration.dart';
import 'package:wallet_core/utils/account_utils.dart';
import 'package:resonance_network_wallet/v2/components/name_field.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/accounts_navigation.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/add_hardware_account_screen.dart';

class CreateAccountScreen extends ConsumerStatefulWidget {
  const CreateAccountScreen({super.key});

  @override
  ConsumerState<CreateAccountScreen> createState() => _CreateAccountScreenState();
}

class _CreateAccountScreenState extends ConsumerState<CreateAccountScreen> {
  final _accountName = TextEditingController();
  final _accountsService = AccountsService();

  List<Account> _accounts = [];
  int _walletIndex = 0;
  bool _isLoading = false;

  bool get _isDisabled => _accountName.text.trim().isEmpty || _isLoading;

  bool _isHardwareWallet(List<Account> accounts) {
    return accounts.isNotEmpty && accounts.every((a) => a.accountType == AccountType.keystone);
  }

  Future<void> _createAccount() async {
    final selectedWalletAccounts = _accounts.where((a) => a.walletIndex == _walletIndex).toList();
    final enableHardwareWallet = ref.read(remoteConfigProvider).enableKeystoneHardwareWallet;
    if (enableHardwareWallet && _isHardwareWallet(selectedWalletAccounts)) {
      Navigator.push(context, MaterialPageRoute(builder: (_) => AddHardwareAccountScreen(walletIndex: _walletIndex)));
      return;
    }

    setState(() => _isLoading = true);
    try {
      final l10n = ref.read(l10nProvider);
      final draft = await SealedWalletKeyStore.withPrompt(
        l10n.createAccountAppBarTitle,
        () => _accountsService.createNewAccount(walletIndex: _walletIndex),
      );
      final accountToSave = draft.copyWith(name: _accountName.text.trim());
      await _accountsService.addAccount(accountToSave);

      invalidateAccountProviders(ref);
      unawaited(registerForRemoteNotificationsBestEffort(ref.read, insertAddress: accountToSave.accountId));

      if (mounted) returnToAccountsScreen(context, ref, highlightAccountId: accountToSave.accountId);
    } on SealedKeyError catch (e) {
      if (e.failure == SealedKeyFailure.cancelled || e.failure == SealedKeyFailure.notRecognised) return;
      quantusPrint('[CreateAccount] sealed key error: ${e.failure.name}: ${e.detail}');
      if (mounted) {
        final l10n = ref.read(l10nProvider);
        context.showErrorToaster(message: l10n.createAccountErrorCouldNotAdd);
      }
    } catch (e, st) {
      quantusPrint('[CreateAccount] create account error: $e\n$st');
      if (mounted) {
        final l10n = ref.read(l10nProvider);
        context.showErrorToaster(message: l10n.createAccountErrorCouldNotAdd);
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();

    final activeAccount = ref.read(activeAccountProvider).value;
    _accounts = ref.read(accountsProvider).value ?? <Account>[];
    _walletIndex = walletIndexForActiveAccount(_accounts, activeAccount);

    final l10n = ref.read(l10nProvider);
    _accountName.text = l10n.createAccountDefaultName(_accounts.length + 1);
    _accountName.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _accountName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.createAccountAppBarTitle),
      mainContent: NameField(controller: _accountName, subtitle: l10n.createAccountSubtitle),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: l10n.createAccountButton,
          onTap: _createAccount,
          isLoading: _isLoading,
          isDisabled: _isDisabled,
        ),
      ),
    );
  }
}
