import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/cold_icon.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/key_created_screen.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';

/// Final step of Create New Key, Import Key, and Restore Key: confirms OS user
/// presence is available, seals the recovery phrase, and verifies one read-back.
class UnlockMethodScreen extends ConsumerStatefulWidget {
  final String mnemonic;
  final List<ColdAccount> accounts;
  final bool restoring;

  const UnlockMethodScreen({super.key, required this.mnemonic, required this.accounts, this.restoring = false});

  @override
  ConsumerState<UnlockMethodScreen> createState() => _UnlockMethodScreenState();
}

class _UnlockMethodScreenState extends ConsumerState<UnlockMethodScreen> {
  bool _busy = false;
  bool _cancelled = false;
  String? _error;

  Future<void> _create() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _cancelled = false;
      _error = null;
    });
    try {
      await ref
          .read(walletControllerProvider.notifier)
          .createWallet(mnemonic: widget.mnemonic, accounts: widget.accounts);
      if (!mounted) return;
      if (widget.restoring) {
        Navigator.popUntil(context, (route) => route.isFirst);
        return;
      }
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => KeyCreatedScreen(account: widget.accounts.first)),
      );
    } on VaultAccessCancelled {
      if (mounted) setState(() => _cancelled = true);
    } on KeyRefused catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e, st) {
      debugPrint('Create wallet failed: $e\n$st');
      if (mounted) setState(() => _error = 'Secure storage failed. Nothing was saved.\n$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _checkAgain() {
    setState(() {
      _error = null;
      _cancelled = false;
    });
    ref.invalidate(sealAvailableProvider);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final availability = ref.watch(sealAvailableProvider);
    // Keep the previous resolved state during a background refresh so returning
    // from a prompt or Settings never flashes a blank Loader.
    final awaiting = !availability.hasValue && !availability.hasError;
    final lookupError = availability.hasError;
    final lockMissing = availability.isLockMissing;
    final needsCheckAgain = lookupError || lockMissing;
    final error = _error ?? availability.failure;

    return ScaffoldBase(
      appBar: V2AppBar(title: widget.restoring ? 'Restore Key' : 'New Key'),
      mainContent: awaiting
          ? const Center(child: Loader(size: 24))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Spacer(flex: 2),
                Center(
                  child: needsCheckAgain
                      ? ColdIcon(ColdIcons.warning, size: 60, color: colors.semanticSand)
                      : QuantusIcon(QuantusIcons.lock, size: 60, color: colors.accentFlare),
                ),
                const SizedBox(height: 24),
                Text(
                  lookupError
                      ? securityCheckErrorTitle
                      : lockMissing
                      ? lockRequiredTitle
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
                      : 'Every signature asks for $userPresenceLabel. Turning the $screenLockName off removes the key '
                            'from this $deviceName; your recovery phrase puts it back.',
                  style: text.bodyLarge.copyWith(color: colors.textMuted),
                  textAlign: TextAlign.center,
                ),
                if (_cancelled) ...[
                  const SizedBox(height: 16),
                  Text(
                    'Cancelled. Tap to try again.',
                    style: text.caption.copyWith(color: colors.textMuted),
                    textAlign: TextAlign.center,
                  ),
                ],
                if (error != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    error,
                    style: text.caption.copyWith(color: colors.semanticEmber),
                    textAlign: TextAlign.center,
                  ),
                ],
                const Spacer(flex: 3),
              ],
            ),
      bottomContent: awaiting
          ? null
          : ScaffoldBaseBottomContent(
              child: QuantusButton.simple(
                label: needsCheckAgain ? 'Check again' : 'Continue',
                padding: coldButtonPadding,
                isLoading: _busy,
                onTap: _busy
                    ? null
                    : needsCheckAgain
                    ? _checkAgain
                    : _create,
              ),
            ),
    );
  }
}
