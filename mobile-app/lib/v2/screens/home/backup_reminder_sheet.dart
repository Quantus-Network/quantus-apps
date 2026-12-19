import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/screens/home/backup_envelope.dart';
import 'package:resonance_network_wallet/v2/screens/settings/recovery_phrase_confirmation_screen.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

Future<void> showBackupReminderSheet(BuildContext context, BackupPrompt prompt) =>
    BottomSheetContainer.show<void>(context, builder: (_) => BackupReminderSheet(prompt: prompt));

class BackupReminderSheet extends ConsumerStatefulWidget {
  const BackupReminderSheet({super.key, required this.prompt});

  final BackupPrompt prompt;

  @override
  ConsumerState<BackupReminderSheet> createState() => _BackupReminderSheetState();
}

class _BackupReminderSheetState extends ConsumerState<BackupReminderSheet> {
  bool _saving = false;

  Future<void> _respond(BackupAction action) async {
    if (_saving) return;
    setState(() => _saving = true);
    var popped = false;
    try {
      final saved = await backupResponder(ref.read, widget.prompt.walletIndex, simulated: widget.prompt.simulated)(
        action,
      );
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      if (saved) {
        popped = true;
        Navigator.of(context).pop();
      } else {
        context.showErrorToaster(message: ref.read(l10nProvider).backupSaveFailed);
      }
    } finally {
      if (mounted && !popped) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final prompt = widget.prompt;

    Widget button(String label, ButtonVariant variant, VoidCallback onTap) => QuantusButton.simple(
      label: label,
      variant: variant,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      isDisabled: _saving,
      onTap: onTap,
    );

    return BottomSheetContainer(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 168,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: colors.bgCardGradientTop,
              borderRadius: context.radiusV3.mdBorder,
              border: Border.all(color: colors.borderHairline),
              image: const DecorationImage(image: AssetImage('assets/v2/backup_glow_sheet.png'), fit: BoxFit.fill),
            ),
            child: const BackupEnvelope(width: 158),
          ),
          const SizedBox(height: 16),
          Text(
            ref.watch(backupReminderTextProvider(prompt)),
            style: text.titleScreen.copyWith(color: colors.textContent, height: 1.3),
          ),
          const SizedBox(height: 16),
          Text(l10n.backupSheetBody, style: text.caption.copyWith(color: colors.textMuted, height: 1.6)),
          const SizedBox(height: 16),
          button(
            l10n.backupShowPhrase,
            ButtonVariant.primary,
            () => Navigator.of(context).pushReplacement(
              MaterialPageRoute(
                builder: (_) => RecoveryPhraseConfirmationScreen(walletIndex: prompt.walletIndex, prompt: prompt),
              ),
            ),
          ),
          const SizedBox(height: 8),
          button(l10n.backupRemindLater, ButtonVariant.staged, () => _respond(BackupAction.later)),
          if (prompt.canAcknowledge) ...[
            const SizedBox(height: 8),
            button(l10n.settingsRecoveryAlreadyBackedUp, ButtonVariant.ghost, () => _respond(BackupAction.confirm)),
          ],
        ],
      ),
    );
  }
}
