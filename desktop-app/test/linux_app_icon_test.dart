import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// The sizes of the app icon in the hicolor theme: 48 and up for GNOME's
/// launcher and dock, the small ones for menus, KDE and window switchers.
const _sizes = [16, 24, 32, 48, 64, 128, 256, 512];

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// The GTK application ID set in linux/CMakeLists.txt, which the .desktop
/// file's Icon names.
String _applicationId() {
  final cmake = File('linux/CMakeLists.txt').readAsStringSync();
  return RegExp(r'set\(APPLICATION_ID "([^"]+)"\)').firstMatch(cmake)![1]!;
}

String _icon(int size) => 'linux/packaging/icons/hicolor/${size}x$size/apps/${_applicationId()}.png';

/// A PNG's width and height, read from its header.
(int, int) _pngSize(Uint8List bytes) {
  final header = ByteData.sublistView(bytes, 16, 24);
  return (header.getUint32(0), header.getUint32(4));
}

/// The image of the given width in an `.ico` file.
Uint8List _icoImage(Uint8List file, int width) {
  final data = ByteData.sublistView(file);
  final count = data.getUint16(4, Endian.little);
  for (var i = 0; i < count; i++) {
    final entry = 6 + i * 16;
    // A width of 0 in the directory means 256.
    final entryWidth = data.getUint8(entry) == 0 ? 256 : data.getUint8(entry);
    if (entryWidth != width) continue;
    final length = data.getUint32(entry + 8, Endian.little);
    final offset = data.getUint32(entry + 12, Endian.little);
    return Uint8List.sublistView(file, offset, offset + length);
  }
  throw StateError('The .ico has no $width px image.');
}

void main() {
  test('the hicolor theme has the app icon at each size, named after the application ID', () {
    for (final size in _sizes) {
      final file = File(_icon(size));
      expect(file.existsSync(), isTrue, reason: _icon(size));
      final bytes = file.readAsBytesSync();
      expect(bytes.take(8), _pngSignature, reason: '$size px');
      expect(_pngSize(bytes), (size, size), reason: '$size px');
    }
    expect(Directory('linux/packaging/icons/hicolor').listSync().length, _sizes.length, reason: 'no other sizes');
  });

  // Windows and Linux draw their app icons flat: both come from one drawing,
  // whose look test/windows_app_icon_test.dart checks.
  test('the Linux icon is the Windows icon', () {
    final ico = File('windows/runner/resources/app_icon.ico').readAsBytesSync();

    expect(File(_icon(256)).readAsBytesSync(), _icoImage(ico, 256));
  });
}
