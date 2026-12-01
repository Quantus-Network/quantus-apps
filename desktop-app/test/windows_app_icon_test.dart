import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

const _icon = 'windows/runner/resources/app_icon.ico';

/// One image of an `.ico` file: the size its directory entry gives, and its
/// bytes.
typedef _IcoImage = ({int width, int height, Uint8List bytes});

/// The images of an `.ico` file, in the order of its directory.
List<_IcoImage> _icoImages(Uint8List file) {
  final data = ByteData.sublistView(file);
  expect(data.getUint16(0, Endian.little), 0, reason: 'reserved');
  expect(data.getUint16(2, Endian.little), 1, reason: 'an icon, not a cursor');
  final count = data.getUint16(4, Endian.little);
  return [
    for (var i = 0; i < count; i++)
      (
        // A width or height of 0 in the directory means 256.
        width: data.getUint8(6 + i * 16) == 0 ? 256 : data.getUint8(6 + i * 16),
        height: data.getUint8(7 + i * 16) == 0 ? 256 : data.getUint8(7 + i * 16),
        bytes: Uint8List.sublistView(
          file,
          data.getUint32(6 + i * 16 + 12, Endian.little),
          data.getUint32(6 + i * 16 + 12, Endian.little) + data.getUint32(6 + i * 16 + 8, Endian.little),
        ),
      ),
  ];
}

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// A PNG's width and height, read from its header.
(int, int) _pngSize(Uint8List bytes) {
  final header = ByteData.sublistView(bytes, 16, 24);
  return (header.getUint32(0), header.getUint32(4));
}

/// An image's pixels as RGBA bytes, and its width.
Future<(Uint8List, int)> _pixels(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  final image = (await codec.getNextFrame()).image;
  final data = await image.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
  return (data!.buffer.asUint8List(), image.width);
}

/// The 256 px image's pixels.
Future<(Uint8List, int)> _largest() {
  final image = _icoImages(File(_icon).readAsBytesSync()).singleWhere((image) => image.width == 256);
  return _pixels(image.bytes);
}

/// The Icon Composer file's background fill, as 0–255 sRGB channels.
List<int> _macPlate() {
  final icon = jsonDecode(File('macos/Runner/AppIcon.icon/icon.json').readAsStringSync()) as Map<String, dynamic>;
  final solid = (icon['fill'] as Map<String, dynamic>)['solid'] as String;
  expect(solid, startsWith('srgb:'));
  return solid.substring(5).split(',').take(3).map((channel) => (double.parse(channel) * 255).round()).toList();
}

void main() {
  // 16, 32 and 48 px at Windows' 100, 125, 150 and 200 % scaling, and 256 for
  // Explorer's large views.
  test('the icon has one image for each size Windows asks for, each a PNG of that size', () {
    final images = _icoImages(File(_icon).readAsBytesSync());
    expect(images.map((image) => image.width), [16, 20, 24, 32, 40, 48, 64, 96, 256]);
    for (final image in images) {
      expect(image.height, image.width);
      expect(image.bytes.take(8), _pngSignature, reason: '${image.width} px');
      expect(_pngSize(image.bytes), (image.width, image.width), reason: '${image.width} px');
    }
  });

  group('the 256 px image', () {
    testWidgets('is the Quantus icon: the dark plate in the middle, the orange Q around it', (tester) async {
      await tester.runAsync(() async {
        final (pixels, width) = await _largest();
        List<int> rgba(int x, int y) => pixels.sublist((y * width + x) * 4, (y * width + x) * 4 + 4);
        final centre = rgba(128, 128);
        expect(centre[3], 255, reason: 'opaque');
        for (var channel = 0; channel < 3; channel++) {
          expect(centre[channel], lessThan(40), reason: 'channel $channel is dark');
        }
        // On the Q's ring, left of the centre and above it.
        for (final (x, y) in [(68, 124), (128, 68)]) {
          final ring = rgba(x, y);
          expect(ring[3], 255, reason: '($x, $y) opaque');
          for (final (channel, value) in [(0, 0xFF), (1, 0x6B), (2, 0x35)]) {
            expect(ring[channel], closeTo(value, 3), reason: '($x, $y) channel $channel is #FF6B35');
          }
        }
      });
    });

    // A rounded square a sixteenth of the canvas in from each edge, flat, as
    // Windows 11's own app icons are drawn.
    testWidgets('is a rounded plate with a margin a sixteenth of the canvas wide', (tester) async {
      await tester.runAsync(() async {
        final (pixels, width) = await _largest();
        int alpha(int x, int y) => pixels[(y * width + x) * 4 + 3];
        const margin = 256 ~/ 16;
        for (final (x, y) in [(0, 0), (255, 0), (0, 255), (255, 255), (margin + 4, margin + 4)]) {
          expect(alpha(x, y), 0, reason: '($x, $y) is outside the rounded corner');
        }
        for (final (x, y) in [
          (128, margin ~/ 2),
          (128, 255 - margin ~/ 2),
          (margin ~/ 2, 128),
          (255 - margin ~/ 2, 128),
        ]) {
          expect(alpha(x, y), 0, reason: '($x, $y) is in the margin');
        }
        for (final (x, y) in [(128, margin + 2), (128, 253 - margin), (margin + 2, 128), (253 - margin, 128)]) {
          expect(alpha(x, y), 255, reason: '($x, $y) is on the plate');
        }
      });
    });

    testWidgets('has the plate colour of the macOS icon', (tester) async {
      await tester.runAsync(() async {
        final (pixels, width) = await _largest();
        final plate = pixels.sublist((24 * width + 128) * 4, (24 * width + 128) * 4 + 3);
        final mac = _macPlate();
        for (var channel = 0; channel < 3; channel++) {
          expect(plate[channel], closeTo(mac[channel], 1), reason: 'channel $channel');
        }
      });
    });
  });
}
