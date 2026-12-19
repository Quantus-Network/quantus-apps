import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/cold_dialog.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';

ColdDialog resetWalletDialog(
  BuildContext context, {
  required VoidCallback onReset,
  required VoidCallback onCancel,
  bool keyLost = false,
}) => ColdDialog(
  title: 'Reset wallet?',
  titleColor: context.colorsV3.semanticEmber,
  body: resetDialogBody(keyLost: keyLost),
  actionLabel: 'Reset',
  isDestructive: true,
  onAction: onReset,
  onCancel: onCancel,
);

Future<void> confirmResetWallet(BuildContext context, WidgetRef ref) async {
  final navigator = Navigator.of(context);
  final keyLost = ref.read(walletControllerProvider).status == WalletStatus.keyLost;
  final confirmed = await showColdDialogWith(
    context,
    (action, cancel) => resetWalletDialog(context, onReset: action, onCancel: cancel, keyLost: keyLost),
  );
  if (!confirmed) return;
  try {
    await ref.read(walletControllerProvider.notifier).wipe();
    navigator.popUntil((r) => r.isFirst);
  } catch (e, st) {
    debugPrint('Reset wallet failed: $e\n$st');
    if (context.mounted) context.showErrorToaster(message: 'Could not reset the wallet.');
  }
}
