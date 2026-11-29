import 'package:flutter/foundation.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

bool get _apple => defaultTargetPlatform == TargetPlatform.iOS;

/// What this platform calls the phone and the lock on its screen.
String get deviceName => _apple ? 'iPhone' : 'phone';
String get screenLockName => _apple ? 'passcode' : 'screen lock';

/// What this device calls its biometric sensor, respecting Touch ID on iOS.
String biometryName([BiometryKind kind = BiometryKind.generic]) => switch (kind) {
  BiometryKind.faceId => 'Face ID',
  BiometryKind.touchId => 'Touch ID',
  BiometryKind.generic => _apple ? 'Face ID' : 'biometrics',
};

/// What a device that has no screen lock is told, under its heading.
String get lockRequiredTitle => 'Set a $screenLockName first';
String lockRequiredMessageFor([BiometryKind kind = BiometryKind.generic]) => _apple
    ? 'Turn on a passcode in Settings, and ${biometryName(kind)} if this iPhone has it, then come back. The signing '
          'key is kept only behind one of them.'
    : 'Set a screen lock in Settings, and a fingerprint if this phone reads one, then come back. The signing key is '
          'kept only behind one of them, and on Android 10 or older only behind the fingerprint.';
String get lockRequiredMessage => lockRequiredMessageFor();

/// What a device whose biometric permission is turned off for this app is told.
String biometryDeniedTitle([BiometryKind kind = BiometryKind.generic]) => 'Allow ${biometryName(kind)} first';
String biometryDeniedMessage([BiometryKind kind = BiometryKind.generic]) =>
    '${biometryName(kind)} is turned off for this app. Allow it in Settings, then come back.';

/// What a device that failed to report its security policy is told.
String get policyLookupErrorTitle => 'Could not check device security';
String get policyLookupErrorMessage =>
    'This $deviceName could not check its security settings right now. Tap Check again to try again.';

/// What an action shows when the device cannot prompt right now (for example
/// hardware busy or no active screen), distinct from having no screen lock.
String get unavailableErrorMessage => 'This $deviceName cannot confirm it is you right now. Try again in a moment.';

String notRecognisedMessageFor([BiometryKind kind = BiometryKind.generic]) {
  if (!_apple) {
    return 'This phone did not recognise you. If it has locked biometrics, lock the phone and unlock it with your '
        'screen lock.';
  }
  if (kind == BiometryKind.touchId) {
    return 'This iPhone did not recognise you. If Touch ID is locked, lock the phone and unlock it with your passcode.';
  }
  return 'This iPhone did not recognise you. If Face ID is locked, lock the phone and unlock it with your passcode. If '
      'it is turned off for this app, allow it in Settings.';
}

String get notRecognisedMessage => notRecognisedMessageFor();

String sealedResetDialogBody({required bool keyLost}) => keyLost
    ? 'This erases the list of accounts from this $deviceName. You can only restore the wallet with your recovery '
          'phrase.'
    : 'This erases the signing key and the list of accounts from this $deviceName. You can only restore the wallet '
          'with your recovery phrase.';

extension SealPolicyWording on SealPolicy {
  /// What the device asks for before each use of the key, as it reads inside
  /// a sentence.
  String credentialOf([BiometryKind kind = BiometryKind.generic]) => switch (this) {
    SealPolicy.biometry => biometryName(kind),
    SealPolicy.devicePasscode => 'your $screenLockName',
  };

  /// [credentialOf] at the start of a sentence.
  String credentialTitleOf([BiometryKind kind = BiometryKind.generic]) {
    final text = credentialOf(kind);
    return text[0].toUpperCase() + text.substring(1);
  }

  String get credential => credentialOf();

  String get credentialTitle => credentialTitleOf();
}
