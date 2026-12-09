import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/providers/approval_providers.dart';
import 'package:wallet_core/l10n/app_localizations_en.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  test('on Linux approval is never "not set up": asking what to set up is an error', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;

    expect(() => approvalNotSetUpNote(AppLocalizationsEn()), throwsStateError);
  });
}
