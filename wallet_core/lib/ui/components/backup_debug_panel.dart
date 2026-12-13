import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/models/backup_simulation.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';

final _inputProvider = Provider.autoDispose<TextEditingController>((ref) {
  final controller = TextEditingController();
  ref.onDispose(controller.dispose);
  return controller;
});

class BackupDebugPanel extends ConsumerWidget {
  const BackupDebugPanel({super.key, required this.onShowWallet, this.preview});

  static const title = 'Nudge Testing';
  static const subtitle = 'Debug only · simulate balances and backup reminders';
  final VoidCallback? onShowWallet;
  final Widget? preview;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!kDebugMode) throw StateError('Nudge Testing requires a debug build.');
    final simulation = ref.watch(backupHarnessProvider);
    final harness = ref.read(backupHarnessProvider.notifier);
    final input = ref.watch(_inputProvider);
    final text = context.themeTextV3;
    final colors = context.colorsV3;
    final formatting = NumberFormattingService(localeConfig: LocaleNumberConfig.dotDecimal);
    String amount(BigInt value) => formatting.formatWireAmount(value);
    String date(DateTime? value) => value?.toIso8601String().split('.').first.replaceFirst('T', ' ') ?? '—';

    Widget note(String label) => Text(label, style: text.body.copyWith(color: colors.textMuted));
    Widget heading(String label) => Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Text(label, style: text.headingRow.copyWith(color: colors.textContent)),
    );
    Widget button(String label, VoidCallback action, {bool selected = false}) => QuantusButton.simple(
      label: label,
      onTap: action,
      variant: selected ? ButtonVariant.primary : ButtonVariant.staged,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      spacing: 10,
      children: [
        note('Simulated reminders only. Balances, phrases and clipboard stay untouched. Test rate · 1 QTC = USD 1.'),
        if (simulation == null)
          button('Start simulation', harness.reset, selected: true)
        else ...[
          heading(simulation.actual),
          if (simulation.report case final report?) note(report),
          ?preview,
          if (onShowWallet case final show?) button('Show on Home', show, selected: true),
          button('Exit simulation', harness.exit),
          heading('Balance notification'),
          note('Active · ${simulation.active.label}\nChoose which account receives the update.'),
          for (final account in TestAccount.values)
            button(
              '${account.label} · ${amount(simulation.amounts[account] ?? BigInt.zero)} QTC',
              () => harness.select(account),
              selected: simulation.selected == account,
            ),
          button('Make selected account active', harness.activate),
          Row(
            spacing: 8,
            children: [
              for (final imported in [false, true])
                Expanded(
                  child: button(
                    imported ? 'Imported' : 'Created',
                    () => harness.setImported(imported),
                    selected: simulation.imported.contains(simulation.wallet) == imported,
                  ),
                ),
            ],
          ),
          note('Set the selected account’s balance in QTC'),
          for (final row in [
            ['0', '1', '11'],
            ['99', '101', '1001'],
          ])
            Row(
              spacing: 8,
              children: [for (final value in row) Expanded(child: button(value, () => harness.notifyAmount(value)))],
            ),
          button('USD 10,001', () => harness.notifyAmount('10001')),
          QuantusTextField(
            controller: input,
            hint: 'Custom balance, e.g. 100.01',
            error: simulation.inputError,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onSubmitted: harness.notifyAmount,
          ),
          button('Send balance notification', () => harness.notifyAmount(input.text)),
          heading('Wallet ${simulation.wallet + 1} · ${amount(simulation.balances[simulation.wallet]!.amount)} QTC'),
          for (final level in BackupMilestone.values)
            note(
              '${level.qtc == null ? 'USD 10,000' : '${level.qtc} QTC'} · ${simulation.history.milestones[level]?.name ?? 'unseen'}',
            ),
          note(
            'Now (UTC) · ${date(simulation.now)}\nLast nudge · ${date(simulation.history.lastNudgeAt)}\nLast backup · ${date(simulation.history.confirmedAt)}\nNext reminder · ${date(simulation.history.nextReminder)}',
          ),
          Row(
            spacing: 8,
            children: [
              Expanded(child: button('+24 hours', harness.advanceDay)),
              Expanded(child: button('+6 months', harness.advanceMonths)),
            ],
          ),
          button('Reset clock', harness.resetClock),
          button('Clear all flags and recheck balances', harness.clearHistory),
          button('Reset simulation', harness.reset),
        ],
        heading('Scenarios'),
        note('Each scenario starts a fresh simulation. Return here to inspect the result.'),
        for (final scenario in BackupScenario.values)
          if (onShowWallet != null || scenario != BackupScenario.duringSwap)
            button(scenario.label, () {
              harness.run(scenario);
              Scrollable.ensureVisible(context, alignment: 0);
            }),
        const SizedBox(height: 16),
      ],
    );
  }
}
