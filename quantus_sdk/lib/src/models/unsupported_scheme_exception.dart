/// An account uses a signature scheme this build does not know, so it cannot
/// sign or size a fee here. A newer build stored it.
class UnsupportedSchemeException implements Exception {
  final String accountId;

  /// The scheme name as stored.
  final String scheme;

  const UnsupportedSchemeException({required this.accountId, required this.scheme});

  @override
  String toString() =>
      'This account uses a signature scheme ($scheme) that this version of Quantus does not support. '
      'Update Quantus to use this account.';
}
