import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The GTK application ID set in linux/CMakeLists.txt, which the runner also
/// makes its program name: the window's WM_CLASS on X11 and its app ID on
/// Wayland.
String _applicationId() {
  final cmake = File('linux/CMakeLists.txt').readAsStringSync();
  return RegExp(r'set\(APPLICATION_ID "([^"]+)"\)').firstMatch(cmake)![1]!;
}

/// The keys of the `[Desktop Entry]` group of a .desktop file.
Map<String, String> _desktopEntry(File file) {
  final entry = <String, String>{};
  var inGroup = false;
  for (final line in file.readAsLinesSync()) {
    if (line.startsWith('[')) {
      inGroup = line == '[Desktop Entry]';
    } else if (inGroup && line.contains('=') && !line.startsWith('#')) {
      final at = line.indexOf('=');
      entry[line.substring(0, at)] = line.substring(at + 1);
    }
  }
  return entry;
}

void main() {
  // The jni package, which path_provider_android brings in, builds its JVM
  // bridge on Linux whenever the build machine has a JDK, linked to libjvm.so.
  // The desktop app never calls Java, and people's machines have no JVM, so
  // the bridge must never be built, whatever the build machine has.
  test('the Linux build never builds the JVM bridge of the jni package', () {
    final cmake = File('linux/CMakeLists.txt').readAsStringSync();

    expect(cmake, contains('set(CMAKE_DISABLE_FIND_PACKAGE_JNI TRUE)'));
    expect(
      cmake.indexOf('set(CMAKE_DISABLE_FIND_PACKAGE_JNI TRUE)'),
      lessThan(cmake.indexOf('include(flutter/generated_plugins.cmake)')),
      reason: 'it must be set before the plugins are added',
    );
  });

  // What the desktop's launcher shows, and how it finds the open window: both
  // GNOME and KDE match a window to the .desktop file named after its app ID.
  group('Linux .desktop file', () {
    final id = _applicationId();
    final file = File('linux/packaging/$id.desktop');

    test('is named after the application ID', () {
      expect(id, 'com.quantus.desktop-wallet');
      expect(file.existsSync(), isTrue, reason: 'linux/packaging/$id.desktop');
    });

    test('names the icon and the window class after the application ID', () {
      final entry = _desktopEntry(file);

      expect(entry['Icon'], id);
      expect(entry['StartupWMClass'], id);
    });

    test('starts the app the package puts on the PATH, without a terminal', () {
      final entry = _desktopEntry(file);

      expect(entry['Type'], 'Application');
      expect(entry['Name'], 'Quantus Wallet');
      expect(entry['Exec'], 'quantus-wallet');
      expect(entry['Terminal'], 'false');
    });

    test('lists a main category beside Finance', () {
      final categories = _desktopEntry(file)['Categories']!.split(';');

      expect(categories, containsAll(['Office', 'Finance']));
      expect(categories.last, '', reason: 'the list ends with a semicolon');
    });
  });
}
