/// A second lock on the recovery phrase, over the device's secure storage: it
/// seals a phrase before it is stored and opens it after it is read. For a
/// system whose secure storage alone lets any program of the same user read
/// it. The desktop app sets one on Windows ([SettingsService.usePhraseSeal]).
abstract interface class RecoveryPhraseSeal {
  /// What to store in place of [phrase].
  Future<String> seal(String phrase);

  /// The phrase [sealed] holds. Throws when it cannot be opened.
  Future<String> open(String sealed);

  /// Forgets what opens sealed phrases, as a wallet reset does: none sealed
  /// before can be opened after.
  Future<void> forget();
}

/// Writing the recovery phrases sealed again failed with [writeError], and
/// putting back what was there failed too, with [restoreError]: some phrases
/// may now be sealed the new way and the rest the old
/// ([SettingsService.resealPhrases]).
class RecoveryPhrasesSplit implements Exception {
  const RecoveryPhrasesSplit(this.writeError, this.restoreError);

  final Object writeError;
  final Object restoreError;

  @override
  String toString() =>
      'Sealing the recovery phrases again failed ($writeError), and putting them back failed too ($restoreError)';
}
