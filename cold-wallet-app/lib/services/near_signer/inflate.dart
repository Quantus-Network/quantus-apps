import 'dart:typed_data';

/// Why [inflateRaw] refused its input.
enum InflateFailure {
  /// The input ends before the last block does.
  truncated,

  /// A block type, code, distance or table the format does not allow.
  invalidData,

  /// The stream yields another length than declared: it would overrun it,
  /// ends short, or has data after its last block.
  lengthMismatch,
}

class InflateException implements Exception {
  final InflateFailure failure;

  const InflateException(this.failure);

  @override
  String toString() => 'Raw DEFLATE refused: ${failure.name}';
}

/// Inflates raw DEFLATE (RFC 1951, no zlib or gzip header), which must yield
/// exactly [expectedLength] bytes. The output never grows past that length,
/// so a small request cannot inflate into all the device's memory, and
/// anything malformed throws [InflateException].
Uint8List inflateRaw(Uint8List data, int expectedLength) {
  if (expectedLength < 0) throw const InflateException(InflateFailure.lengthMismatch);
  return (_Decoder(data, expectedLength)..run()).output;
}

Never _fail(InflateFailure failure) => throw InflateException(failure);

/// A canonical Huffman code as a lookup table over [bits] input bits, least
/// significant first as they come from the stream. An entry is
/// `symbol << 4 | code length`; 0 marks a bit pattern no code starts with.
/// Codes shorter than [bits] fill every entry that begins with them.
class _Table {
  final Uint32List entries;
  final int bits;

  _Table._(this.entries, this.bits);

  factory _Table(List<int> lengths) {
    final counts = List.filled(16, 0);
    for (final length in lengths) {
      counts[length]++;
    }
    counts[0] = 0;
    var maxBits = 0;
    var left = 1;
    for (var length = 1; length <= 15; length++) {
      left = (left << 1) - counts[length];
      if (left < 0) _fail(InflateFailure.invalidData);
      if (counts[length] > 0) maxBits = length;
    }
    if (maxBits == 0) return _Table._(Uint32List(0), 0);

    final nextCode = List.filled(16, 0);
    var code = 0;
    for (var length = 1; length <= 15; length++) {
      code = (code + counts[length - 1]) << 1;
      nextCode[length] = code;
    }
    final entries = Uint32List(1 << maxBits);
    for (final (symbol, length) in lengths.indexed) {
      if (length == 0) continue;
      final canonical = nextCode[length]++;
      // The stream delivers a code most significant bit first, but bits are
      // read least significant first: index by the reversed code.
      var reversed = 0;
      for (var bit = 0; bit < length; bit++) {
        reversed |= ((canonical >> bit) & 1) << (length - 1 - bit);
      }
      for (var index = reversed; index < entries.length; index += 1 << length) {
        entries[index] = symbol << 4 | length;
      }
    }
    return _Table._(entries, maxBits);
  }
}

final _fixedLiterals = _Table([
  for (var symbol = 0; symbol < 288; symbol++)
    symbol < 144
        ? 8
        : symbol < 256
        ? 9
        : symbol < 280
        ? 7
        : 8,
]);

/// 30 codes of 5 bits; the two spare bit patterns are no distance code.
final _fixedDistances = _Table(List.filled(30, 5));

const _lengthBase = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258, //
];
const _lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0];
const _distanceBase = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, //
  8193, 12289, 16385, 24577,
];
const _distanceExtra = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, //
];

/// The order code-length code lengths are stored in a dynamic block header.
const _codeLengthOrder = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15];

class _Decoder {
  final Uint8List input;
  final Uint8List output;
  int _written = 0;
  int _position = 0;

  /// Unread bits, least significant first. Never more than 32.
  int _buffer = 0;
  int _bufferedBits = 0;

  _Decoder(this.input, int expectedLength) : output = Uint8List(expectedLength);

  void run() {
    bool last;
    do {
      last = _bits(1) == 1;
      switch (_bits(2)) {
        case 0:
          _storedBlock();
        case 1:
          _compressedBlock(_fixedLiterals, _fixedDistances);
        case 2:
          final (literals, distances) = _dynamicTables();
          _compressedBlock(literals, distances);
        default:
          _fail(InflateFailure.invalidData);
      }
    } while (!last);
    if (_written != output.length) _fail(InflateFailure.lengthMismatch);
    // Whole bytes after the last block are not padding.
    if (_bufferedBits ~/ 8 + (input.length - _position) != 0) _fail(InflateFailure.lengthMismatch);
  }

