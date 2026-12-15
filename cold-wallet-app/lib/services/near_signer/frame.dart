import 'dart:math';
import 'dart:typed_data';

import 'package:quantus_cold_wallet/services/near_signer/fountain.dart';
import 'package:quantus_cold_wallet/services/near_signer/text_codecs.dart';

/// One QR code of a NEAR Signer camera transfer: `NS1:` and the base45 of a
/// 19-byte header and a fragment. All integers are big-endian. An answer too
/// long for one code travels the other way in the same frames under `NSR1:`,
/// so a reader knows which direction a code belongs to.
///
/// The format is NEAR Signer's (https://github.com/near/near-signer-iOS,
/// README "Camera transfer", MIT licence), so a computer that shows requests
/// to that app shows them to this wallet unchanged.
class NearSignerFrame {
  /// A request's frames, computer to wallet.
  static const prefix = 'NS1:';

  /// An answer's frames, wallet to computer.
  static const answerPrefix = 'NSR1:';
  static const maxFragmentSize = 1200;
  static const maxFragmentCount = 65535;

  /// The largest payload plus the instruction and path in front of it.
  static const maxMessageLength = 1600021;
  static const _headerLength = 19;
  static const _type = 0x01;

  final int sessionId;
  final int length;
  final int fragmentSize;
  final int crc;
  final int sequence;
  final Uint8List data;

  /// Whether the frame is part of an answer.
  final bool answer;

  const NearSignerFrame({
    required this.sessionId,
    required this.length,
    required this.fragmentSize,
    required this.crc,
    required this.sequence,
    required this.data,
    this.answer = false,
  });

  /// K: how many fragments the message takes.
  int get fragmentCount => (length + fragmentSize - 1) ~/ fragmentSize;

  /// Null unless [text] is a well-formed frame of a request, or of an answer
  /// when [answer] is set, within the limits. Any other QR code in view gives
  /// null.
  static NearSignerFrame? parse(String text, {bool answer = false}) {
    final lead = answer ? answerPrefix : prefix;
    if (!text.startsWith(lead)) return null;
    final bytes = Base45.decode(text, lead.length);
    if (bytes == null || bytes.length < _headerLength || bytes[0] != _type) return null;
    final header = ByteData.sublistView(bytes);
    final frame = NearSignerFrame(
      sessionId: header.getUint32(1),
      length: header.getUint32(5),
      fragmentSize: header.getUint16(9),
      crc: header.getUint32(11),
      sequence: header.getUint32(15),
      data: Uint8List.sublistView(bytes, _headerLength),
      answer: answer,
    );
    final valid =
        frame.length >= 1 &&
        frame.length <= maxMessageLength &&
        frame.fragmentSize >= 1 &&
        frame.fragmentSize <= maxFragmentSize &&
        frame.data.length == frame.fragmentSize &&
        frame.fragmentCount <= maxFragmentCount;
    return valid ? frame : null;
  }

  String get text {
    final bytes = Uint8List(_headerLength + data.length);
    ByteData.sublistView(bytes)
      ..setUint8(0, _type)
      ..setUint32(1, sessionId)
      ..setUint32(5, length)
      ..setUint16(9, fragmentSize)
      ..setUint32(11, crc)
      ..setUint32(15, sequence);
    bytes.setRange(_headerLength, bytes.length, data);
    return (answer ? answerPrefix : prefix) + Base45.encode(bytes);
  }
}

/// XORs [other] into [target]; both have the same length.
void xorInto(Uint8List target, Uint8List other) {
  for (var i = 0; i < target.length; i++) {
    target[i] ^= other[i];
  }
}

/// The showing side of a transfer: splits a message into fragments and
/// produces frame after frame. A message shorter than [fragmentSize] is one
/// fragment of its own length.
class NearSignerSender {
  final int sessionId;
  final int fragmentSize;
  final int length;
  final int crc;
  final bool answer;
  final List<Uint8List> _fragments;

  NearSignerSender._(this.sessionId, this.fragmentSize, this.length, this.crc, this.answer, this._fragments);

  factory NearSignerSender(
    Uint8List message, {
    required int sessionId,
    required int fragmentSize,
    bool answer = false,
  }) {
    if (message.isEmpty || message.length > NearSignerFrame.maxMessageLength) {
      throw ArgumentError.value(message.length, 'message', 'must be 1…${NearSignerFrame.maxMessageLength} bytes');
    }
    if (fragmentSize < 1 || fragmentSize > NearSignerFrame.maxFragmentSize) {
      throw ArgumentError.value(fragmentSize, 'fragmentSize', 'must be 1…${NearSignerFrame.maxFragmentSize}');
    }
    final size = min(fragmentSize, message.length);
    final count = (message.length + size - 1) ~/ size;
    if (count > NearSignerFrame.maxFragmentCount) {
      throw ArgumentError.value(count, 'fragments', 'at most ${NearSignerFrame.maxFragmentCount} are possible');
    }
    final padded = Uint8List(count * size)..setRange(0, message.length, message);
    return NearSignerSender._(sessionId, size, message.length, Crc32.of(message), answer, [
      for (var index = 0; index < count; index++) Uint8List.sublistView(padded, index * size, (index + 1) * size),
    ]);
  }

  int get fragmentCount => _fragments.length;

  NearSignerFrame frame(int sequence) {
    final indexes = Fountain.indexes(sessionId, sequence, _fragments.length);
    final data = Uint8List.fromList(_fragments[indexes.first]);
    for (final index in indexes.skip(1)) {
      xorInto(data, _fragments[index]);
    }
    return NearSignerFrame(
      sessionId: sessionId,
      length: length,
      fragmentSize: fragmentSize,
      crc: crc,
      sequence: sequence,
      data: data,
      answer: answer,
    );
  }
}
