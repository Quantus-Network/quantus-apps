/// What the check at start found on this device.
enum WalletPresence {
  /// No wallet: onboarding creates or imports one.
  none,

  /// A wallet whose recovery phrase the keychain did not return. It cannot
  /// sign; the person can check again, quit, or remove it to set it up again.
  phraseMissing,

  /// A wallet whose recovery phrase stays sealed: on Windows the person
  /// cancelled the Windows Hello prompt, and unlocking asks again; on Linux
  /// the wallet password has not been typed in this run.
  locked,

  /// A usable wallet.
  present,
}
