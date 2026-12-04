import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/wallet_password_provider.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';
import 'package:quantus_desktop_wallet/ui/components/recovery_phrase_input.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/choose_password_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/import_wallet_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/wallet_created_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/welcome_page.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/wallet_creation_service.dart';

enum _Step { welcome, importWallet, choosePassword, walletCreated }

/// What fills the window while the device has no wallet: Welcome, then either
/// a new wallet and the page that announces it, or the import page.
///
/// On Linux the wallet password that seals the recovery phrase (finding 67)
/// is chosen before anything is saved: after Create New Wallet, and after
/// the phrase to import, which [checkPhrase] checks first. Once a wallet is
/// saved under it, the password stays, even when what follows the save
/// fails: trying again then asks for the same password and opens the wallet.
///
/// [createWallet] and [importWallet] do the work; [onFinished] is called once
/// the wallet is there and the user is done here.
class OnboardingFlow extends ConsumerStatefulWidget {
  const OnboardingFlow({
    super.key,
    required this.createWallet,
    required this.importWallet,
    required this.checkPhrase,
    required this.onFinished,
  });

  final Future<Account> Function() createWallet;
  final ImportWallet importWallet;

  /// Checks a recovery phrase as importing it does, before anything is
  /// saved, and answers the phrase to import; throws why it cannot be.
  final Future<String> Function(String mnemonic) checkPhrase;
  final VoidCallback onFinished;

  @override
  ConsumerState<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<OnboardingFlow> {
  _Step _step = _Step.welcome;
  bool _isCreating = false;
  String? _createError;
  Account? _created;

  /// The checked phrase the password page imports; null when it creates.
  String? _phraseToImport;

  /// The phrase typed on the import page, kept for a way back to it.
  String? _typedPhrase;

  bool _isSealing = false;
  String? _sealError;

  /// Whether a wallet was saved under the chosen password though creating or
  /// importing it failed after: the password then seals that wallet's
  /// phrase, so it is neither chosen again nor forgotten here.
  bool _walletSaved = false;

  bool get _needsWalletPassword => defaultTargetPlatform == TargetPlatform.linux;

  Future<void> _createWallet() async {
    setState(() {
      _isCreating = true;
      _createError = null;
    });

    try {
      final account = await widget.createWallet();
      if (!mounted) return;
      setState(() {
        _created = account;
        _step = _Step.walletCreated;
      });
    } catch (e) {
      quantusPrint('Wallet creation failed: $e');
      if (mounted) {
        final l10n = ref.read(l10nProvider);
        setState(
          () => _createError = isWindowsHelloCancelled(e)
              ? l10n.desktopWindowsHelloCancelledNotSaved
              : l10n.createWalletRecoveryPhraseSaveError('$e'),
        );
      }
    } finally {
      if (mounted) setState(() => _isCreating = false);
    }
  }

  void _toPassword({String? phraseToImport}) => setState(() {
    _phraseToImport = phraseToImport;
    _sealError = null;
    _step = _Step.choosePassword;
  });

  Future<void> _continueWithPhrase(String mnemonic) async {
    final phrase = await widget.checkPhrase(mnemonic);
    if (!mounted) return;
    _typedPhrase = mnemonic;
    _toPassword(phraseToImport: phrase);
  }

  /// Seals with [password] from now on, then creates or imports the wallet.
  Future<void> _sealWith(String password) async {
    final phrase = _phraseToImport;
    final l10n = ref.read(l10nProvider);
    setState(() {
      _isSealing = true;
      _sealError = null;
    });

    try {
      final seal = ref.read(walletPasswordSealProvider);
      if (!_walletSaved) {
        await seal.choose(password);
      } else if (!await seal.verify(password)) {
        if (mounted) setState(() => _sealError = l10n.desktopWalletPasswordWrong);
        return;
      } else if (await ref.read(settingsServiceProvider).getHasWallet()) {
        // The wallet is there: what failed after saving it is not tried again.
        if (mounted) widget.onFinished();
        return;
      }
      if (phrase == null) {
        final account = await widget.createWallet();
        if (!mounted) return;
        setState(() {
          _created = account;
          _step = _Step.walletCreated;
        });
      } else {
        await widget.importWallet(phrase, onScanFailed: _askToScanAgain);
        if (mounted) widget.onFinished();
      }
    } on InvalidRecoveryPhraseException catch (e) {
      if (mounted) setState(() => _sealError = e.message);
    } catch (e) {
      quantusPrint('Wallet ${phrase == null ? 'creation' : 'import'} failed: $e');
      final saved = _walletSaved || await _isWalletSaved();
      if (mounted) {
        setState(() {
          _walletSaved = saved;
          _sealError = phrase == null ? l10n.createWalletRecoveryPhraseSaveError('$e') : '$e';
        });
      }
    } finally {
      if (mounted) setState(() => _isSealing = false);
    }
  }

  /// Whether a wallet is saved now, after creating or importing one failed;
  /// true when that cannot be told, so a key that may seal a saved phrase is
  /// kept.
  Future<bool> _isWalletSaved() async {
    try {
      return await ref.read(settingsServiceProvider).getHasWallet();
    } catch (e) {
      quantusPrint('Could not tell whether the wallet was saved: $e');
      return true;
    }
  }

  Future<bool> _askToScanAgain(Object error) async {
    if (!mounted) return false;
    return askToScanImportAgain(context, ref.read(l10nProvider));
  }

  /// Leaves the password page, and with it the password: none is kept.
  void _leavePassword() {
    unawaited(ref.read(walletPasswordSealProvider).forget());
    setState(() => _step = _phraseToImport == null ? _Step.welcome : _Step.importWallet);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    return switch (_step) {
      _Step.welcome => WelcomePage(
        isCreating: _isCreating,
        error: _createError,
        onCreateWallet: _needsWalletPassword ? _toPassword : _createWallet,
        onImportWallet: () => setState(() {
          _typedPhrase = null;
          _step = _Step.importWallet;
        }),
      ),
      _Step.importWallet => ImportWalletPage(
        importWallet: widget.importWallet,
        onImported: widget.onFinished,
        onBack: () => setState(() => _step = _Step.welcome),
        continueWith: _needsWalletPassword ? _continueWithPhrase : null,
        initialPhrase: _typedPhrase,
      ),
      _Step.choosePassword => ChoosePasswordPage(
        actionLabel: _phraseToImport == null ? l10n.desktopWalletPasswordCreateWallet : l10n.welcomeImportWallet,
        isBusy: _isSealing,
        error: _sealError,
        onChosen: (password) => unawaited(_sealWith(password)),
        // A saved wallet's password stays: there is no way back to choose another.
        onBack: _walletSaved ? null : _leavePassword,
      ),
      _Step.walletCreated => WalletCreatedPage(account: _created!, onGoToWallet: widget.onFinished),
    };
  }
}
