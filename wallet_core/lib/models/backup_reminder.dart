import 'dart:convert';
import 'dart:math' as math;

import 'package:decimal/decimal.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

enum BackupMilestone {
  funded(0),
  ten(10),
  hundred(100),
  thousand(1000),
  usd(null);

  const BackupMilestone(this.qtc);
  final int? qtc;
}

enum BackupStatus { pending, covered, deferred, confirmed }

enum BackupAction { confirm, later }

DateTime sixMonthsAfter(DateTime date) {
  final lastDay = DateTime.utc(date.year, date.month + 7, 0).day;
  return date.copyWith(month: date.month + 6, day: math.min(date.day, lastDay));
}

class BackupBalance {
  const BackupBalance({required this.amount, required this.imported, this.usdPrice, this.refreshing = false});

  static final unit = NumberFormattingService.scaleFactorBigInt;
  final BigInt amount;
  final bool imported;
  final Decimal? usdPrice;
  final bool refreshing;

  static Map<int, BackupBalance> byWallet({
    required Iterable<({int wallet, BigInt amount})> accounts,
    required bool Function(int) imported,
    required Decimal? usdPrice,
    Set<int> refreshing = const {},
  }) {
    final totals = <int, BigInt>{};
    for (final account in accounts) {
      totals[account.wallet] = (totals[account.wallet] ?? BigInt.zero) + account.amount;
    }
    return {
      for (final entry in totals.entries)
        entry.key: BackupBalance(
          amount: entry.value,
          imported: imported(entry.key),
          usdPrice: usdPrice,
          refreshing: refreshing.contains(entry.key),
        ),
    };
  }

  bool get eligible => amount > (imported ? unit * BigInt.from(100) : BigInt.zero);

  Iterable<BackupMilestone> get reached sync* {
    // A transfer between siblings must not count both the old and the new balance.
    if (!eligible || refreshing) return;
    for (final milestone in BackupMilestone.values) {
      final qtc = milestone.qtc;
      if (qtc != null) {
        if (imported && qtc < 100) continue;
        if (amount > unit * BigInt.from(qtc)) yield milestone;
      } else if (usdPrice != null &&
          Decimal.fromBigInt(amount) * usdPrice! > Decimal.fromBigInt(unit) * Decimal.fromInt(10000)) {
        yield milestone;
      }
    }
  }
}

class BackupHistory {
  const BackupHistory({this.milestones = const {}, this.lastNudgeAt, this.confirmedAt, this.remindAt});

  final Map<BackupMilestone, BackupStatus> milestones;
  final DateTime? lastNudgeAt;
  final DateTime? confirmedAt;
  final DateTime? remindAt;

  DateTime? get nextReminder => remindAt ?? (confirmedAt == null ? null : sixMonthsAfter(confirmedAt!));

  bool get hasPending => milestones.containsValue(BackupStatus.pending);

  bool isDue(DateTime now) {
    final next = nextReminder;
    return hasPending || (next != null && !now.isBefore(next));
  }

  bool canAcknowledge(BackupBalance balance) => balance.imported || confirmedAt != null || remindAt != null;

  BackupHistory observe(BackupBalance balance, DateTime now) {
    final added = {
      for (final level in balance.reached)
        if (!milestones.containsKey(level)) level: BackupStatus.pending,
    };
    if (added.isEmpty) return this;
    return BackupHistory(
      milestones: {...milestones, ...added},
      lastNudgeAt: now,
      confirmedAt: confirmedAt,
      remindAt: remindAt,
    );
  }

  BackupHistory respond(BackupAction action, DateTime now) {
    final later = action == BackupAction.later;
    final result = later ? BackupStatus.deferred : BackupStatus.confirmed;
    final updated = {...milestones};
    // A backup from Settings before the first deposit covers the introductory reminder.
    if (!later && updated.isEmpty) updated[BackupMilestone.funded] = result;
    final pending = BackupMilestone.values.where((level) => updated[level] == BackupStatus.pending);
    final highest = pending.where((level) => level.qtc != null).lastOrNull;
    for (final level in pending) {
      updated[level] = level == highest || level == BackupMilestone.usd ? result : BackupStatus.covered;
    }
    return BackupHistory(
      milestones: updated,
      lastNudgeAt: lastNudgeAt,
      confirmedAt: later ? confirmedAt : now,
      remindAt: later ? now.add(const Duration(hours: 24)) : null,
    );
  }

  String encode() => jsonEncode({
    'milestones': {for (final entry in milestones.entries) entry.key.name: entry.value.name},
    'lastNudgeAt': lastNudgeAt?.toIso8601String(),
    'confirmedAt': confirmedAt?.toIso8601String(),
    'remindAt': remindAt?.toIso8601String(),
  });

  factory BackupHistory.decode(String raw) {
    final json = jsonDecode(raw) as Map<String, dynamic>;
    DateTime? date(String key) => json[key] == null ? null : DateTime.parse(json[key] as String).toUtc();
    return BackupHistory(
      milestones: (json['milestones'] as Map<String, dynamic>).map(
        (key, value) => MapEntry(BackupMilestone.values.byName(key), BackupStatus.values.byName(value as String)),
      ),
      lastNudgeAt: date('lastNudgeAt'),
      confirmedAt: date('confirmedAt'),
      remindAt: date('remindAt'),
    );
  }
}

typedef BackupPrompt = ({int walletIndex, bool canAcknowledge, bool simulated});

BackupPrompt? nextBackupPrompt({
  required int? activeWallet,
  required Map<int, BackupBalance> balances,
  required Map<int, BackupHistory> histories,
  required DateTime now,
  bool simulated = false,
}) {
  for (final index in {?activeWallet, ...balances.keys}) {
    final balance = balances[index];
    if (balance == null || !balance.eligible) continue;
    final history = histories[index]!;
    if (history.isDue(now)) {
      return (walletIndex: index, canAcknowledge: history.canAcknowledge(balance), simulated: simulated);
    }
  }
  return null;
}
