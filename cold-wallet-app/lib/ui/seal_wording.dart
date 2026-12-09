import 'package:flutter/foundation.dart';

bool get _apple => defaultTargetPlatform == TargetPlatform.iOS;

String get deviceName => _apple ? 'iPhone' : 'phone';
String get screenLockName => _apple ? 'passcode' : 'screen lock';
String get userPresenceLabel => _apple ? 'Face ID, Touch ID or passcode' : 'biometrics or screen lock';

String get lockRequiredTitle => 'Set a $screenLockName first';
String get lockRequiredMessage => _apple
    ? 'Turn on a passcode in Settings, then come back. The signing key is kept only behind your device lock.'
    : 'Set a screen lock in Settings, then come back. The signing key is kept only behind your device lock (on '
          'Android 10 or older, a fingerprint is required).';

String get securityCheckErrorTitle => 'Could not check device security';
String get securityCheckErrorMessage =>
    'This $deviceName could not check its security settings right now. Tap Check again to try again.';

String get unavailableErrorMessage => 'This $deviceName cannot confirm it is you right now. Try again in a moment.';

String get notRecognisedMessage =>
    'This $deviceName did not recognise you. Try again or unlock the $deviceName with your $screenLockName.';

String resetDialogBody({required bool keyLost}) => keyLost
    ? 'This erases the list of accounts from this $deviceName. You can only restore the wallet with your recovery '
          'phrase.'
    : 'This erases the signing key and the list of accounts from this $deviceName. You can only restore the wallet '
          'with your recovery phrase.';
