import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/screens/auth/device_lock_required_screen.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/services/wallet_creation_service.dart';
import 'package:resonance_network_wallet/v2/screens/home/home_screen.dart';

/// Creates a software wallet and opens it. Failures surface as a toaster;
/// callers only track loading state.
Future<void> createSoftwareWalletFlow(BuildContext context, WidgetRef ref) async {
  if (!await DeviceLockRequiredScreen.ensureDeviceLock(context, ref)) return;
  if (!context.mounted) return;
  try {
    await createSoftwareWallet(ref);
    if (!context.mounted) return;
    Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const HomeScreen()), (_) => false);
  } on SealedKeyError catch (e) {
    if (e.failure == SealedKeyFailure.cancelled || e.failure == SealedKeyFailure.notRecognised) return;
    quantusPrint('Wallet creation sealed key failed: ${e.failure.name}: ${e.detail}');
    if (context.mounted) {
      context.showErrorToaster(message: ref.read(l10nProvider).createWalletRecoveryPhraseSaveError(e.detail));
    }
  } catch (e) {
    quantusPrint('Wallet creation failed: $e');
    if (context.mounted) {
      context.showErrorToaster(message: ref.read(l10nProvider).createWalletRecoveryPhraseSaveError('$e'));
    }
  }
}
