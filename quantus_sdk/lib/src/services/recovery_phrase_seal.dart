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
