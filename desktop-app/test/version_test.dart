import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/generated/version.g.dart';

void main() {
  // The app reports version.g.dart's numbers (the footer, About, every
  // telemetry event), while the bundle takes pubspec.yaml's: a version raised
  // in one and not the other reports a build as the one before it.
  test('version.g.dart matches pubspec.yaml', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(pubspec)![1];
    expect('$appVersion+$appBuildNumber', version);
  });
}
