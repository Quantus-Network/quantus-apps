import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/import_wallet_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/welcome_page.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// What fills the window while the device has no wallet: Welcome, and the
/// import page it opens.
///
/// [createWallet] and [importWallet] do the work; [onFinished] is called once
/// the wallet is there.
class OnboardingFlow extends ConsumerStatefulWidget {
  const OnboardingFlow({super.key, required this.createWallet, required this.importWallet, required this.onFinished});

  final Future<void> Function() createWallet;
  final ImportWallet importWallet;
  final VoidCallback onFinished;

  @override
  ConsumerState<OnboardingFlow> createState() => _OnboardingFlowState();
}

class _OnboardingFlowState extends ConsumerState<OnboardingFlow> {
  bool _isOnImportPage = false;
  bool _isCreating = false;
  String? _createError;

  Future<void> _createWallet() async {
    setState(() {
      _isCreating = true;
      _createError = null;
    });

    try {
      await widget.createWallet();
      if (mounted) widget.onFinished();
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

  @override
  Widget build(BuildContext context) {
    if (_isOnImportPage) {
      return ImportWalletPage(
        importWallet: widget.importWallet,
        onImported: widget.onFinished,
        onBack: () => setState(() => _isOnImportPage = false),
      );
    }
    return WelcomePage(
      isCreating: _isCreating,
      error: _createError,
      onCreateWallet: _createWallet,
      onImportWallet: () => setState(() => _isOnImportPage = true),
    );
  }
}
