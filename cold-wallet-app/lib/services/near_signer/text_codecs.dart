import 'dart:typed_data';

/// Base45 (RFC 9285): two bytes become three characters of the QR
/// alphanumeric set, the densest text mode a QR code has. The frames of the
/// NEAR Signer camera transfer use it.
abstract final class Base45 {
  static const _alphabet = r'0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ $%*+-./:';
  static final List<int> _values = [
    for (var unit = 0; unit < 128; unit++) _alphabet.indexOf(String.fromCharCode(unit)),
  ];

  static String encode(List<int> bytes) {
    final units = Uint8List((bytes.length ~/ 2) * 3 + (bytes.length.isOdd ? 2 : 0));
    var out = 0;
    void put(int value) => units[out++] = _alphabet.codeUnitAt(value);
    var i = 0;
    for (; i + 1 < bytes.length; i += 2) {
      final value = bytes[i] << 8 | bytes[i + 1];
      put(value % 45);
      put(value ~/ 45 % 45);
      put(value ~/ 2025);
    }
    if (i < bytes.length) {
      put(bytes[i] % 45);
      put(bytes[i] ~/ 45);
    }
    return String.fromCharCodes(units);
  }

  /// The bytes of [text] from [start] on. Null for a character outside the
  /// alphabet, a length of 3n + 1, or a group above 65 535 (255 for a final
  /// pair).
  static Uint8List? decode(String text, [int start = 0]) {
    final length = text.length - start;
    if (length % 3 == 1) return null;
    final bytes = Uint8List(length ~/ 3 * 2 + (length % 3 == 2 ? 1 : 0));
    var out = 0;
    int valueAt(int index) {
      final unit = text.codeUnitAt(index);
      return unit < 128 ? _values[unit] : -1;
    }

    for (var i = start; i < text.length;) {
      final c = valueAt(i), d = valueAt(i + 1);
      if (c < 0 || d < 0) return null;
      if (text.length - i == 2) {
        final value = c + d * 45;
        if (value > 0xFF) return null;
        bytes[out++] = value;
        break;
      }
      final e = valueAt(i + 2);
      if (e < 0) return null;
      final value = c + d * 45 + e * 2025;
      if (value > 0xFFFF) return null;
      bytes[out++] = value >> 8;
      bytes[out++] = value & 0xFF;
      i += 3;
    }
    return bytes;
  }
}

/// Crockford's base32, uppercase without padding: the single answer code of
/// the camera transfer is in it, because a person may have to type it.
abstract final class Base32Crockford {
  static const _alphabet = '0123456789ABCDEFGHJKMNPQRSTVWXYZ';

  static String encode(List<int> bytes) {
    final out = StringBuffer();
    var buffer = 0;
    var bits = 0;
    for (final byte in bytes) {
      buffer = buffer << 8 | byte;
      bits += 8;
      while (bits >= 5) {
        bits -= 5;
        out.write(_alphabet[buffer >> bits & 0x1F]);
      }
      buffer &= (1 << bits) - 1;
    }
    if (bits > 0) out.write(_alphabet[buffer << (5 - bits) & 0x1F]);
    return out.toString();
  }
}

/// CRC-32 (IEEE 802.3, the one zlib and PNG use).
abstract final class Crc32 {
  static final Uint32List _table = Uint32List.fromList([for (var index = 0; index < 256; index++) _entry(index)]);

  static int _entry(int index) {
    var value = index;
    for (var bit = 0; bit < 8; bit++) {
      value = value.isOdd ? 0xEDB88320 ^ (value >> 1) : value >> 1;
    }
    return value;
  }

  static int of(List<int> bytes) {
    var crc = 0xFFFFFFFF;
    for (final byte in bytes) {
      crc = _table[(crc ^ byte) & 0xFF] ^ (crc >> 8);
    }
    return crc ^ 0xFFFFFFFF;
  }
}
