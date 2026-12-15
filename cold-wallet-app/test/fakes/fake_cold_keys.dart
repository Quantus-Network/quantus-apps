import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/services/cold_key_service.dart';

/// In-memory stand-in for the Rust sealed-key API so widget and controller
/// tests run without the native library or OS keychain.
class FakeColdKeys extends ColdKeyService {
  bool available;
  String? sealed;
  SealedKeyFailure? refuseNext;
  Future<bool> Function()? onAvailable;
  Future<void> Function(String prompt)? onPrompt;

  /// When set, `deriveKeys` rejects phrases for which this returns false.
  bool Function(String phrase) isValidPhrase = (phrase) {
    final trimmed = phrase.trim();
    if (trimmed.isEmpty) return false;
    if (trimmed.startsWith('//')) return trimmed.length > 2;
    final words = trimmed.split(RegExp(r'\s+'));
    return (words.length == 12 || words.length == 24) && !words.contains('invalid');
  };

  final List<String> prompted = [];
  int seals = 0;
  int deletes = 0;

  FakeColdKeys({this.available = true, this.sealed});

  AccountPublicKey keyFor(String phrase, ColdAccount account) {
    final seed = '$phrase|${account.scheme.storageName}|${account.derivationPath}';
    final hash = _fnv(seed);
    final tag = hash.toRadixString(36).padLeft(8, '0');
    final address = 'qz$tag${account.scheme.storageName}:${account.derivationPath}:$tag';
    final length = account.scheme == DilithiumScheme.mlDsa65 ? 1952 : 2592;
    final pk = Uint8List(length);
    final bytes = utf8.encode(seed);
    for (var i = 0; i < pk.length; i++) {
      pk[i] = (bytes[i % bytes.length] ^ ((hash + i * 31) & 0xff)) & 0xff;
    }
    return AccountPublicKey(address: address, publicKey: pk);
  }

  static int _fnv(String input) {
    var h = 0x811c9dc5;
    for (final unit in input.codeUnits) {
      h ^= unit;
      h = (h * 0x01000193) & 0x7fffffff;
    }
    return h;
  }

  void _checkRefusal() {
    final failure = refuseNext;
    if (failure != null) {
      refuseNext = null;
      throw SealedKeyError(failure: failure, detail: 'injected ${failure.name}');
    }
  }

  Future<String> _open(String prompt) async {
    prompted.add(prompt);
    if (onPrompt != null) await onPrompt!(prompt);
    _checkRefusal();
    final phrase = sealed;
    if (phrase == null) {
      throw const SealedKeyError(failure: SealedKeyFailure.missing, detail: 'no sealed phrase');
    }
    return phrase;
  }

  @override
  Future<List<AccountPublicKey>> deriveKeys(String phrase, List<ColdAccount> accounts) async {
    _checkRefusal();
    if (!isValidPhrase(phrase)) {
      throw const SealedKeyError(failure: SealedKeyFailure.invalid, detail: 'invalid recovery phrase');
    }
    return [for (final a in accounts) keyFor(phrase, a)];
  }

  @override
  Future<bool> isSealAvailable() async {
    _checkRefusal();
    if (onAvailable != null) return onAvailable!();
    return available;
  }

  @override
  Future<bool> hasSealedPhrase() async {
    _checkRefusal();
    return sealed != null;
  }

  @override
  Future<void> seal(String phrase) async {
    _checkRefusal();
    if (!available) {
      throw const SealedKeyError(failure: SealedKeyFailure.unavailable, detail: 'no screen lock');
    }
    seals++;
    sealed = phrase;
  }

  @override
  Future<List<AccountPublicKey>> sealedKeys(List<ColdAccount> accounts, String prompt) async {
    final phrase = await _open(prompt);
    return [for (final a in accounts) keyFor(phrase, a)];
  }

  @override
  Future<Uint8List> signExtrinsic(
    ColdAccount account,
    String address,
    Uint8List message,
    int specVersion,
    String prompt,
  ) async {
    final phrase = await _open(prompt);
    final key = keyFor(phrase, account);
    if (key.address != address) {
      throw const SealedKeyError(failure: SealedKeyFailure.wrongAccount, detail: 'address mismatch');
    }
    return Uint8List.fromList([0x51, ...key.publicKey.take(31)]);
  }

  /// What each NEAR signature was asked to be over.
  final nearSigned = <NearPayloadKind>[];

  @override
  Future<Uint8List> signNear(
    ColdAccount account,
    String address,
    NearPayloadKind kind,
    List<int> payload,
    String prompt,
  ) async {
    final phrase = await _open(prompt);
    nearSigned.add(kind);
    final key = keyFor(phrase, account);
    if (key.address != address) {
      throw const SealedKeyError(failure: SealedKeyFailure.wrongAccount, detail: 'address mismatch');
    }
    return Uint8List.fromList([0x52, ...key.publicKey.take(31)]);
  }

  @override
  Future<String> reveal(String prompt) => _open(prompt);

  @override
  Future<void> delete() async {
    deletes++;
    sealed = null;
  }
}
