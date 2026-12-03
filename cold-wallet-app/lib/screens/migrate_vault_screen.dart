import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/cold_icon.dart';
import 'package:quantus_cold_wallet/components/password_field.dart';
import 'package:quantus_cold_wallet/components/reset_wallet_dialog.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';

/// One-time migration from an earlier vault-based app version to the sealed
/// store: opens the legacy vault (via device key or password), seals the phrase
/// behind OS user presence, verifies read-back, and removes the old vault.
class MigrateVaultScreen extends ConsumerStatefulWidget {
  const MigrateVaultScreen({super.key});

  @override
  ConsumerState<MigrateVaultScreen> createState() => _MigrateVaultScreenState();
}

class _MigrateVaultScreenState extends ConsumerState<MigrateVaultScreen> {
  final _password = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit(bool needsPassword) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (!await ref.refresh(sealAvailableProvider.future)) return;
      if (!mounted) return;
      final moved = await ref.read(walletControllerProvider.notifier).migrateLegacy(_password.text);
      if (!moved && mounted) {
        setState(
          () => _error = needsPassword
              ? 'Incorrect password'
              : 'This device can no longer open the wallet on its own. Enter its password, or tap Reset wallet below '
                    'and restore from your recovery phrase if you never set one.',
        );
      }
    } on VaultAccessCancelled {
      if (mounted) setState(() => _error = 'Cancelled. Your wallet has not moved yet.');
    } on KeyRefused catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e, st) {
      debugPrint('Migration failed: $e\n$st');
      if (mounted) setState(() => _error = 'Secure storage failed. Nothing was changed.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _checkAgain() {
    setState(() => _error = null);
    ref.invalidate(sealAvailableProvider);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final available = ref.watch(sealAvailableProvider);
    final awaiting = !available.hasValue && !available.hasError;
    final lookupError = available.hasError;
    final lockMissing = available.isLockMissing;
    final cannotSeal = available.cannotSeal;
    final error = _error ?? available.failure;
    final needsPassword = !ref.watch(walletControllerProvider.select((s) => s.legacyHasDeviceKey));

    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Wallet update', showBackButton: false),
      mainContent: awaiting
          ? const Center(child: Loader(size: 24))
          : SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 32),
                  Center(child: ColdIcon(ColdIcons.key, size: 60, color: colors.accentFlare)),
                  const SizedBox(height: 24),
                  Text(
                    lookupError
                        ? securityCheckErrorTitle
                        : lockMissing
                        ? lockRequiredTitle
                        : needsPassword
                        ? 'One last password'
                        : 'Confirm every signature',
                    style: text.titleHero.copyWith(color: colors.textContent),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    lookupError
                        ? securityCheckErrorMessage
                        : lockMissing
                        ? lockRequiredMessage
                        : needsPassword
                        ? 'Enter your password once to move the signing key behind $userPresenceLabel. You will not '
                              'need it again: from now on every signature asks to confirm it is you.'
                        : 'This update keeps the signing key behind $userPresenceLabel and asks at every signature. '
                              'You are asked up to twice now: to open the wallet as it is stored today, and to '
                              'confirm the new key.',
                    style: text.bodyLarge.copyWith(color: colors.textMuted),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 32),
                  if (needsPassword && !cannotSeal)
                    PasswordField(
                      controller: _password,
                      hintText: 'Password',
                      enabled: !_busy,
                      onSubmitted: (_) => _submit(needsPassword),
                    ),
                  if (error != null) ...[
                    const SizedBox(height: 16),
                    Text(
                      error,
                      style: text.caption.copyWith(color: colors.semanticEmber),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
      bottomContent: awaiting
          ? null
          : ScaffoldBaseBottomContent(
              child: Column(
                children: [
                  QuantusButton.simple(
                    label: cannotSeal ? 'Check again' : 'Continue',
                    padding: coldButtonPadding,
                    isLoading: _busy,
                    onTap: _busy
                        ? null
                        : cannotSeal
                        ? _checkAgain
                        : () => _submit(needsPassword),
                  ),
                  const SizedBox(height: 12),
                  QuantusButton.simple(
                    label: 'Reset wallet…',
                    variant: ButtonVariant.ghost,
                    padding: coldButtonPadding,
                    onTap: _busy ? null : () => confirmResetWallet(context, ref),
                  ),
                ],
              ),
            ),
    );
  }
}
