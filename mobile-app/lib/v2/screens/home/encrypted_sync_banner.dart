import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// Shown on Home when an encrypted account has new uncached deposits or missing
/// lookahead addresses that require a one-time user-presence sync.
class EncryptedSyncBanner extends ConsumerStatefulWidget {
  const EncryptedSyncBanner({super.key, required this.walletIndex});

  final int walletIndex;

  @override
  ConsumerState<EncryptedSyncBanner> createState() => _EncryptedSyncBannerState();
}

class _EncryptedSyncBannerState extends ConsumerState<EncryptedSyncBanner> {
  bool _syncing = false;

  Future<void> _sync() async {
    if (_syncing) return;
    setState(() => _syncing = true);
    try {
      final l10n = ref.read(l10nProvider);
      await ref
          .read(encryptedAccountServiceProvider(widget.walletIndex))
          .syncWithPrompt(prompt: l10n.homeEncryptedSyncPrompt);
      ref.invalidate(encryptedStateProvider(widget.walletIndex));
    } on SealedKeyError catch (e) {
      if (e.failure != SealedKeyFailure.cancelled && e.failure != SealedKeyFailure.notRecognised) {
        quantusPrint('[EncryptedSyncBanner] sealed sync failed: ${e.failure.name}: ${e.detail}');
      }
    } catch (e) {
      quantusPrint('[EncryptedSyncBanner] sync failed: $e');
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return GestureDetector(
      onTap: _syncing ? null : _sync,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: context.radiusV3.mdBorder,
          border: Border.all(color: colors.borderHairline, width: 1),
        ),
        child: Row(
          children: [
            Icon(Icons.sync, size: 20, color: colors.accentFlare),
            const SizedBox(width: 12),
            Expanded(
              child: Text(l10n.homeEncryptedSyncBanner, style: text.body.copyWith(color: colors.textContent)),
            ),
            if (_syncing)
              const SizedBox(width: 20, height: 20, child: Loader())
            else
              const QuantusIcon(QuantusIcons.chevronRight),
          ],
        ),
      ),
    );
  }
}
