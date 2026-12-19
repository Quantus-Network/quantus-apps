import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/services/wallet_session.dart';

class BackupReminderController extends StateNotifier<BackupHistory> {
  BackupReminderController(this._settings, this._session, this._index)
    : _ticket = _session.ticket,
      super(const BackupHistory()) {
    try {
      final raw = _settings.getString(_key);
      if (raw != null) {
        state = _stored = BackupHistory.decode(raw);
      } else if (_settings.recoveryPhraseViewed(_index)) {
        unawaited(respond(BackupAction.confirm));
      }
    } catch (error) {
      quantusPrint('Reading backup reminders for wallet $_index failed: $error');
      rethrow;
    }
  }

  final SettingsService _settings;
  final WalletSession _session;
  final int _ticket;
  final int _index;
  String get _key => SettingsService.backupHistoryKey(_index);
  BackupHistory _stored = const BackupHistory();
  Future<bool> _writing = Future.value(true);

  void observe(BackupBalance balance) {
    final next = state.observe(balance, clock.now().toUtc());
    if (next != state) unawaited(_save(next));
  }

  Future<bool> respond(BackupAction action) {
    if (!mounted || !_session.stillCurrent(_ticket, dropping: 'backup response')) {
      quantusPrint('Discarding a response for a closed wallet');
      return Future.value(false);
    }
    return _save(state.respond(action, clock.now().toUtc()));
  }

  Future<bool> _save(BackupHistory next) {
    state = next;
    // A balance update and a response can arrive while an earlier write is still in flight.
    return _writing = _writing.then((_) async {
      if (!mounted) {
        quantusPrint('Discarding backup history for a closed wallet');
        return false;
      }
      if (!_session.stillCurrent(_ticket, dropping: 'backup history')) return false;
      try {
        await _settings.setString(_key, next.encode());
        _stored = next;
        return true;
      } catch (error) {
        quantusPrint('Saving backup reminders for wallet $_index failed: $error');
        if (mounted && identical(state, next)) state = _stored;
        return false;
      }
    });
  }
}
