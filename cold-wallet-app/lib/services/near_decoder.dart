import 'package:quantus_sdk/quantus_sdk.dart';

/// Decodes what a NEAR request carries, in Rust. Each method throws the
/// decoder's own message, a [String], for bytes that are not what it reads.
/// A class so that widget tests, which run without the Rust library, can pass
/// their own.
class NearDecoder {
  const NearDecoder();

  NearTransaction transaction(List<int> bytes) => decodeNearTransaction(transaction: bytes);

  NearTransaction delegateAction(List<int> bytes) => decodeNearDelegateAction(delegateAction: bytes);

  NearMessage message(List<int> bytes) => decodeNearMessage(payload: bytes);

  /// The account an ML-DSA-65 key stands for on its own (`0u…`), which a
  /// computer derives from the key it is shown.
  String accountOf(List<int> publicKey) => nearUniversalAccountId(publicKey: publicKey);
}
