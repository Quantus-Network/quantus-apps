import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/inflate.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/services/near_signer/receiver.dart';
import 'package:quantus_cold_wallet/services/near_signer/text_codecs.dart';

import '../fakes/near_signer_fakes.dart';
import 'vectors.dart';

Matcher refuses(InflateFailure failure) =>
    throwsA(isA<InflateException>().having((e) => e.failure, 'failure', failure));

Matcher answers(NearSignerStatus status) => throwsA(isA<NearSignerRefused>().having((e) => e.status, 'status', status));

/// Writes a DEFLATE stream by hand: bits least significant first, Huffman
/// codes most significant first, as the format packs them.
class BitWriter {
  final _bytes = <int>[];
  int _accumulator = 0;
  int _count = 0;

  void bits(int value, int width) {
    for (var bit = 0; bit < width; bit++) {
      _accumulator |= ((value >> bit) & 1) << _count;
      if (++_count == 8) {
        _bytes.add(_accumulator);
        _accumulator = 0;
        _count = 0;
      }
    }
  }

  void code(int value, int width) {
    for (var bit = width - 1; bit >= 0; bit--) {
      bits((value >> bit) & 1, 1);
    }
  }

  /// A fixed-Huffman literal.
  void literal(int byte) => byte < 144 ? code(0x30 + byte, 8) : code(0x190 + byte - 144, 9);

  Uint8List finish() => Uint8List.fromList([..._bytes, if (_count > 0) _accumulator]);
}

BitWriter fixedBlock() => BitWriter()
  ..bits(1, 1)
  ..bits(1, 2);

