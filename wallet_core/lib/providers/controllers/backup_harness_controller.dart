import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/models/backup_simulation.dart';

final backupHarnessProvider = NotifierProvider<BackupHarnessController, BackupSimulation?>(BackupHarnessController.new);

class BackupHarnessController extends Notifier<BackupSimulation?> {
  Timer? _deposit;

  @override
  BackupSimulation? build() {
    ref.onDispose(() => _deposit?.cancel());
    return null;
  }

  void reset() {
    if (!kDebugMode) throw StateError('Nudge Testing requires a debug build.');
    _deposit?.cancel();
    state = BackupSimulation(now: clock.now().toUtc());
  }

  void exit() {
    _deposit?.cancel();
    state = null;
  }

  void select(TestAccount account) => state = state!.update(selected: account);

  void activate() => state = state!.update(active: state!.selected);

  void setImported(bool imported) {
    final current = state!;
    if (current.imported.contains(current.wallet) == imported) return;
    final origins = {...current.imported};
    if (imported) {
      origins.add(current.wallet);
    } else {
      origins.remove(current.wallet);
    }
    _notify(current.update(imported: origins, histories: {...current.histories}..remove(current.wallet)));
  }

  void clearHistory() => _notify(state!.update(histories: {}));

  void advanceDay() => state = state!.update(now: state!.now.add(const Duration(hours: 24)));

  void advanceMonths() => state = state!.update(now: sixMonthsAfter(state!.now));

  void resetClock() => state = state!.update(now: clock.now().toUtc());

  void notifyAmount(String input) {
    final amount = NumberFormattingService().parseWireAmount(input.trim());
    final current = state!;
    if (amount == null || input.trim().isEmpty) {
      state = current.update(inputError: 'Enter a QTC balance, for example 100.01');
      return;
    }
    _notify(current.update(amounts: {...current.amounts, current.selected: amount}));
  }

  void _notify(BackupSimulation next) {
    final histories = {...next.histories};
    for (final entry in next.balances.entries) {
      final history = histories[entry.key] ?? const BackupHistory();
      histories[entry.key] = history.observe(entry.value, next.now);
    }
    state = next.update(histories: histories);
  }

  void _answer(int index, BackupAction action) {
    final current = state!;
    final history = current.histories[index] ?? const BackupHistory();
    state = current.update(histories: {...current.histories, index: history.respond(action, current.now)});
  }

  Future<bool> respond(int index, BackupAction action) async {
    if (state == null) {
      quantusPrint('The nudge simulation has ended');
      return false;
    }
    _answer(index, action);
    return true;
  }

  void run(BackupScenario scenario) {
    reset();
    final failures = <String>[];
    void check(String step, String expected) {
      final actual = state!.actual;
      if (actual != expected) failures.add('$step · expected $expected, got $actual');
    }

    void report() {
      check('Result', scenario.expected);
      final details = failures.isEmpty
          ? 'PASS · ${scenario.label}\nExpected ${scenario.expected}\nActual ${state!.actual}'
          : 'FAIL · ${scenario.label}\n${failures.join('\n')}';
      state = state!.update(report: details);
    }

    switch (scenario) {
      case BackupScenario.first:
        notifyAmount('1');
      case BackupScenario.smallImport:
      case BackupScenario.largeImport:
        setImported(true);
        notifyAmount(scenario == BackupScenario.smallImport ? '50' : '101');
      case BackupScenario.recross:
        notifyAmount('99');
        check('99 QTC', 'Wallet 1 · first');
        _answer(0, BackupAction.confirm);
        check('After backup', 'No reminder');
        notifyAmount('101');
        check('101 QTC', 'Wallet 1 · follow-up');
        _answer(0, BackupAction.later);
        notifyAmount('90');
        check('90 QTC', 'No reminder');
        notifyAmount('110');
      case BackupScenario.jump:
        notifyAmount('150');
      case BackupScenario.usd:
        notifyAmount('1001');
        check('1,001 QTC', 'Wallet 1 · first');
        _answer(0, BackupAction.confirm);
        notifyAmount('10000');
        check('USD 10,000', 'No reminder');
        notifyAmount('10001');
      case BackupScenario.inactive:
        select(TestAccount.secondary);
        notifyAmount('1');
      case BackupScenario.later:
      case BackupScenario.periodic:
        notifyAmount('1');
        check('First deposit', 'Wallet 1 · first');
        final later = scenario == BackupScenario.later;
        _answer(0, later ? BackupAction.later : BackupAction.confirm);
        check('Before due date', 'No reminder');
        if (later) {
          advanceDay();
        } else {
          advanceMonths();
        }
      case BackupScenario.duringSwap:
        state = state!.update(report: 'Open a swap now. The reminder should appear only on Home.');
        _deposit = Timer(const Duration(seconds: 10), () {
          notifyAmount('1');
          report();
        });
        return;
    }
    report();
  }
}