  void _refill() {
    while (_bufferedBits <= 24 && _position < input.length) {
      _buffer |= input[_position++] << _bufferedBits;
      _bufferedBits += 8;
    }
  }

  int _bits(int count) {
    if (_bufferedBits < count) {
      _refill();
      if (_bufferedBits < count) _fail(InflateFailure.truncated);
    }
    final value = _buffer & ((1 << count) - 1);
    _buffer >>= count;
    _bufferedBits -= count;
    return value;
  }

  int _decode(_Table table) {
    if (table.bits == 0) _fail(InflateFailure.invalidData);
    if (_bufferedBits < table.bits) _refill();
    final entry = table.entries[_buffer & ((1 << table.bits) - 1)];
    final length = entry & 0xF;
    if (length == 0) _fail(InflateFailure.invalidData);
    if (length > _bufferedBits) _fail(InflateFailure.truncated);
    _buffer >>= length;
    _bufferedBits -= length;
    return entry >> 4;
  }

  void _put(int byte) {
    if (_written == output.length) _fail(InflateFailure.lengthMismatch);
    output[_written++] = byte;
  }

  void _storedBlock() {
    // Drop the rest of the current byte, then LEN and its complement.
    final padding = _bufferedBits % 8;
    _buffer >>= padding;
    _bufferedBits -= padding;
    final length = _bits(16);
    if (length != (_bits(16) ^ 0xFFFF)) _fail(InflateFailure.invalidData);
    if (_written + length > output.length) _fail(InflateFailure.lengthMismatch);
    for (var i = 0; i < length; i++) {
      _put(_bits(8));
    }
  }

  (_Table, _Table) _dynamicTables() {
    final literalCount = _bits(5) + 257;
    final distanceCount = _bits(5) + 1;
    final codeLengthCount = _bits(4) + 4;
    if (literalCount > 286 || distanceCount > 30) _fail(InflateFailure.invalidData);
    final codeLengthLengths = List.filled(19, 0);
    for (var index = 0; index < codeLengthCount; index++) {
      codeLengthLengths[_codeLengthOrder[index]] = _bits(3);
    }
    final codeLengths = _Table(codeLengthLengths);
    final total = literalCount + distanceCount;
    final lengths = <int>[];
    void repeat(int value, int times) {
      if (lengths.length + times > total) _fail(InflateFailure.invalidData);
      lengths.addAll(Iterable.generate(times, (_) => value));
    }

    while (lengths.length < total) {
      final symbol = _decode(codeLengths);
      switch (symbol) {
        case < 16:
          lengths.add(symbol);
        case 16:
          if (lengths.isEmpty) _fail(InflateFailure.invalidData);
          repeat(lengths.last, 3 + _bits(2));
        case 17:
          repeat(0, 3 + _bits(3));
        default:
          repeat(0, 11 + _bits(7));
      }
    }
    // Every block ends with the end-of-block code, so it must have one.
    if (lengths[256] == 0) _fail(InflateFailure.invalidData);
    return (_Table(lengths.sublist(0, literalCount)), _Table(lengths.sublist(literalCount)));
  }

  void _compressedBlock(_Table literals, _Table distances) {
    while (true) {
      final symbol = _decode(literals);
      if (symbol < 256) {
        _put(symbol);
        continue;
      }
      if (symbol == 256) return;
      if (symbol > 285) _fail(InflateFailure.invalidData);
      final lengthIndex = symbol - 257;
      final length = _lengthBase[lengthIndex] + _bits(_lengthExtra[lengthIndex]);
      final distanceSymbol = _decode(distances);
      if (distanceSymbol >= 30) _fail(InflateFailure.invalidData);
      final distance = _distanceBase[distanceSymbol] + _bits(_distanceExtra[distanceSymbol]);
      if (distance > _written) _fail(InflateFailure.invalidData);
      if (_written + length > output.length) _fail(InflateFailure.lengthMismatch);
      // Byte by byte: the copy may overlap its own output.
      for (var i = 0; i < length; i++) {
        output[_written] = output[_written - distance];
        _written++;
      }
    }
  }
}
