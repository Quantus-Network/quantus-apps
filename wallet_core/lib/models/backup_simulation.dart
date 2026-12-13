import 'package:decimal/decimal.dart';
import 'package:wallet_core/models/backup_reminder.dart';

enum TestAccount {
  primary(0, 'Wallet 1 · Main'),
  savings(0, 'Wallet 1 · Savings'),
  secondary(1, 'Wallet 2 · Main'),
  encrypted(1, 'Wallet 2 · Encrypted');

  const TestAccount(this.wallet, this.label);
  final int wallet;
  final String label;
}

enum BackupScenario {
  first('First deposit', 'Wallet 1 · first'),
  smallImport('Import with 50 QTC', 'No reminder'),
  largeImport('Import with 101 QTC', 'Wallet 1 · follow-up'),
  recross('99 → 101 → 90 → 110 QTC', 'No reminder'),
  jump('First deposit of 150 QTC', 'Wallet 1 · first'),
  usd('USD 10,000 → 10,001 after 1,001 QTC', 'Wallet 1 · follow-up'),
  inactive('Deposit to an inactive wallet', 'Wallet 2 · first'),
  later('24 hours after Remind me later', 'Wallet 1 · follow-up'),
  periodic('Six months after backup', 'Wallet 1 · follow-up'),
  duringSwap('Deposit in 10 seconds · open a swap now', 'Wallet 1 · first');

  const BackupScenario(this.label, this.expected);
  final String label;
  final String expected;
}

class BackupSimulation {
  const BackupSimulation({
    required this.now,
    this.selected = TestAccount.primary,
    this.active = TestAccount.primary,
    this.amounts = const {},
    this.imported = const {},
    this.histories = const {},
    this.report,
    this.inputError,
  });

  static final words = List.generate(24, (i) => 'test${i + 1}');
  final DateTime now;
  final TestAccount selected;
  final TestAccount active;
  final Map<TestAccount, BigInt> amounts;
  final Set<int> imported;
  final Map<int, BackupHistory> histories;
  final String? report;
  final String? inputError;

  int get wallet => selected.wallet;

  BackupHistory get history => histories[wallet] ?? const BackupHistory();

  Map<int, BackupBalance> get balances => BackupBalance.byWallet(
    accounts: [
      for (final account in TestAccount.values) (wallet: account.wallet, amount: amounts[account] ?? BigInt.zero),
    ],
    imported: imported.contains,
    usdPrice: Decimal.one,
  );

  BackupPrompt? get prompt => nextBackupPrompt(
    activeWallet: active.wallet,
    balances: balances,
    histories: histories,
    now: now,
    simulated: true,
  );

  String get actual {
    final next = prompt;
    if (next == null) return 'No reminder';
    return 'Wallet ${next.walletIndex + 1} · ${next.canAcknowledge ? 'follow-up' : 'first'}';
  }

  BackupSimulation update({
    DateTime? now,
    TestAccount? selected,
    TestAccount? active,
    Map<TestAccount, BigInt>? amounts,
    Set<int>? imported,
    Map<int, BackupHistory>? histories,
    String? report,
    String? inputError,
  }) => BackupSimulation(
    now: now ?? this.now,
    selected: selected ?? this.selected,
    active: active ?? this.active,
    amounts: amounts ?? this.amounts,
    imported: imported ?? this.imported,
    histories: histories ?? this.histories,
    report: report,
    inputError: inputError,
  );
}
