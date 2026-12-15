import 'dart:math';
import 'dart:typed_data';

import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/inflate.dart';
import 'package:quantus_cold_wallet/services/near_signer/text_codecs.dart';

/// The status words of an answer. Values match the NEAR Ledger app, as NEAR
/// Signer's do, so the computer reports the same errors for both.
enum NearSignerStatus {
  ok(0x9000),
  userRejected(0x6985),

  /// The payload is not what the instruction says it is.
  parseFailed(0xB005),

  /// Not 5 hardened levels under 44'/397', or a key of a type this wallet
  /// does not hold.
  badPath(0xB00B),

  /// The request names a key this wallet does not hold.
  keyMismatch(0xB00D),

  /// No key that can answer: the wallet holds no ML-DSA-65 account.
  noKey(0x5515),

  /// A message too short, a public key request with a payload, or a
  /// compressed payload that does not inflate to the length it declares.
  invalidData(0x6A80),
  unknownInstruction(0x6D00);

  final int word;

  const NearSignerStatus(this.word);
}

/// A message that is not a request this wallet answers with a result. The
/// computer is told [status] instead.
class NearSignerRefused implements Exception {
  final NearSignerStatus status;

  /// Whether the request is refused for asking for an ed25519 key.
  final bool classicKey;

  const NearSignerRefused(this.status) : classicKey = false;

  /// NEAR Signer answers a key of the other type with the bad path status.
  const NearSignerRefused.classicKey() : status = NearSignerStatus.badPath, classicKey = true;

  @override
  String toString() => 'NEAR Signer request refused: ${status.name}';
}

enum NearSignerRequestKind {
  transaction(0x02, 'transaction'),
  publicKey(0x04, 'public key request'),

  /// NEP-413: an off-chain message.
  message(0x07, 'message'),

  /// NEP-366: a delegate action, the body of a meta transaction.
  delegateAction(0x08, 'delegate action');

  final int instruction;

  /// What the request is for, as the screens name it.
  final String noun;

  const NearSignerRequestKind(this.instruction, this.noun);
}

/// The message the request frames carry: what a Ledger APDU would carry, with
/// the instruction in front. Offset 0 is the instruction, whose bit 0x80
/// marks a compressed payload and whose bit 0x40 asks for an ML-DSA-65 key;
/// offsets 1 to 20 are the derivation path; the payload follows.
class NearSignerRequest {
  static const compressedFlag = 0x80;

  /// Set for an ML-DSA-65 key, the only kind this wallet holds for NEAR.
  /// Clear for ed25519, as on a Ledger.
  static const mlDsa65Flag = 0x40;

  /// The largest payload, compressed or not.
  static const maxPayload = 1600000;
  static const _pathLevels = 5;
  static const _hardened = 0x80000000;
  static const _headerLength = 1 + _pathLevels * 4;

  /// The id of the transfer the request came in, which its answer carries
  /// back.
  final int sessionId;
  final NearSignerRequestKind kind;

  /// `m/44'/397'/…`, five hardened levels.
  final String path;

  /// `borsh(Transaction)`, `borsh(Payload)` or `borsh(DelegateAction)`,
  /// inflated; empty for a public key request.
  final Uint8List payload;

  const NearSignerRequest({required this.sessionId, required this.kind, required this.path, required this.payload});

