import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:resonance_network_wallet/v2/screens/settings/recovery_phrase_confirmation_screen.dart';

class BackupReminderBanner extends ConsumerWidget {
  const BackupReminderBanner({super.key, required this.prompt});

  final BackupPrompt prompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final wallet = ref.watch(backupLabelProvider(prompt));
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => RecoveryPhraseConfirmationScreen(walletIndex: prompt.walletIndex, prompt: prompt),
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: context.radiusV3.mdBorder,
          border: Border.all(color: colors.borderHairline, width: 1),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_outlined, size: 20, color: colors.semanticSand),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                wallet == null ? l10n.homeBackupReminder : '${l10n.homeBackupReminder} · $wallet',
                style: text.body.copyWith(color: colors.textContent),
              ),
            ),
            const QuantusIcon(QuantusIcons.chevronRight),
          ],
        ),
      ),
    );
  }
}
