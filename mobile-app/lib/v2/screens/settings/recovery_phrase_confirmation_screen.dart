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

class RecoveryPhraseConfirmationScreen extends ConsumerWidget {
  const RecoveryPhraseConfirmationScreen({super.key, required this.walletIndex, this.prompt});

  final int walletIndex;
  final BackupPrompt? prompt;

  Future<void> _onContinue(BuildContext context, WidgetRef ref) async {
    final l10n = ref.read(l10nProvider);
    if (!(kDebugMode && prompt?.simulated == true)) {
      final authed = await ref
          .read(localAuthServiceProvider)
          .authenticate(localizedReason: l10n.settingsRecoveryConfirmAuthReason);
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (!authed) {
        context.showErrorToaster(message: l10n.settingsRecoveryConfirmAuthRequired);
        return;
      }
    }
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => RecoveryPhraseScreen(walletIndex: walletIndex, prompt: prompt),
      ),
    );
  }

  Future<void> _respond(BuildContext context, WidgetRef ref, BackupAction action) async {
    final saved = await backupResponder(ref.read, walletIndex, simulated: prompt!.simulated)(action);
    if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
    if (saved) {
      Navigator.of(context).pop();
    } else {
      context.showErrorToaster(message: ref.read(l10nProvider).backupSaveFailed);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final reminder = prompt;
    final wallet = reminder == null ? null : ref.watch(backupLabelProvider(reminder));
    return KeyedSubtree(
      key: const Key(E2EKeys.recoveryPhraseConfirmScreen),
      child: SettingsCautionScaffold(
        appBarTitle: wallet ?? l10n.settingsRecoveryPhraseTitle,
        data: SettingsCautionScaffoldData.recoveryPhrase(l10n, reminder: reminder != null),
        continueLabel: reminder == null ? l10n.commonContinue : l10n.backupShowPhrase,
        continueButtonKey: const Key(E2EKeys.recoveryPhraseConfirmContinueButton),
        onContinue: () => _onContinue(context, ref),
        secondaryActions: [
          if (reminder != null) ...[
            (label: l10n.backupRemindLater, onTap: () => _respond(context, ref, BackupAction.later)),
            if (reminder.canAcknowledge)
              (label: l10n.settingsRecoveryAlreadyBackedUp, onTap: () => _respond(context, ref, BackupAction.confirm)),
          ],
        ],
      ),
    );
  }
}
