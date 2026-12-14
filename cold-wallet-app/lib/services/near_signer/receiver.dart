import 'dart:math';
import 'dart:typed_data';

import 'package:quantus_cold_wallet/services/near_signer/fountain.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/text_codecs.dart';

class NearSignerProgress {
  /// Fragments recovered.
  final int known;

  /// K, the fragments the message takes.
  final int total;

  /// Message bytes.
  final int length;
  final int sessionId;

  const NearSignerProgress({required this.known, required this.total, required this.length, required this.sessionId});
}

sealed class ReceiveOutcome {
  const ReceiveOutcome();
}

/// Not a frame of the direction read: another QR code in view.
class NotAFrame extends ReceiveOutcome {
  const NotAFrame();
}

/// The frame carried nothing new.
class DuplicateFrame extends ReceiveOutcome {
  const DuplicateFrame();
}

/// A frame of another transfer, ignored. Three in a row from one new session
/// start over with it, reported as [ReceiveProgress].
class OtherSession extends ReceiveOutcome {
  const OtherSession();
}

class ReceiveProgress extends ReceiveOutcome {
  final NearSignerProgress progress;

  const ReceiveProgress(this.progress);
}

/// The message, checksum verified, padding removed.
class ReceiveComplete extends ReceiveOutcome {
  final Uint8List message;

  const ReceiveComplete(this.message);
}

/// Checksum mismatch, or frames of one session disagreeing about the message:
/// the receiver has started over. [reason] is for the user.
class ReceiveInvalid extends ReceiveOutcome implements Exception {
  final String reason;

  const ReceiveInvalid(this.reason);
}

class _Mixed {
  final Set<int> unknown;
  final Uint8List data;

  _Mixed(this.unknown, this.data);
}

/// The reading side of a NEAR Signer camera transfer. Fed the text of every
/// QR code the camera sees, it recovers the message by peeling: a mixed frame
/// whose other fragments are known yields the missing one, which may in turn
/// resolve earlier mixed frames. After [ReceiveComplete], [progress] stays
/// until [reset], so the owner can read the session id for the answer, and
/// more frames of that session are duplicates. The wallet reads requests; a
/// computer reads a long answer the same way, with [answers] set.
class NearSignerReceiver {
  /// Whether this reads answer frames (`NSR1:`) and not request frames.
  final bool answers;

  NearSignerReceiver({this.answers = false});

  /// Unknown fragment indexes the kept mixed frames may hold in all, per
  /// fragment of the message. Without a budget a hostile screen could declare
  /// 65 535 one-byte fragments and show frames mixing tens of thousands of
  /// them. An honest transfer stays far below it.
  static const heldIndexesPerFragment = 16;

  /// A mixed frame of more fragments than this is skipped before they are
  /// chosen, so codes held still in view cannot tie up the device.
  static const maxMixedDegree = 1024;

  /// Frames of one other session, in a row, that make it the transfer.
  static const _takeoverFrames = 3;

  NearSignerFrame? _session;
  List<Uint8List?> _known = const [];
  int _knownCount = 0;
  List<_Mixed> _mixed = [];
  int _heldIndexes = 0;
  bool _finished = false;
  int? _otherSessionId;
  int _otherSessionFrames = 0;

  NearSignerProgress? get progress {
    final session = _session;
    if (session == null) return null;
    return NearSignerProgress(
      known: _knownCount,
      total: session.fragmentCount,
      length: session.length,
      sessionId: session.sessionId,
    );
  }

  int get mixedFrames => _mixed.length;

  int get heldIndexes => _heldIndexes;

  void reset() {
    _session = null;
    _known = const [];
    _knownCount = 0;
    _mixed = [];
    _heldIndexes = 0;
    _finished = false;
    _otherSessionId = null;
    _otherSessionFrames = 0;
  }

