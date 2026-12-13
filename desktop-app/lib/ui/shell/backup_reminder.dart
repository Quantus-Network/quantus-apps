import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/account_management_providers.dart';
import 'package:quantus_desktop_wallet/ui/components/notice_box.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

class BackupReminder extends ConsumerWidget {
  const BackupReminder({super.key, required this.prompt});

  static const backUpKey = Key('backup-reminder-back-up');

  final BackupPrompt prompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final wallet = ref.watch(backupLabelProvider(prompt));
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    // The mark is in the row rather than the box's, so it stays level with
    // the line beside the taller button.
    return NoticeBox(
      tone: colors.semanticSand,
      child: Row(
        children: [
          Icon(CupertinoIcons.exclamationmark_triangle_fill, size: 13, color: colors.semanticSand),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              wallet == null ? l10n.homeBackupReminder : '${l10n.homeBackupReminder} · $wallet',
              style: text.body.copyWith(color: colors.textContent),
            ),
          ),
          const SizedBox(width: 12),
          SheetButton(
            key: backUpKey,
            label: l10n.desktopBackupReminderButton,
            kind: SheetButtonKind.secondary,
            onTap: () => ref.read(accountManagerProvider).openRecoveryPhrase(prompt.walletIndex, prompt: prompt),
          ),
        ],
      ),
    );
  }
}