void main() {
  group('Raw DEFLATE', () {
    test('inflates a fixed Huffman stream', () {
      expect(inflateRaw(helloDeflated, 30), utf8.encode(helloText));
      expect(() => inflateRaw(helloDeflated, 29), refuses(InflateFailure.lengthMismatch));
      expect(() => inflateRaw(helloDeflated, 31), refuses(InflateFailure.lengthMismatch));
    });

    test('inflates an empty stream, and refuses no input', () {
      expect(inflateRaw(hexBytes('0300'), 0), isEmpty);
      expect(() => inflateRaw(Uint8List(0), 0), refuses(InflateFailure.truncated));
      expect(() => inflateRaw(hexBytes('0300'), 1), refuses(InflateFailure.lengthMismatch));
    });

    test('inflates a stored block', () {
      expect(inflateRaw(storedDeflated, 100), [for (var i = 0; i < 100; i++) i]);
      expect(() => inflateRaw(storedDeflated, 99), refuses(InflateFailure.lengthMismatch));
      expect(() => inflateRaw(Uint8List.sublistView(storedDeflated, 0, 50), 100), refuses(InflateFailure.truncated));
      final corrupt = Uint8List.fromList(storedDeflated)..[3] ^= 0x01;
      expect(() => inflateRaw(corrupt, 100), refuses(InflateFailure.invalidData), reason: 'LEN and NLEN disagree');
    });

    test('inflates dynamic Huffman codes and long matches', () {
      expect(dynamicDeflated.length, 1261);
      expect(dynamicDeflated[0] & 0x07, 5, reason: 'final block, dynamic Huffman');
      final expected = repetitiveData();
      expect(Crc32.of(expected), 0x0316D7FE);
      expect(inflateRaw(dynamicDeflated, 51200), expected);

      expect(
        () => inflateRaw(Uint8List.sublistView(dynamicDeflated, 0, 700), 51200),
        refuses(InflateFailure.truncated),
      );
      expect(() => inflateRaw(dynamicDeflated, 51199), refuses(InflateFailure.lengthMismatch));
      expect(() => inflateRaw(dynamicDeflated, 60000), refuses(InflateFailure.lengthMismatch));
      expect(
        () => inflateRaw(Uint8List.fromList([...dynamicDeflated, 0]), 51200),
        refuses(InflateFailure.lengthMismatch),
        reason: 'a byte after the last block',
      );
    });

    test('follows hand-written streams, and refuses the malformed ones', () {
      // "a" then a 3-byte copy from distance 1: "aaaa".
      final copy = fixedBlock()
        ..literal(0x61)
        ..code(1, 7)
        ..code(0, 5)
        ..code(0, 7);
      expect(inflateRaw(copy.finish(), 4), utf8.encode('aaaa'));

      // The same copy from distance 5, with one byte of output.
      final tooFar = fixedBlock()
        ..literal(0x61)
        ..code(1, 7)
        ..code(4, 5)
        ..bits(0, 1)
        ..code(0, 7);
      expect(() => inflateRaw(tooFar.finish(), 4), refuses(InflateFailure.invalidData));

      final badType = BitWriter()
        ..bits(1, 1)
        ..bits(3, 2);
      expect(() => inflateRaw(badType.finish(), 0), refuses(InflateFailure.invalidData));

      // The two spare fixed distance codes (30, 31) are not codes.
      final spareDistance = fixedBlock()
        ..literal(0x61)
        ..code(1, 7)
        ..code(30, 5)
        ..code(0, 7);
      expect(() => inflateRaw(spareDistance.finish(), 4), refuses(InflateFailure.invalidData));

      // A dynamic block whose code lengths leave out the end-of-block code:
      // 258 lengths of zero, as code 18 with 127 and then 109 extra repeats.
      final noEnd = BitWriter()
        ..bits(1, 1)
        ..bits(2, 2)
        ..bits(0, 5)
        ..bits(0, 5)
        ..bits(0, 4)
        ..bits(0, 3)
        ..bits(0, 3)
        ..bits(1, 3)
        ..bits(0, 3)
        ..code(0, 1)
        ..bits(127, 7)
        ..code(0, 1)
        ..bits(109, 7);
      expect(() => inflateRaw(noEnd.finish(), 0), refuses(InflateFailure.invalidData));
    });

    test('never writes past the declared length', () {
      // 1 000 literals, then 258-byte copies of them: a megabyte from 3 KB.
      final bomb = fixedBlock();
      for (var i = 0; i < 1000; i++) {
        bomb.literal(i & 0xFF);
      }
      const copies = (1024 * 1024 - 1000) ~/ 258;
      for (var i = 0; i < copies; i++) {
        bomb
          ..code(0xC5, 8)
          ..code(19, 5)
          ..bits(1000 - 769, 8);
      }
      bomb.code(0, 7);
      final stream = bomb.finish();
      const length = 1000 + copies * 258;
      final inflated = inflateRaw(stream, length);
      expect(
        [inflated[0], inflated[999], inflated[1000], inflated[length - 1]],
        [0, 999 & 0xFF, 0, (length - 1) % 1000 & 0xFF],
      );
      expect(() => inflateRaw(stream, 4096), refuses(InflateFailure.lengthMismatch));
    });
  });

  group('Request', () {
    Uint8List message(int instruction, [List<int> payload = const []]) =>
        Uint8List.fromList([instruction, ...ledgerPath, ...payload]);

    Uint8List compressed(int instruction, int length, List<int> body) =>
        message(instruction, [...(ByteData(4)..setUint32(0, length)).buffer.asUint8List(), ...body]);

    test('reads the instruction, the path and the payload', () {
      final request = NearSignerRequest.parse(message(0x42, [1, 2, 3]), sessionId: 7);
      expect((request.kind, request.path), (NearSignerRequestKind.transaction, "m/44'/397'/0'/0'/1'"));
      expect(request.payload, [1, 2, 3]);
      expect(NearSignerRequest.parse(message(0x47, [9]), sessionId: 7).kind, NearSignerRequestKind.message);
      expect(NearSignerRequest.parse(message(0x48, [9]), sessionId: 7).kind, NearSignerRequestKind.delegateAction);
      final key = NearSignerRequest.parse(message(0x44), sessionId: 7);
      expect(key.kind, NearSignerRequestKind.publicKey);
      expect(key.payload, isEmpty);
    });

    test('bit 0x40 of the instruction asks for an ML-DSA-65 key, as NEAR Signer reads it', () {
      // NEAR Signer's own values: 44 asks for the quantum-safe key, C2 is a
      // compressed transaction for it.
      expect(NearSignerRequest.parse(message(0x44), sessionId: 7).kind, NearSignerRequestKind.publicKey);
      final packed = NearSignerRequest.parse(compressed(0xC2, 3, [0x63, 0x64, 0x62, 0x06, 0x00]), sessionId: 7);
      expect(packed.kind, NearSignerRequestKind.transaction);
      expect(packed.payload, [1, 2, 3]);

      // Without the bit the request is for an ed25519 key, which this wallet
      // does not hold. NEAR Signer answers the other key type with B00B.
      for (final classic in [
        message(0x04),
        message(0x02, [1]),
        message(0x07, [1]),
        message(0x08, [1]),
      ]) {
        expect(
          () => NearSignerRequest.parse(classic, sessionId: 7),
          throwsA(
            isA<NearSignerRefused>()
                .having((e) => e.status, 'status', NearSignerStatus.badPath)
                .having((e) => e.classicKey, 'classicKey', isTrue),
          ),
        );
      }
      expect(
        () => NearSignerRequest.parse(
          Uint8List.fromList([0x42, ...hexBytes('8000002c8000003c' * 2), 0, 0, 0, 1]),
          sessionId: 7,
        ),
        throwsA(isA<NearSignerRefused>().having((e) => e.classicKey, 'classicKey', isFalse)),
        reason: 'a path outside NEAR is a bad path, whatever the key type',
      );
    });

    test('answers what NEAR Signer answers for a message that is no request', () {
      expect(() => NearSignerRequest.parse(Uint8List(20), sessionId: 7), answers(NearSignerStatus.invalidData));
      expect(
        () => NearSignerRequest.parse(message(0x45, [1]), sessionId: 7),
        answers(NearSignerStatus.unknownInstruction),
      );
      expect(
        () => NearSignerRequest.parse(message(0xC9, [1]), sessionId: 7),
        answers(NearSignerStatus.unknownInstruction),
      );
      expect(() => NearSignerRequest.parse(message(0x44, [1]), sessionId: 7), answers(NearSignerStatus.invalidData));

      Uint8List withPath(String path) => Uint8List.fromList([0x42, ...hexBytes(path), 1]);
      expect(
        () => NearSignerRequest.parse(withPath('8000002c8000003c800000008000000080000001'), sessionId: 7),
        answers(NearSignerStatus.badPath),
        reason: "another coin, 44'/60'",
      );
      expect(
        () => NearSignerRequest.parse(withPath('8000002c8000018d800000008000000000000001'), sessionId: 7),
        answers(NearSignerStatus.badPath),
        reason: 'the last level is not hardened',
      );
      expect(
        () => NearSignerRequest.parse(withPath('8000002b8000018d800000008000000080000001'), sessionId: 7),
        answers(NearSignerStatus.badPath),
        reason: "43', not BIP-44",
      );
      expect(
        NearSignerRequest.parse(withPath('8000002c8000018d800000058000000780000009'), sessionId: 7).path,
        "m/44'/397'/5'/7'/9'",
      );
    });

    test('inflates a compressed payload to exactly the length it declares', () {
      final request = NearSignerRequest.parse(compressed(0xC7, 30, helloDeflated), sessionId: 7);
      expect(request.kind, NearSignerRequestKind.message);
      expect(request.payload, utf8.encode(helloText));

      const invalid = NearSignerStatus.invalidData;
      expect(
        () => NearSignerRequest.parse(compressed(0xC4, 30, helloDeflated), sessionId: 7),
        answers(invalid),
        reason: 'a key',
      );
      expect(() => NearSignerRequest.parse(compressed(0xC7, 0, helloDeflated), sessionId: 7), answers(invalid));
      expect(() => NearSignerRequest.parse(compressed(0xC7, 29, helloDeflated), sessionId: 7), answers(invalid));
      expect(() => NearSignerRequest.parse(compressed(0xC7, 31, helloDeflated), sessionId: 7), answers(invalid));
      expect(
        () => NearSignerRequest.parse(compressed(0xC7, NearSignerRequest.maxPayload + 1, helloDeflated), sessionId: 7),
        answers(invalid),
      );
      expect(
        () => NearSignerRequest.parse(compressed(0xC7, 30, helloDeflated.sublist(0, 5)), sessionId: 7),
        answers(invalid),
        reason: 'truncated',
      );
      expect(
        () => NearSignerRequest.parse(message(0xC7, [0, 0]), sessionId: 7),
        answers(invalid),
        reason: 'no length field',
      );
      expect(
        () => NearSignerRequest.parse(compressed(0xC7, 30, []), sessionId: 7),
        answers(invalid),
        reason: 'no compressed bytes',
      );
      expect(
        () => NearSignerRequest.parse(compressed(0xC9, 30, helloDeflated), sessionId: 7),
        answers(NearSignerStatus.unknownInstruction),
      );
    });

    test('a compressed transaction arrives through the frames as the plain one', () {
      final transaction = base64.decode(functionCallTransaction);
      expect((transaction.length, functionCallDeflated.length), (202, 169));
      final sent = compressed(0xC2, 202, functionCallDeflated);
      expect((sent[0], sent.length), (0xC2, 21 + 4 + 169));
      expect(sent.sublist(21, 25), [0, 0, 0, 202]);

      final sender = NearSignerSender(sent, sessionId: 0xC0DE0001, fragmentSize: 60);
      final request = NearSignerRequest.parse(transfer(sender, from: 3).$1, sessionId: 7);
      expect((request.kind, request.path), (NearSignerRequestKind.transaction, "m/44'/397'/0'/0'/1'"));
      expect(request.payload, transaction);
    });
  });

  group('Response', () {
    test('the single code is what NEAR Signer shows', () {
      final response = NearSignerResponse(
        sessionId: 0x01020304,
        status: NearSignerStatus.ok,
        result: Uint8List(64)..fillRange(0, 64, 7),
      );
      expect(
        response.text,
        '080G40R4J000E1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70W3GE1R70ZC9V'
        '3V2',
      );
      expect(response.text.length, (75 * 8 + 4) ~/ 5);
      expect(response.groupedText.split(' ').length, 24);
      expect(response.groupedText.replaceAll(' ', ''), response.text);
      expect(response.fitsSingleCode, isTrue);
    });

    test('carries the session, the status word, the result and a checksum', () {
      final refused = NearSignerResponse(sessionId: 9, status: NearSignerStatus.keyMismatch).bytes;
      expect(refused.sublist(0, 7), [0x02, 0, 0, 0, 9, 0xB0, 0x0D]);
      expect(refused.length, 11);
      expect(ByteData.sublistView(refused).getUint32(7), Crc32.of(refused.sublist(0, 7)));

      expect(
        {for (final status in NearSignerStatus.values) status.name: status.word},
        {
          'ok': 0x9000,
          'userRejected': 0x6985,
          'parseFailed': 0xB005,
          'badPath': 0xB00B,
          'keyMismatch': 0xB00D,
          'noKey': 0x5515,
          'invalidData': 0x6A80,
          'unknownInstruction': 0x6D00,
        },
      );
    });

    test('an ML-DSA-65 result does not fit the single code', () {
      final signature = NearSignerResponse(sessionId: 1, status: NearSignerStatus.ok, result: Uint8List(3309));
      expect(signature.fitsSingleCode, isFalse);
      expect(signature.bytes.length, 7 + 3309 + 4);
      expect(
        NearSignerResponse(sessionId: 1, status: NearSignerStatus.ok, result: Uint8List(1952)).fitsSingleCode,
        isFalse,
      );
    });

    test('a signing request is answered with the signature alone, under its session', () {
      final request = nearSignerRequest(NearSignerRequestKind.message, payload: [1]);
      final signed = Uint8List.fromList([...List.filled(3309, 7), ...List.filled(1952, 9)]);
      final answer = request.signatureAnswer(signed, keyLength: 1952);

      expect((answer.sessionId, answer.status), (0x0A0B0C0D, NearSignerStatus.ok));
      expect(answer.result, List.filled(3309, 7));
    });

    test('a refusal carries the session and the status in the single code', () {
      final request = nearSignerRequest(NearSignerRequestKind.transaction, payload: [1]);
      final refusal = request.refusal(NearSignerStatus.keyMismatch);
      final read = ReadAnswer(refusal.bytes);

      expect((read.sessionId, read.status, read.result.length), (0x0A0B0C0D, 0xB00D, 0));
      expect(refusal.fitsSingleCode, isTrue);
      expect(refusal.text.length, (11 * 8 + 4) ~/ 5);
    });

    test('a long answer loops as NSR1 frames that carry the answer bytes under the request\'s session', () {
      final key = randomBytes(1952);
      final answer = nearSignerRequest(NearSignerRequestKind.publicKey).answer(key);
      final frames = answer.frames(fragmentSize: 300);

      expect(frames.length, 14, reason: '1963 bytes are 7 fragments, each shown once and as many mixed frames');
      expect(frames.every((frame) => frame.startsWith('NSR1:')), isTrue);
      final first = NearSignerFrame.parse(frames.first, answer: true)!;
      expect((first.sessionId, first.length, first.fragmentSize, first.sequence), (0x0A0B0C0D, 1963, 300, 0));
      expect(first.data, answer.bytes.sublist(0, 300));

      final read = ReadAnswer.fromFrames(frames);
      expect((read.sessionId, read.status), (0x0A0B0C0D, 0x9000));
      expect(read.result, key);
    });

    test('an answer frame is no request frame, and a request frame no answer frame', () {
      final answer = NearSignerResponse(sessionId: 1, status: NearSignerStatus.ok, result: Uint8List(3309)).frames();
      expect(NearSignerFrame.parse(answer.first), isNull);
      expect(NearSignerReceiver().receive(answer.first), isA<NotAFrame>());

      final request = NearSignerSender(Uint8List.fromList([0x44, ...ledgerPath]), sessionId: 1, fragmentSize: 500);
      expect(NearSignerFrame.parse(request.frame(0).text, answer: true), isNull);
      expect(NearSignerReceiver(answers: true).receive(request.frame(0).text), isA<NotAFrame>());
    });

    test('the answer frames are the ones NEAR Signer shows and reads', () {
      // The request vector of NEAR Signer's tests under the other prefix.
      final hello = NearSignerSender(
        Uint8List.fromList(utf8.encode('hello')),
        sessionId: 0x01020304,
        fragmentSize: 4,
        answer: true,
      );
      expect(hello.frame(0).text, 'NSR1:W50KB0YM0000KS0/N0W42E.G000E20: CI2');

      // A 64-byte result as frames: one fragment of the answer's own length.
      final short = NearSignerResponse(
        sessionId: 0x01020304,
        status: NearSignerStatus.ok,
        result: Uint8List(64)..fillRange(0, 64, 7),
      );
      expect(short.frames().first, 'NSR1:W50KB0YM0000UL9GM9EDD9+N000200X507H099I${':*0' * 32}DHRV5I');

      // A signature: 3320 bytes in 6 fragments of 600, 5312 characters as text.
      final signature = NearSignerResponse(
        sessionId: 0xA5A50001,
        status: NearSignerStatus.ok,
        result: Uint8List.fromList([for (var i = 0; i < 3309; i++) i % 251]),
      );
      expect((signature.bytes.length, signature.text.length, signature.fitsSingleCode), (3320, 5312, false));
      final frames = signature.frames();
      expect(frames.length, 12);
      final first = NearSignerFrame.parse(frames.first, answer: true)!;
      expect((first.sessionId, first.fragmentSize, first.fragmentCount), (0xA5A50001, 600, 6));
      expect(frames.first.length, lessThanOrEqualTo(1000), reason: 'one code stays readable from a phone screen');
      // A camera that reads every other frame still gets the answer.
      final sender = NearSignerSender(signature.bytes, sessionId: 0xA5A50001, fragmentSize: 600, answer: true);
      final read = ReadAnswer.fromFrames([for (var s = 1; s < 200; s += 2) sender.frame(s).text]);
      expect(read.sessionId, 0xA5A50001);
      expect(read.result, signature.result);
    });

    test('the loop completes for a camera that joins midway and misses frames', () {
      final signature = randomBytes(3309, seed: 3);
      final frames = nearSignerRequest(
        NearSignerRequestKind.delegateAction,
        payload: [1],
      ).answer(signature).frames(fragmentSize: 200);
      expect(frames.length, 34);

      final seen = [
        for (var shown = 20; shown < 20 + 3 * frames.length; shown++)
          if (shown % 3 != 0) frames[shown % frames.length],
      ];
      expect(ReadAnswer.fromFrames(seen).result, signature);
    });

    test('an answer frame never carries more than NEAR Signer puts in one', () {
      final frames = NearSignerResponse(
        sessionId: 1,
        status: NearSignerStatus.ok,
        result: Uint8List(3309),
      ).frames(fragmentSize: 5000);
      expect(NearSignerFrame.parse(frames.first, answer: true)!.fragmentSize, NearSignerResponse.frameFragmentSize);
      expect(frames.length, 12);
    });
  });
}
