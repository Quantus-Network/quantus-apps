import 'dart:math';

/// The fountain code of the NEAR Signer camera transfer: which fragments a
/// frame carries. Frames come in blocks of K. Even blocks are the fragments in
/// order, so every fragment passes by within 2K frames whenever the reader
/// starts watching. Odd blocks are XORs of pseudo-random sets, chosen the same
/// way by the side that shows the frames and the side that reads them, which
/// fill in what the camera missed.
abstract final class Fountain {
  static const _golden = 0x9E3779B9;
  static const _mask = 0xFFFFFFFF;

  /// The fragments mixed into frame [sequence] of a transfer of
  /// [fragmentCount] fragments.
  static List<int> indexes(int sessionId, int sequence, int fragmentCount) {
    if (_isPlain(sequence, fragmentCount)) return [sequence % fragmentCount];
    final next = _generator(sessionId, sequence);
    final degree = _mixedDegree(next(), fragmentCount);
    // A partial Fisher-Yates shuffle of 0..<fragmentCount that keeps only the
    // swapped positions, so a large transfer allocates no whole array a frame.
    final swapped = <int, int>{};
    final chosen = <int>[];
    for (var i = 0; i < degree; i++) {
      final j = i + next() % (fragmentCount - i);
      final atJ = swapped[j] ?? j;
      swapped[j] = swapped[i] ?? i;
      swapped[i] = atJ;
      chosen.add(atJ);
    }
    return chosen;
  }

  /// How many fragments frame [sequence] mixes, from the generator's first
  /// draw only: cheap even when the frame mixes thousands.
  static int degree(int sessionId, int sequence, int fragmentCount) =>
      _isPlain(sequence, fragmentCount) ? 1 : _mixedDegree(_generator(sessionId, sequence)(), fragmentCount);

  static bool _isPlain(int sequence, int fragmentCount) => (sequence ~/ fragmentCount).isEven;

  /// Ideal soliton distribution: half the frames mix 2 fragments, a sixth 3,
  /// a twelfth 4.
  static int _mixedDegree(int u, int fragmentCount) => min(_mask ~/ (_mask + 1 - u) + 1, fragmentCount);

  /// xorshift32, seeded so that both sides derive the same sequence.
  static int Function() _generator(int sessionId, int sequence) {
    var state = (sessionId ^ (sequence * _golden)) & _mask;
    if (state == 0) state = _golden;
    return () {
      state ^= (state << 13) & _mask;
      state ^= state >> 17;
      state ^= (state << 5) & _mask;
      return state;
    };
  }
}
