import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/screens/home/backup_envelope.dart';
import 'package:resonance_network_wallet/v2/screens/home/backup_reminder_sheet.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

class BackupReminderBanner extends ConsumerWidget {
  const BackupReminderBanner({super.key, required this.prompt});

  final BackupPrompt prompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return GestureDetector(
      onTap: () => showBackupReminderSheet(context, prompt),
      child: Container(
        decoration: BoxDecoration(
          borderRadius: context.radiusV3.mdBorder,
          border: Border.all(color: colors.borderHairline),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [colors.bgSurface2, colors.bgSurface],
          ),
          image: const DecorationImage(
            image: AssetImage('assets/v2/backup_glow_card.png'),
            fit: BoxFit.none,
            alignment: Alignment.centerRight,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 22, 14, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: 7,
                  children: [
                    Text(
                      ref.watch(backupReminderTextProvider(prompt)),
                      style: text.titleScreen.copyWith(color: colors.textContent, height: 1.3),
                    ),
                    Text(
                      ref.watch(l10nProvider).backupNudgeBody,
                      style: text.caption.copyWith(color: colors.textMuted, height: 1.6),
                    ),
                  ],
                ),
              ),
            ),
            const Padding(padding: EdgeInsets.fromLTRB(14, 16, 14, 0), child: BackupEnvelope(width: 79)),
          ],
        ),
      ),
    );
  }
}
