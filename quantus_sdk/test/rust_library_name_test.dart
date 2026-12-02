import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/src/rust/frb_generated.dart';

/// The name Cargo gives the library built from `rust/Cargo.toml`: the `[lib]`
/// name, otherwise the `[package]` name with dashes as underscores.
String _cargoLibraryName() {
  String? section;
  final names = <String, String>{};
  for (final line in File('rust/Cargo.toml').readAsLinesSync().map((l) => l.trim())) {
    final header = RegExp(r'^\[([^\]]+)\]$').firstMatch(line);
    if (header != null) {
      section = header.group(1);
      continue;
    }
    final name = RegExp(r'^name\s*=\s*"([^"]+)"').firstMatch(line);
    if (name != null && section != null) names.putIfAbsent(section, () => name.group(1)!);
  }
  return names['lib'] ?? names['package']!.replaceAll('-', '_');
}

void main() {
  // Without the native library built (as in CI), this is the check that the
  // regenerated bridge still loads the library the platform builds produce.
  test('the default loader opens the library Cargo builds', () {
    expect(RustLib.kDefaultExternalLibraryLoaderConfig.stem, _cargoLibraryName());
  });
}
