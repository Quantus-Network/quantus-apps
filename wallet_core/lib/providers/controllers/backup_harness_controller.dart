import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/models/backup_simulation.dart';

final backupHarnessProvider = NotifierProvider.autoDispose<BackupHarnessController, BackupSimulation?>(
  BackupHarnessController.new,
);

class BackupHarnessController extends Notifier<BackupSimulation?> {
  @override
  BackupSimulation? build() => null;

  void run(BackupScenario scenario) {
    if (!kDebugMode) throw StateError('Nudge Testing requires a debug build.');
    state = scenario.run(clock.now().toUtc());
  }

  Future<bool> respond(BackupAction action) async {
    final simulation = state;
    if (simulation == null) {
      quantusPrint('The nudge simulation has ended');
      return false;
    }
    state = simulation.respond(action);
    return true;
  }
}
