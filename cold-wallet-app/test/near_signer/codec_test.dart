import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/services/near_signer/fountain.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/receiver.dart';
import 'package:quantus_cold_wallet/services/near_signer/text_codecs.dart';

import 'vectors.dart';

/// The known values are NEAR Signer's own (its Swift, JavaScript and Rust
/// tests), so this codec reads what its hosts show.
void main() {
  group('Base45', () {
    test('matches RFC 9285', () {
      expect(Base45.encode(utf8.encode('AB')), 'BB8');
      expect(Base45.encode(utf8.encode('Hello!!')), '%69 VD92EX0');
      expect(Base45.encode(utf8.encode('base-45')), 'UJCLQE7W581');
      expect(Base45.decode('QED8WEX0'), utf8.encode('ietf!'));
      expect(Base45.decode('%69 VD92EX0'), utf8.encode('Hello!!'));
      expect(Base45.decode('FGW'), [0xFF, 0xFF]);
      expect(Base45.decode('xxBB8', 2), utf8.encode('AB'));
    });

    test('round-trips every length', () {
      for (final length in [0, 1, 2, 3, 100, 1001, 1219]) {
        final bytes = Uint8List.fromList([for (var i = 0; i < length; i++) (i * 37 + 11) & 0xFF]);
        expect(Base45.decode(Base45.encode(bytes)), bytes, reason: '$length bytes');
      }
    });

    test('refuses text that is not base45', () {
      for (final bad in ['GGW', ':::', 'A', 'abc', '::', 'ab8', 'BB8A', 'BBé']) {
        expect(Base45.decode(bad), isNull, reason: bad);
      }
    });
  });

  test('CRC-32 is the IEEE one', () {
    expect(Crc32.of(utf8.encode('123456789')), 0xCBF43926);
    expect(Crc32.of(utf8.encode('hello')), 0x3610A686);
    expect(Crc32.of(const []), 0);
  });

  test('Crockford base32 encodes uppercase without padding', () {
    expect(Base32Crockford.encode(utf8.encode('f')), 'CR');
    expect(Base32Crockford.encode(utf8.encode('foobar')), 'CSQPYRK1E8');
    expect(Base32Crockford.encode(const []), '');
    expect(Base32Crockford.encode(randomBytes(75)), matches(RegExp(r'^[0-9A-HJKMNP-TV-Z]{120}$')));
  });

  group('Fountain', () {
    test('even blocks are the fragments in order', () {
      expect(Fountain.indexes(7, 3, 10), [3]);
      expect(Fountain.indexes(7, 0, 1), [0]);
      expect(Fountain.indexes(7, 99, 1), [0]);
      expect(Fountain.indexes(7, 23, 10), [3]);
      expect(Fountain.indexes(7, 538, 4), [2]);
      expect(Fountain.indexes(0x12345678, 3, 7), [3]);
      expect(Fountain.indexes(0x12345678, 17, 7), [3]);
      expect(Fountain.indexes(5, 3, 7), [3]);
      expect(Fountain.indexes(5, 17, 7), [3]);
    });

    test('odd blocks mix the fragments the other implementations mix', () {
      expect(Fountain.indexes(7, 15, 10).length, greaterThan(1));
      expect(Fountain.indexes(5, 10, 7).length, greaterThan(1));
      expect(Fountain.indexes(0x12345678, 10, 7), [1, 2]);
      expect(Fountain.indexes(1, 1000, 300), [130, 181, 258]);
      const expected = [
        [0, 6],
        [1, 7, 14],
        [6, 16, 7],
        [16, 11],
        [16, 5, 4, 7, 13, 18, 11, 17, 1, 9, 0, 2, 6, 3, 12, 8, 19, 15, 14, 10],
        [5, 19, 17],
        [0, 17],
        [4, 14],
        [5, 7, 9],
        [10, 12],
        [9, 1, 2],
        [12, 0],
      ];
      for (final (offset, indexes) in expected.indexed) {
        expect(Fountain.indexes(0xDEADBEEF, 20 + offset, 20), indexes, reason: 'sequence ${20 + offset}');
      }
    });

    test('a frame never mixes a fragment twice, and its degree is its first draw', () {
      for (var sequence = 10; sequence < 2000; sequence++) {
        final indexes = Fountain.indexes(0xDEADBEEF, sequence, 10);
        expect(indexes.length, inInclusiveRange(1, 10));
        expect(indexes.toSet().length, indexes.length);
        expect(indexes.every((index) => index >= 0 && index < 10), isTrue);
        expect(Fountain.degree(0xDEADBEEF, sequence, 10), indexes.length);
      }
      expect(Fountain.indexes(0, 1, 1), [0], reason: 'a zero seed is replaced');
    });

    test('half the mixed frames mix two fragments', () {
      var pairs = 0;
      var mixed = 0;
      for (var sequence = 300; sequence < 20100; sequence++) {
        if ((sequence ~/ 300).isEven) continue;
        mixed++;
        if (Fountain.degree(1, sequence, 300) == 2) pairs++;
      }
      expect(mixed, 9900);
      expect(pairs, inInclusiveRange(4455, 5445));
    });
  });

  group('Frame', () {
    final sender = NearSignerSender(Uint8List.fromList(utf8.encode('hello')), sessionId: 0x01020304, fragmentSize: 4);

    test('texts match the other implementations', () {
      expect(sender.fragmentCount, 2);
      expect(sender.frame(0).text, 'NS1:W50KB0YM0000KS0/N0W42E.G000E20: CI2');
      expect(sender.frame(1).text, 'NS1:W50KB0YM0000KS0/N0W42E.G00078000000');
    });

    test('parses what it writes', () {
      final frame = NearSignerFrame.parse(sender.frame(0).text)!;
      expect(
        (frame.sessionId, frame.length, frame.fragmentSize, frame.crc, frame.sequence),
        (0x01020304, 5, 4, 0x3610A686, 0),
      );
      expect(frame.data, utf8.encode('hell'));
      expect(NearSignerFrame.parse(sender.frame(1).text)!.data, [0x6F, 0, 0, 0]);
      expect(NearSignerFrame.parse(sender.frame(1).text)!.sequence, 1);
    });

    test('refuses anything that is not a frame within the limits', () {
      NearSignerFrame? withHeader({int length = 5, int fragmentSize = 4, int dataLength = 4, int type = 1}) {
        final bytes = Uint8List(19 + dataLength);
        ByteData.sublistView(bytes)
          ..setUint8(0, type)
          ..setUint32(5, length)
          ..setUint16(9, fragmentSize);
        return NearSignerFrame.parse('NS1:${Base45.encode(bytes)}');
      }

      expect(withHeader(), isNotNull);
      expect(withHeader(type: 2), isNull);
      expect(withHeader(length: 0), isNull);
      expect(withHeader(length: NearSignerFrame.maxMessageLength, fragmentSize: 1200, dataLength: 1200), isNotNull);
      expect(withHeader(length: NearSignerFrame.maxMessageLength + 1, fragmentSize: 1200, dataLength: 1200), isNull);
      expect(withHeader(fragmentSize: 0, dataLength: 0), isNull);
      expect(withHeader(fragmentSize: 1201, dataLength: 1201), isNull);
      expect(withHeader(dataLength: 3), isNull, reason: 'data shorter than the fragment size');
      expect(withHeader(dataLength: 5), isNull, reason: 'data longer than the fragment size');
      expect(withHeader(length: 65535, fragmentSize: 1, dataLength: 1), isNotNull);
      expect(withHeader(length: 65536, fragmentSize: 1, dataLength: 1), isNull, reason: 'more than 65 535 fragments');

      expect(NearSignerFrame.parse('NS1:W50KB0YM0000KS0/N0W42E.G000E20: CI'), isNull, reason: 'a byte missing');
      expect(NearSignerFrame.parse('ns1:W50KB0YM0000KS0/N0W42E.G000E20: CI2'), isNull);
      expect(NearSignerFrame.parse('NS1:BB8'), isNull);
      expect(NearSignerFrame.parse('https://example.com'), isNull);
      expect(NearSignerFrame.parse('hello'), isNull);
      expect(NearSignerFrame.parse(''), isNull);
    });

    test('a sender takes only a message it can frame', () {
      final short = NearSignerSender(Uint8List.fromList([1, 2, 3]), sessionId: 9, fragmentSize: 500);
      expect((short.fragmentCount, short.fragmentSize), (1, 3));
      expect(() => NearSignerSender(Uint8List(0), sessionId: 1, fragmentSize: 10), throwsArgumentError);
      expect(
        () => NearSignerSender(Uint8List(NearSignerFrame.maxMessageLength + 1), sessionId: 1, fragmentSize: 10),
        throwsArgumentError,
      );
      expect(() => NearSignerSender(Uint8List(10), sessionId: 1, fragmentSize: 0), throwsArgumentError);
      expect(() => NearSignerSender(Uint8List(10), sessionId: 1, fragmentSize: 1201), throwsArgumentError);
      expect(() => NearSignerSender(Uint8List(70000), sessionId: 1, fragmentSize: 1), throwsArgumentError);
    });
  });

  group('Receiver', () {
    test('recovers a message shown in order', () {
      final message = randomBytes(1234);
      final sender = NearSignerSender(message, sessionId: 42, fragmentSize: 100);
      expect(sender.fragmentCount, 13);
      final receiver = NearSignerReceiver();
      for (var sequence = 0; sequence < 12; sequence++) {
        final outcome = receiver.receive(sender.frame(sequence).text) as ReceiveProgress;
        expect(
          (outcome.progress.known, outcome.progress.total, outcome.progress.length, outcome.progress.sessionId),
          (sequence + 1, 13, 1234, 42),
        );
      }
      expect((receiver.receive(sender.frame(12).text) as ReceiveComplete).message, message);
      expect(receiver.progress!.sessionId, 42, reason: 'kept for the answer');
      expect(receiver.receive(sender.frame(0).text), isA<DuplicateFrame>(), reason: 'stays complete');
      expect(receiver.receive('hello'), isA<NotAFrame>());
    });

    test('recovers a message from a lossy stream joined midway', () {
      final message = randomBytes(30000);
      final sender = NearSignerSender(message, sessionId: 0xDEADBEEF, fragmentSize: 300);
      final (received, frames) = transfer(sender, from: 57, loss: 0.4);
      expect(received, message);
      expect(
        frames,
        lessThan(sender.fragmentCount * 3),
        reason: '$frames frames for ${sender.fragmentCount} fragments',
      );
    });

    test('recovers a message joined in a mixed block', () {
      final message = randomBytes(1000);
      final sender = NearSignerSender(message, sessionId: 7, fragmentSize: 250);
      expect(Fountain.indexes(7, 538, 4), [2]);
      expect(transfer(sender, from: 5).$1, message);
      expect(transfer(sender, from: 538).$1, message);
    });

    test('recovers a single fragment from a mixed frame', () {
      final sender = NearSignerSender(Uint8List.fromList([0x78]), sessionId: 3, fragmentSize: 50);
      expect((NearSignerReceiver().receive(sender.frame(5).text) as ReceiveComplete).message, [0x78]);
    });

    test('recovers 300 KB through 30% loss', () {
      final message = randomBytes(300000);
      final sender = NearSignerSender(message, sessionId: 0xC0FFEE, fragmentSize: 500);
      final (received, frames) = transfer(sender, loss: 0.3);
      expect(received, message);
      expect(frames, lessThan(sender.fragmentCount * 3));
    });

    test('starts over on a checksum mismatch', () {
      final sender = NearSignerSender(randomBytes(300), sessionId: 5, fragmentSize: 100);
      final receiver = NearSignerReceiver();
      receiver.receive(sender.frame(0).text);
      receiver.receive(sender.frame(1).text);
      final last = sender.frame(2);
      final corrupt = NearSignerFrame(
        sessionId: last.sessionId,
        length: last.length,
        fragmentSize: last.fragmentSize,
        crc: last.crc,
        sequence: last.sequence,
        data: Uint8List.fromList(last.data)..[99] ^= 0xFF,
      );
      expect((receiver.receive(corrupt.text) as ReceiveInvalid).reason, contains('checksum'));
      expect(receiver.progress, isNull);
      expect(receiver.receive(sender.frame(0).text), isA<ReceiveProgress>());
    });

    test('starts over when frames of one session disagree about the message', () {
      final sender = NearSignerSender(randomBytes(300), sessionId: 5, fragmentSize: 100);
      final other = NearSignerSender(randomBytes(400, seed: 9), sessionId: 5, fragmentSize: 100);
      final receiver = NearSignerReceiver();
      receiver.receive(sender.frame(0).text);
      expect((receiver.receive(other.frame(1).text) as ReceiveInvalid).reason, contains('disagree'));
      expect(receiver.progress, isNull);
    });

    test('another session takes over after three frames in a row', () {
      final first = NearSignerSender(randomBytes(300), sessionId: 1, fragmentSize: 100);
      final second = NearSignerSender(randomBytes(50, seed: 3), sessionId: 2, fragmentSize: 25);
      final receiver = NearSignerReceiver();
      receiver.receive(first.frame(0).text);
      expect(receiver.receive(second.frame(0).text), isA<OtherSession>());
      expect(receiver.receive(first.frame(1).text), isA<ReceiveProgress>(), reason: 'the count starts again');
      expect(receiver.receive(second.frame(0).text), isA<OtherSession>());
      expect(receiver.receive(second.frame(0).text), isA<OtherSession>());
      final outcome = receiver.receive(second.frame(1).text) as ReceiveProgress;
      expect((outcome.progress.sessionId, outcome.progress.total, outcome.progress.known), (2, 2, 1));
      expect(receiver.receive(second.frame(1).text), isA<DuplicateFrame>());
      expect(receiver.receive(first.frame(2).text), isA<OtherSession>());
    });

    test('keeps a bounded number of mixed frames', () {
      // Fragments 0 and 1 never arrive directly, only mixed frames: many more
      // than are kept.
      final message = randomBytes(4000);
      final sender = NearSignerSender(message, sessionId: 31, fragmentSize: 1000);
      final receiver = NearSignerReceiver();
      receiver.receive(sender.frame(2).text);
      receiver.receive(sender.frame(3).text);
      ReceiveOutcome? outcome;
      for (var sequence = 4; sequence < 5000; sequence++) {
        if (sequence % 4 < 2 && (sequence ~/ 4).isEven) continue;
        outcome = receiver.receive(sender.frame(sequence).text);
        expect(receiver.mixedFrames, lessThanOrEqualTo(16));
        if (outcome is ReceiveComplete) break;
      }
      expect((outcome as ReceiveComplete).message, message);
    });

    test('skips frames that mix more than 1024 fragments', () {
      // A hostile screen declares 65 535 one-byte fragments and holds up
      // codes that mix thousands of them.
      const count = 65535;
      final sender = NearSignerSender(Uint8List(count)..fillRange(0, count, 0x5A), sessionId: 77, fragmentSize: 1);
      final receiver = NearSignerReceiver();
      var wide = 0;
      for (var sequence = count; wide < 20; sequence++) {
        final degree = Fountain.degree(77, sequence, count);
        if (degree <= NearSignerReceiver.maxMixedDegree) continue;
        if (wide < 3) expect(Fountain.indexes(77, sequence, count).length, degree);
        expect(receiver.receive(sender.frame(sequence).text), isA<DuplicateFrame>());
        wide++;
      }
      expect(receiver.heldIndexes, 0);
      for (var sequence = count; ; sequence++) {
        if (Fountain.degree(77, sequence, count) != 3) continue;
        receiver.receive(sender.frame(sequence).text);
        break;
      }
      expect(receiver.heldIndexes, 3, reason: 'a frame of a few fragments is kept');
    });

    test('holds a bounded number of unknown fragment indexes', () {
      const count = 2000;
      const budget = NearSignerReceiver.heldIndexesPerFragment * count;
      final sender = NearSignerSender(Uint8List(count)..fillRange(0, count, 0x5A), sessionId: 78, fragmentSize: 1);
      final receiver = NearSignerReceiver();
      var shown = 0;
      for (var sequence = count; shown <= 2 * budget; sequence++) {
        final degree = Fountain.degree(78, sequence, count);
        if (degree <= 200 || degree > NearSignerReceiver.maxMixedDegree) continue;
        receiver.receive(sender.frame(sequence).text);
        shown += degree;
        expect(receiver.heldIndexes, lessThanOrEqualTo(budget));
      }
      expect(
        receiver.heldIndexes,
        greaterThan(budget - NearSignerReceiver.maxMixedDegree),
        reason: 'kept while they fit',
      );
    });
  });
}