  /// Throws [NearSignerRefused] with the status NEAR Signer answers for the
  /// same message.
  factory NearSignerRequest.parse(Uint8List message, {required int sessionId}) {
    if (message.length < _headerLength) throw const NearSignerRefused(NearSignerStatus.invalidData);
    final instruction = message[0] & ~(compressedFlag | mlDsa65Flag);
    final kind = NearSignerRequestKind.values.where((kind) => kind.instruction == instruction).firstOrNull;
    if (kind == null) throw const NearSignerRefused(NearSignerStatus.unknownInstruction);

    final levels = ByteData.sublistView(message, 1, _headerLength);
    final path = [for (var level = 0; level < _pathLevels; level++) levels.getUint32(level * 4)];
    if (path.any((level) => level < _hardened) || path[0] != _hardened + 44 || path[1] != _hardened + 397) {
      throw const NearSignerRefused(NearSignerStatus.badPath);
    }
    if (message[0] & mlDsa65Flag == 0) throw const NearSignerRefused.classicKey();

    var payload = Uint8List.sublistView(message, _headerLength);
    if (message[0] & compressedFlag != 0) {
      if (kind == NearSignerRequestKind.publicKey || payload.length < 4) {
        throw const NearSignerRefused(NearSignerStatus.invalidData);
      }
      final length = ByteData.sublistView(payload).getUint32(0);
      if (length < 1 || length > maxPayload) throw const NearSignerRefused(NearSignerStatus.invalidData);
      try {
        payload = inflateRaw(Uint8List.sublistView(payload, 4), length);
      } on InflateException {
        throw const NearSignerRefused(NearSignerStatus.invalidData);
      }
    }
    if (kind == NearSignerRequestKind.publicKey && payload.isNotEmpty) {
      throw const NearSignerRefused(NearSignerStatus.invalidData);
    }
    return NearSignerRequest(
      sessionId: sessionId,
      kind: kind,
      path: "m/${path.map((level) => "${level - _hardened}'").join('/')}",
      payload: payload,
    );
  }

  /// The answer that carries [result]: a signature or a public key.
  NearSignerResponse answer(Uint8List result) =>
      NearSignerResponse(sessionId: sessionId, status: NearSignerStatus.ok, result: result);

  /// The answer to a signing request: the signature alone out of the wallet's
  /// `signature ‖ public key`, as NEAR Signer answers. The computer named the
  /// key or asked for it before.
  NearSignerResponse signatureAnswer(Uint8List signed, {required int keyLength}) =>
      answer(Uint8List.sublistView(signed, 0, signed.length - keyLength));

  /// The answer that tells the computer why it gets no result.
  NearSignerResponse refusal(NearSignerStatus status) => NearSignerResponse(sessionId: sessionId, status: status);
}

/// The wallet's answer to a request: type `02`, the session id of the request,
/// a status word, the result and the CRC-32 of everything before.
///
/// It is shown as one QR code in Crockford base32 when that fits one code,
/// as a refusal does. An ML-DSA-65 signature is 3309 bytes and a key 1952,
/// more than one code holds, so those loop as `NSR1:` frames carrying the
/// same bytes under the request's session id, as NEAR Signer shows them.
class NearSignerResponse {
  static const _type = 0x02;

  /// The most characters one QR code holds (byte mode, error correction M,
  /// version 40).
  static const singleCodeLimit = 2331;

  /// The most bytes of the answer in one frame. Answer frames hold less than
  /// request frames: a phone screen read by a webcam.
  static const frameFragmentSize = 600;

  final int sessionId;
  final NearSignerStatus status;

  /// A signature or a public key; empty unless [status] is ok.
  final Uint8List result;

  NearSignerResponse({required this.sessionId, required this.status, Uint8List? result})
    : result = result ?? Uint8List(0);

  bool get fitsSingleCode => text.length <= singleCodeLimit;

  Uint8List get bytes {
    final bytes = Uint8List(7 + result.length + 4);
    final view = ByteData.sublistView(bytes)
      ..setUint8(0, _type)
      ..setUint32(1, sessionId)
      ..setUint16(5, status.word);
    bytes.setRange(7, 7 + result.length, result);
    view.setUint32(bytes.length - 4, Crc32.of(Uint8List.sublistView(bytes, 0, bytes.length - 4)));
    return bytes;
  }

  /// The single code's text.
  String get text => Base32Crockford.encode(bytes);

  /// [text] in groups of five, for reading out or typing.
  String get groupedText {
    final text = this.text;
    return [for (var i = 0; i < text.length; i += 5) text.substring(i, min(i + 5, text.length))].join(' ');
  }

  /// The codes to loop for an answer that does not fit the single one: every
  /// fragment of [bytes] once, then as many mixed frames, so a camera that
  /// misses some codes still completes on the ones that follow. At most
  /// [frameFragmentSize] bytes go in a frame, fewer when [fragmentSize] asks
  /// for smaller codes.
  List<String> frames({int fragmentSize = frameFragmentSize}) {
    final sender = NearSignerSender(
      bytes,
      sessionId: sessionId,
      fragmentSize: min(fragmentSize, frameFragmentSize),
      answer: true,
    );
    return [for (var sequence = 0; sequence < 2 * sender.fragmentCount; sequence++) sender.frame(sequence).text];
  }
}
