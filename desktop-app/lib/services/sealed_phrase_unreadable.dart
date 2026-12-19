/// A stored value that is not a seed phrase sealed by this app, or one
/// that was changed after it was sealed.
class SealedPhraseUnreadable implements Exception {
  const SealedPhraseUnreadable(this.reason);

  final String reason;

  @override
  String toString() => 'The stored seed phrase cannot be read: $reason';
}
