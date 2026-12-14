import 'dart:typed_data';

import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';

/// Dart facade over the Rust sealed-key API. Every read prompts once via OS
/// user presence, signs or derives inside Rust, and wipes secret memory before
/// returning. Throws [SealedKeyError].
class ColdKeyService {
  static AccountPath _path(ColdAccount account) => AccountPath(path: account.derivationPath, scheme: account.scheme);

  static List<AccountPath> _paths(List<ColdAccount> accounts) => [for (final account in accounts) _path(account)];

  Future<List<AccountPublicKey>> deriveKeys(String phrase, List<ColdAccount> accounts) =>
      deriveAccountKeys(phrase: phrase, accounts: _paths(accounts));

  Future<bool> isSealAvailable() => sealAvailable();

  Future<bool> hasSealedPhrase() => hasSealedPhraseRust();

  Future<void> seal(String phrase) => sealPhrase(phrase: phrase);

  Future<List<AccountPublicKey>> sealedKeys(List<ColdAccount> accounts, String prompt) =>
      sealedAccountKeys(accounts: _paths(accounts), prompt: prompt);

  Future<Uint8List> signExtrinsic(
    ColdAccount account,
    String address,
    Uint8List message,
    int specVersion,
    String prompt,
  ) => sealedSignExtrinsic(
    account: _path(account),
    address: address,
    message: message,
    specVersion: specVersion,
    entropy: hedgeEntropy(),
    prompt: prompt,
  );

  Future<Uint8List> signNear(
    ColdAccount account,
    String address,
    NearPayloadKind kind,
    List<int> payload,
    String prompt,
  ) => sealedSignNear(
    account: _path(account),
    address: address,
    kind: kind,
    payload: payload,
    entropy: hedgeEntropy(),
    prompt: prompt,
  );

  Future<String> reveal(String prompt) => revealSealedPhrase(prompt: prompt);

  Future<void> delete() => deleteSealedPhrase();
}

Future<bool> hasSealedPhraseRust() => hasSealedPhrase();
