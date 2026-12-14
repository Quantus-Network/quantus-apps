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

  Future<Uint8List> signNear(ColdAccount account, String address, List<int> transaction, String prompt) =>
      sealedSignNear(
        account: _path(account),
        address: address,
        transaction: transaction,
        entropy: hedgeEntropy(),
        prompt: prompt,
      );

  Future<String> reveal(String prompt) => revealSealedPhrase(prompt: prompt);

  Future<void> delete() => deleteSealedPhrase();

  Future<Uint8List> exportViewingPage({
    required int startReceive,
    required int receive,
    required int startChange,
    required int change,
    required String prompt,
  }) => sealedViewPage(
    startReceive: startReceive,
    receive: receive,
    startChange: startChange,
    change: change,
    prompt: prompt,
  );

  Future<Uint8List> exportNullifiers({
    required Uint8List account,
    required List<ViewingRange> ranges,
    required String prompt,
  }) => sealedViewSync(account: account, ranges: ranges, prompt: prompt);

  Future<Uint8List> proveOfflinePayment({
    required Uint8List account,
    required Uint8List body,
    required int expectedFeeBps,
    required String binsDir,
    required String prompt,
  }) => sealedOfflinePayment(
    account: account,
    body: body,
    expectedFeeBps: expectedFeeBps,
    binsDir: binsDir,
    prompt: prompt,
  );
}

Future<bool> hasSealedPhraseRust() => hasSealedPhrase();
