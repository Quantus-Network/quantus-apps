/// A stored value that is not a recovery phrase sealed by this app, or one
/// that was changed after it was sealed.
class SealedPhraseUnreadable implements Exception {
  const SealedPhraseUnreadable(this.reason);

  final String reason;

  @override
  String toString() => 'The stored recovery phrase cannot be read: $reason';
}
