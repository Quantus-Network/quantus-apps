import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/models/backup_simulation.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';

class BackupDebugPanel extends ConsumerWidget {
  const BackupDebugPanel({super.key, required this.simulation, required this.preview});

  static const title = 'Nudge Testing';
  static const subtitle = 'Debug only · preview recovery phrase reminders';
  final BackupSimulation? simulation;
  final Widget Function(BackupPrompt) preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!kDebugMode) throw StateError('Nudge Testing requires a debug build.');
    final text = context.themeTextV3;
    final colors = context.colorsV3;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        Text(
          'Earlier reminders are cleared. This preview uses placeholder words and leaves the clipboard unchanged.',
          style: text.body.copyWith(color: colors.textMuted),
        ),
        if (simulation?.prompt case final prompt?)
          preview(prompt)
        else if (simulation != null)
          Text('No reminder', style: text.bodyEmphasis.copyWith(color: colors.textContent)),
        for (final scenario in BackupScenario.values)
          QuantusButton.simple(
            label: scenario.label,
            variant: simulation?.scenario == scenario ? ButtonVariant.primary : ButtonVariant.staged,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            onTap: () {
              ref.read(backupHarnessProvider.notifier).run(scenario);
              Scrollable.ensureVisible(context, alignment: 0);
            },
          ),
      ],
    );
  }
}
