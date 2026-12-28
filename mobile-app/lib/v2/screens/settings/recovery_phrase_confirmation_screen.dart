import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/providers/local_auth_provider.dart';
import 'package:resonance_network_wallet/shared/constants/e2e_keys.dart';
import 'package:resonance_network_wallet/v2/screens/settings/recovery_phrase_screen.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_caution_scaffold.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

class RecoveryPhraseConfirmationScreen extends ConsumerStatefulWidget {
  const RecoveryPhraseConfirmationScreen({super.key, required this.walletIndex, this.prompt});

  final int walletIndex;
  final BackupPrompt? prompt;

  @override
  ConsumerState<RecoveryPhraseConfirmationScreen> createState() => _RecoveryPhraseConfirmationScreenState();
}

class _RecoveryPhraseConfirmationScreenState extends ConsumerState<RecoveryPhraseConfirmationScreen> {
  bool _understood = false;

  Future<void> _onContinue() async {
    final l10n = ref.read(l10nProvider);
    if (!(kDebugMode && widget.prompt?.simulated == true)) {
      final sealed = ref.read(sealedKeyStoreProvider);
      if (sealed != null) {
        try {
          final phrase = await sealed.revealPhrase(widget.walletIndex, prompt: l10n.settingsRecoveryConfirmAuthReason);
          if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(
              builder: (_) =>
                  RecoveryPhraseScreen(walletIndex: widget.walletIndex, prompt: widget.prompt, revealedPhrase: phrase),
            ),
          );
        } on SealedKeyError catch (e) {
          quantusPrint('Revealing sealed seed phrase failed: ${e.failure} ${e.detail}');
          if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
          context.showErrorToaster(message: l10n.settingsRecoveryConfirmAuthRequired);
        }
        return;
      }

      final authed = await ref
          .read(localAuthServiceProvider)
          .authenticate(localizedReason: l10n.settingsRecoveryConfirmAuthReason);
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!authed) {
        context.showErrorToaster(message: l10n.settingsRecoveryConfirmAuthRequired);
        return;
      }
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => RecoveryPhraseScreen(walletIndex: widget.walletIndex, prompt: widget.prompt),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final reminder = widget.prompt;
    final wallet = reminder == null ? null : ref.watch(backupLabelProvider(reminder));
    return KeyedSubtree(
      key: const Key(E2EKeys.recoveryPhraseConfirmScreen),
      child: SettingsCautionScaffold(
        appBarTitle: wallet ?? l10n.settingsRecoveryPhraseTitle,
        data: SettingsCautionScaffoldData.recoveryPhrase(l10n),
        continueLabel: l10n.backupShowPrivately,
        continueButtonKey: const Key(E2EKeys.recoveryPhraseConfirmContinueButton),
        checkboxChecked: _understood,
        onCheckboxChanged: () => setState(() => _understood = !_understood),
        onContinue: _onContinue,
      ),
    );
  }
}
