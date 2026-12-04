import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// A stored value that is not a recovery phrase sealed by this app, or one
/// that was changed after it was sealed.
class SealedPhraseUnreadable implements Exception {
  const SealedPhraseUnreadable(this.reason);

  final String reason;

  @override
  String toString() => 'The stored recovery phrase cannot be read: $reason';
}

/// Seals the recovery phrase with a Windows Hello key, over Windows' own
/// protection of the app's secure storage, which any program the same user
/// runs can undo without asking.
///
/// The key that encrypts the phrase (AES-256-GCM) comes from the Windows
/// Hello key's signature of a fixed challenge ([keyFromSignature]): the
/// signing key never leaves Windows Hello, and signs only after the person
/// passes its prompt. An RSA PKCS #1 v1.5 signature is the same each time,
/// so the same key comes back on every launch.
///
/// The person is asked once per launch: the key stays in memory until the
/// app quits or [forget] is called. Calls made while one asks share its
/// answer.
class WindowsHelloPhraseSeal implements RecoveryPhraseSeal {
  WindowsHelloPhraseSeal(this._hello);

  final WindowsHelloKeys _hello;

  /// The name of the Windows Hello key.
  static const keyName = 'app.quantus.wallet.recovery-phrase';

  /// What the Windows Hello key signs. Changing it orphans every sealed
  /// phrase.
  static final challenge = Uint8List.fromList(utf8.encode('Quantus Wallet: recovery phrase seal, version 1'));

  /// What a sealed phrase starts with: this format, version 1.
  static const _prefix = 'qhs1:';

  static const _nonceLength = 12;
  static const _macLength = 16;

  static final _cipher = AesGcm.with256bits();

  /// The encryption key that [signature] gives: HKDF-SHA256 (RFC 5869).
  /// Changing it orphans every sealed phrase.
  static Future<SecretKey> keyFromSignature(Uint8List signature) => Hkdf(hmac: Hmac.sha256(), outputLength: 32)
      .deriveKey(
        secretKey: SecretKey(signature),
        nonce: utf8.encode('Quantus Wallet recovery phrase seal'),
        info: utf8.encode('AES-256-GCM key, version 1'),
      );

  /// The key once Windows Hello has let it out in this run.
  Future<SecretKey>? _unlocked;

  @override
  Future<String> seal(String phrase) async {
    final key = await _unlock(createIfMissing: true);
    final box = await _cipher.encrypt(utf8.encode(phrase), secretKey: key);
    return '$_prefix${base64.encode(box.concatenation())}';
  }

  @override
  Future<String> open(String sealed) async {
    final box = _boxOf(sealed);
    final key = await _unlock(createIfMissing: false);
    try {
      return utf8.decode(await _cipher.decrypt(box, secretKey: key));
    } on SecretBoxAuthenticationError {
      throw const SealedPhraseUnreadable('it does not match its seal');
    } on FormatException {
      throw const SealedPhraseUnreadable('it is not text');
    }
  }

  @override
  Future<void> forget() async {
    _unlocked = null;
    await _hello.delete(keyName);
  }

  static SecretBox _boxOf(String sealed) {
    if (!sealed.startsWith(_prefix)) throw const SealedPhraseUnreadable('it is not sealed');
    final List<int> bytes;
    try {
      bytes = base64.decode(sealed.substring(_prefix.length));
    } on FormatException {
      throw const SealedPhraseUnreadable('its seal is damaged');
    }
    if (bytes.length < _nonceLength + _macLength) throw const SealedPhraseUnreadable('its seal is cut short');
    return SecretBox.fromConcatenation(bytes, nonceLength: _nonceLength, macLength: _macLength);
  }

  /// The key, asking Windows Hello for it the first time in this run. With
  /// [createIfMissing], a PC with no key yet gets one; otherwise a missing
  /// key is [WindowsHelloFailure.keyGone]. A failed ask is not kept: the next
  /// call asks again.
  Future<SecretKey> _unlock({required bool createIfMissing}) {
    final unlocking = _unlocked ??= _ask(createIfMissing: createIfMissing);
    return unlocking.catchError((Object error) {
      if (identical(_unlocked, unlocking)) _unlocked = null;
      throw error;
    });
  }

  Future<SecretKey> _ask({required bool createIfMissing}) async {
    Uint8List signature;
    try {
      signature = await _hello.sign(keyName, challenge);
    } on WindowsHelloException catch (e) {
      if (e.failure != WindowsHelloFailure.keyGone || !createIfMissing) rethrow;
      await _hello.create(keyName);
      signature = await _hello.sign(keyName, challenge);
    }
    return keyFromSignature(signature);
  }
}

/// The seal [platform] keeps recovery phrases under: Windows Hello on
/// Windows, none elsewhere, where the system's own storage asks the person
/// (macOS) or has no stronger lock to offer yet (Linux, finding 67).
RecoveryPhraseSeal? phraseSealFor(TargetPlatform platform, WindowsHelloKeys hello) =>
    platform == TargetPlatform.windows ? WindowsHelloPhraseSeal(hello) : null;
