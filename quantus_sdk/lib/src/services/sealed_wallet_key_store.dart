import 'dart:async';
import 'dart:typed_data';

import 'package:quantus_sdk/src/extensions/keypair_extensions.dart';
import 'package:quantus_sdk/src/models/account.dart';
import 'package:quantus_sdk/src/rust/api/cold_key.dart';
import 'package:quantus_sdk/src/rust/api/wormhole.dart';

/// Hardware-backed per-wallet signing key store (backed by Rust `sealed_secret`
/// on iOS/Android).
///
/// When installed on SDK services ([SettingsService], [SubstrateService],
/// [AccountsService], [EncryptedAccountService]), recovery phrases are kept in
/// the OS hardware-backed keystore behind per-use user presence instead of
/// `FlutterSecureStorage`, and signing / wormhole proving execute inside Rust
/// without handing secret material to Dart.
abstract class SealedWalletKeyStore {
  static String mobileSlot(int walletIndex) => 'mobile_wallet_recovery_phrase_$walletIndex';

  static final Object _promptZoneKey = Object();

  /// Runs [action] with [prompt] as the system user-presence reason for any
  /// sealed key operation triggered inside it.
  static Future<T> withPrompt<T>(String prompt, Future<T> Function() action) =>
      runZoned(action, zoneValues: {_promptZoneKey: prompt});

  /// Returns the zone-scoped prompt if one was set via [withPrompt], else [fallback].
  static String currentPrompt(String fallback) => (Zone.current[_promptZoneKey] as String?) ?? fallback;

  /// True while a system biometric/passcode prompt triggered by this store is
  /// in flight, so lifecycle observers ignore the prompt's pause/resume cycle.
  bool get promptInProgress;

  /// Whether this device can currently enforce OS user presence. Never prompts.
  Future<bool> isAvailable();

  /// Whether wallet [walletIndex] currently holds a sealed phrase. Never prompts.
  Future<bool> hasPhrase(int walletIndex);

  /// Seals [phrase] for [walletIndex] behind OS user presence. Never prompts.
  Future<void> sealPhrase(int walletIndex, String phrase);

  /// Deletes the sealed phrase for [walletIndex]. Never prompts.
  Future<void> deletePhrase(int walletIndex);

  /// Deletes sealed phrases for every given [walletIndices]. Never prompts.
  Future<void> deleteAll(Iterable<int> walletIndices);

  /// Derives public keys for [accounts] from [walletIndex]'s sealed phrase. One prompt.
  Future<List<AccountPublicKey>> deriveAccountKeys(
    int walletIndex,
    List<AccountPath> accounts, {
    required String prompt,
  });

  /// Signs [message] for [account] inside Rust, refusing unless the derived key
  /// matches [account.accountId]. Returns `signature || publicKey`. One prompt.
  Future<Uint8List> signExtrinsic(
    Account account,
    Uint8List message, {
    required int specVersion,
    required String prompt,
  });

  /// Releases the recovery phrase of [walletIndex] for explicit display. One prompt.
  Future<String> revealPhrase(int walletIndex, {required String prompt});

  /// Derives public wormhole SS58 addresses at [paths]. One prompt.
  Future<List<String>> deriveWormholeAddresses(int walletIndex, List<String> paths, {required String prompt});

  /// Derives the `0x`-prefixed mining-rewards inner hash (`first_hash`) at [path]. One prompt.
  Future<String> deriveWormholeFirstHash(int walletIndex, String path, {required String prompt});

  /// Computes `0x`-prefixed nullifiers for [targets] inside Rust. One prompt.
  Future<List<String>> computeWormholeNullifiers(
    int walletIndex,
    List<WormholeNullifierTarget> targets, {
    required String prompt,
  });

  /// Proves a batch of wormhole leaf spends inside Rust. One prompt; secrets never leave Rust.
  Future<List<ProofOutput>> generateWormholeProofs(
    int walletIndex,
    List<SealedWormholeProofInput> inputs, {
    required String prompt,
  });

  /// Requests cancellation of an in-flight [generateWormholeProofs] call between leaves.
  void cancelWormholeProve();
}

/// Production [SealedWalletKeyStore] backed by Rust's `sealed_secret` module.
class RustSealedWalletKeyStore implements SealedWalletKeyStore {
  RustSealedWalletKeyStore({String Function(int walletIndex)? slotFor})
    : _slotFor = slotFor ?? SealedWalletKeyStore.mobileSlot;

  final String Function(int walletIndex) _slotFor;
  int _prompts = 0;

  @override
  bool get promptInProgress => _prompts > 0;

  Future<T> _prompting<T>(Future<T> Function() op) async {
    _prompts++;
    try {
      return await op();
    } finally {
      _prompts--;
    }
  }

  @override
  Future<bool> isAvailable() => sealAvailable();

  @override
  Future<bool> hasPhrase(int walletIndex) => hasSealedPhraseInSlot(slot: _slotFor(walletIndex));

  @override
  Future<void> sealPhrase(int walletIndex, String phrase) =>
      sealPhraseInSlot(slot: _slotFor(walletIndex), phrase: phrase);

  @override
  Future<void> deletePhrase(int walletIndex) => deleteSealedPhraseInSlot(slot: _slotFor(walletIndex));

  @override
  Future<void> deleteAll(Iterable<int> walletIndices) async {
    for (final index in walletIndices.toSet()) {
      await deletePhrase(index);
    }
  }

  @override
  Future<List<AccountPublicKey>> deriveAccountKeys(
    int walletIndex,
    List<AccountPath> accounts, {
    required String prompt,
  }) => _prompting(() => sealedAccountKeysInSlot(slot: _slotFor(walletIndex), accounts: accounts, prompt: prompt));

  @override
  Future<Uint8List> signExtrinsic(
    Account account,
    Uint8List message, {
    required int specVersion,
    required String prompt,
  }) => _prompting(
    () => sealedSignExtrinsicInSlot(
      slot: _slotFor(account.walletIndex),
      account: AccountPath(path: account.effectiveDerivationPath, scheme: account.keyScheme),
      address: account.accountId,
      message: message,
      specVersion: specVersion,
      entropy: hedgeEntropy(),
      prompt: prompt,
    ),
  );

  @override
  Future<String> revealPhrase(int walletIndex, {required String prompt}) =>
      _prompting(() => revealSealedPhraseInSlot(slot: _slotFor(walletIndex), prompt: prompt));

  @override
  Future<List<String>> deriveWormholeAddresses(int walletIndex, List<String> paths, {required String prompt}) =>
      _prompting(() => sealedWormholeAddressesInSlot(slot: _slotFor(walletIndex), paths: paths, prompt: prompt));

  @override
  Future<String> deriveWormholeFirstHash(int walletIndex, String path, {required String prompt}) =>
      _prompting(() => sealedWormholeFirstHashInSlot(slot: _slotFor(walletIndex), path: path, prompt: prompt));

  @override
  Future<List<String>> computeWormholeNullifiers(
    int walletIndex,
    List<WormholeNullifierTarget> targets, {
    required String prompt,
  }) => _prompting(() => sealedWormholeNullifiersInSlot(slot: _slotFor(walletIndex), targets: targets, prompt: prompt));

  @override
  Future<List<ProofOutput>> generateWormholeProofs(
    int walletIndex,
    List<SealedWormholeProofInput> inputs, {
    required String prompt,
  }) =>
      _prompting(() => sealedWormholeGenerateProofsInSlot(slot: _slotFor(walletIndex), inputs: inputs, prompt: prompt));

  @override
  void cancelWormholeProve() => cancelSealedWormholeProve();
}
