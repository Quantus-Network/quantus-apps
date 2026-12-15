/// Who asked for a signature, with the words the signing screens use where
/// the two differ. Its name is the device. The phone runs the Quantus hot
/// wallet and sends what it had signed. The computer behind a NEAR Signer
/// request may hand the signature on instead.
enum Asker {
  phone(use: 'send the transaction', used: 'the transaction was sent', again: 'sending again'),
  computer(use: 'use the signature', used: 'the signature was used', again: 'asking again');

  /// What it can still do with a signature it has scanned.
  final String use;

  /// That it did so.
  final String used;

  /// What the user does next, from a device they trust.
  final String again;

  const Asker({required this.use, required this.used, required this.again});
}
