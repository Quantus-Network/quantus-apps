import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A string value of the `.exe`'s version resource in `Runner.rc`.
String _versionValue(String name) {
  final rc = File('windows/runner/Runner.rc').readAsStringSync();
  final values = RegExp('VALUE "${RegExp.escape(name)}", "([^"]*)"').allMatches(rc).toList();
  expect(values, hasLength(1), reason: name);
  return values.single[1]!;
}

void main() {
  // Windows shows these in the `.exe`'s Properties › Details, and in Task
  // Manager's publisher column.
  group('the .exe\'s details', () {
    test('name Quantus Labs as the company', () {
      expect(_versionValue('CompanyName'), 'Quantus Labs');
    });

    test('carry the same copyright as the macOS app', () {
      final xcconfig = File('macos/Runner/Configs/AppInfo.xcconfig').readAsStringSync();
      final macCopyright = RegExp(r'^PRODUCT_COPYRIGHT = (.+)$', multiLine: true).firstMatch(xcconfig)![1]!.trim();
      expect(macCopyright, 'Copyright © 2026 Quantus Labs. All rights reserved.');
      expect(_versionValue('LegalCopyright'), macCopyright);
    });
  });
}
