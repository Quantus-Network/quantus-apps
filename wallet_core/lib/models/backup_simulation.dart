import 'package:decimal/decimal.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';

class BackupScenario {
  const BackupScenario._(this.threshold, {this.usd = false});

  final int threshold;
  final bool usd;

  static final values = [
    for (final level in BackupMilestone.values) ...[
      BackupScenario._(level.threshold, usd: level == BackupMilestone.usd),
      if (level == BackupMilestone.ten) const BackupScenario._(50),
    ],
  ];

  String get label {
    final amount = NumberFormattingService(localeConfig: LocaleNumberConfig.dotDecimal).formatInteger(threshold);
    return 'Balance exceeds ${usd ? 'USD $amount' : '$amount QTC'} for the first time';
  }

  BackupSimulation run(DateTime now) {
    final limit = BackupBalance.unit * BigInt.from(threshold);
    BackupBalance balance(BigInt amount) => BackupBalance(amount: amount, usdPrice: usd ? Decimal.one : null);

    // Settle earlier milestones at the exact boundary, then cross it by one base unit.
    var history = const BackupHistory().observe(balance(limit), now);
    if (history.hasPending) history = history.respond(BackupAction.confirm, now);
    final above = balance(limit + BigInt.one);
    return BackupSimulation(scenario: this, balance: above, history: history.observe(above, now), now: now);
  }
}

class BackupSimulation {
  const BackupSimulation({required this.scenario, required this.balance, required this.history, required this.now});

  static final words = List.generate(24, (i) => 'test${i + 1}');
  final BackupScenario scenario;
  final BackupBalance balance;
  final BackupHistory history;
  final DateTime now;

  BackupPrompt? get prompt =>
      nextBackupPrompt(activeWallet: 0, balances: {0: balance}, histories: {0: history}, now: now, simulated: true);

  BackupSimulation respond(BackupAction action) =>
      BackupSimulation(scenario: scenario, balance: balance, history: history.respond(action, now), now: now);
}