  ReceiveOutcome receive(String text) {
    final frame = NearSignerFrame.parse(text, answer: answers);
    if (frame == null) return const NotAFrame();
    final session = _session;
    if (session == null) {
      _start(frame);
    } else if (frame.sessionId != session.sessionId) {
      _otherSessionFrames = _otherSessionId == frame.sessionId ? _otherSessionFrames + 1 : 1;
      _otherSessionId = frame.sessionId;
      if (_otherSessionFrames < _takeoverFrames) return const OtherSession();
      reset();
      _start(frame);
    } else {
      _otherSessionId = null;
      _otherSessionFrames = 0;
      if (frame.length != session.length || frame.fragmentSize != session.fragmentSize || frame.crc != session.crc) {
        reset();
        return const ReceiveInvalid(
          'The codes disagree about the request (its size or checksum). Scanning starts over.',
        );
      }
      if (_finished) return const DuplicateFrame();
    }
    return _absorb(frame);
  }

  void _start(NearSignerFrame frame) {
    _session = frame;
    _known = List.filled(frame.fragmentCount, null);
  }

  ReceiveOutcome _absorb(NearSignerFrame frame) {
    final session = _session!;
    final count = session.fragmentCount;
    if (Fountain.degree(session.sessionId, frame.sequence, count) > maxMixedDegree) return const DuplicateFrame();
    final data = Uint8List.fromList(frame.data);
    final unknown = <int>{};
    for (final index in Fountain.indexes(session.sessionId, frame.sequence, count)) {
      final fragment = _known[index];
      if (fragment == null) {
        unknown.add(index);
      } else {
        xorInto(data, fragment);
      }
    }
    if (unknown.isEmpty) return const DuplicateFrame();
    if (unknown.length == 1) {
      _learn(unknown.single, data);
    } else {
      if (_mixed.any((kept) => kept.unknown.length == unknown.length && kept.unknown.containsAll(unknown))) {
        return const DuplicateFrame();
      }
      // Bounded: the oldest frames go first, to keep at most 4096 frames and
      // the budget of unknown indexes.
      final cap = max(16, min(4 * count, 4096));
      final budget = heldIndexesPerFragment * count;
      var drop = 0;
      var held = _heldIndexes;
      while (drop < _mixed.length && (_mixed.length - drop >= cap || held + unknown.length > budget)) {
        held -= _mixed[drop++].unknown.length;
      }
      if (drop > 0) _mixed.removeRange(0, drop);
      _mixed.add(_Mixed(unknown, data));
      _heldIndexes = held + unknown.length;
    }
    if (_knownCount < count) return ReceiveProgress(progress!);

    _finished = true;
    _mixed = [];
    _heldIndexes = 0;
    final padded = Uint8List(count * session.fragmentSize);
    for (final (index, fragment) in _known.indexed) {
      padded.setRange(index * session.fragmentSize, (index + 1) * session.fragmentSize, fragment!);
    }
    final message = Uint8List.sublistView(padded, 0, session.length);
    if (Crc32.of(message) != session.crc) {
      reset();
      return const ReceiveInvalid("The request's checksum doesn't match. Scanning starts over.");
    }
    return ReceiveComplete(message);
  }

  /// Records a recovered fragment and peels every mixed frame it completes,
  /// in cascade.
  void _learn(int index, Uint8List data) {
    final queue = [index];
    _known[index] = data;
    _knownCount++;
    while (queue.isNotEmpty) {
      final solved = queue.removeLast();
      final remaining = <_Mixed>[];
      for (final entry in _mixed) {
        if (!entry.unknown.remove(solved)) {
          remaining.add(entry);
          continue;
        }
        xorInto(entry.data, _known[solved]!);
        _heldIndexes--;
        if (entry.unknown.length > 1) {
          remaining.add(entry);
          continue;
        }
        _heldIndexes--;
        final next = entry.unknown.single;
        if (_known[next] == null) {
          _known[next] = entry.data;
          _knownCount++;
          queue.add(next);
        }
      }
      _mixed = remaining;
    }
  }
}
