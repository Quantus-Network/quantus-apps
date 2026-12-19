import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:resonance_network_wallet/v2/screens/import/import_wallet_screen.dart';
import 'package:resonance_network_wallet/v2/screens/welcome/logout_flow.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// Shown when the OS removed the primary wallet's sealed signing key (e.g. the
/// device screen lock was turned off). Existing public accounts remain intact
/// so the user can re-seal the same recovery phrase without losing metadata.
class RestoreSealedKeyScreen extends ConsumerWidget {
  const RestoreSealedKeyScreen({super.key, required this.walletIndex, required this.onRestored});

  final int walletIndex;
  final VoidCallback onRestored;

  Future<void> _enterPhrase(BuildContext context) async {
    final restored = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ImportWalletScreenV2(walletIndex: walletIndex, restoringWalletIndex: walletIndex),
      ),
    );
    if (restored == true) onRestored();
  }

  Future<void> _removeWallet(BuildContext context, WidgetRef ref) async {
    final l10n = ref.read(l10nProvider);
    final confirmed = await showQuantusDialog(
      context,
      title: l10n.walletInitErrorRemoveTitle,
      body: l10n.walletInitErrorRemoveBody,
      actionLabel: l10n.walletInitErrorRemoveConfirm,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
    );
    if (confirmed && context.mounted) {
      await logoutAndReturnToWelcome(context, ref);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.sealedKeyLostAppBarTitle, showBackButton: false),
      mainContent: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(flex: 2),
          Center(child: Icon(Icons.warning_amber_outlined, size: 60, color: colors.semanticSand)),
          const SizedBox(height: 24),
          Text(
            l10n.sealedKeyLostTitle,
            style: text.titleHero.copyWith(color: colors.textContent),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(
            l10n.sealedKeyLostBody,
            style: text.body.copyWith(color: colors.textMuted),
            textAlign: TextAlign.center,
          ),
          const Spacer(flex: 3),
        ],
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: Column(
          children: [
            QuantusButton.simple(label: l10n.sealedKeyLostEnterPhrase, onTap: () => _enterPhrase(context)),
            const SizedBox(height: 12),
            QuantusButton.simple(
              label: l10n.walletInitErrorRemoveWallet,
              variant: ButtonVariant.ghost,
              onTap: () => _removeWallet(context, ref),
            ),
          ],
        ),
      ),
    );
  }
}
