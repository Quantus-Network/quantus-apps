import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/cold_icon.dart';
import 'package:quantus_cold_wallet/components/outcome_view.dart';
import 'package:quantus_cold_wallet/components/reset_wallet_dialog.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/import_wallet_screen.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';

class KeyLostScreen extends ConsumerWidget {
  const KeyLostScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => OutcomeView(
    appBarTitle: 'Signing key removed',
    showBackButton: false,
    glyph: ColdIcons.warning,
    glyphColor: context.colorsV3.semanticSand,
    title: 'Restore your key',
    body:
        'This $deviceName removed the signing key because the $screenLockName was turned off or device security '
        'changed. Your accounts and funds are untouched. Enter your recovery phrase to put the key back.',
    bottom: Column(
      children: [
        QuantusButton.simple(
          label: 'Enter Recovery Phrase',
          padding: coldButtonPadding,
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => ImportWalletScreen(restoring: ref.read(accountsProvider))),
          ),
        ),
        const SizedBox(height: 12),
        QuantusButton.simple(
          label: 'Reset wallet…',
          variant: ButtonVariant.ghost,
          padding: coldButtonPadding,
          onTap: () => confirmResetWallet(context, ref),
        ),
      ],
    ),
  );
}
