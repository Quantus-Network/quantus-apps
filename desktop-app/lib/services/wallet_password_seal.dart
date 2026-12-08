import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:quantus_desktop_wallet/services/sealed_phrase_unreadable.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// A recovery phrase was read before the wallet password opened the seal in
/// this run: the person has to type it ([WalletPasswordSeal.unlock]).
class WalletPasswordNeeded implements Exception {
  const WalletPasswordNeeded();

  @override
  String toString() => 'The wallet password is needed to open the recovery phrase.';
}

/// The key [password] gives with [salt]; see [deriveWalletKey].
typedef DeriveWalletKey = Future<List<int>> Function(String password, List<int> salt);

/// Writes every stored recovery phrase again, each sealed by [sealAgain]:
/// what [WalletPasswordSeal.change] runs between the old key and the new.
typedef ResealPhrases = Future<void> Function(Future<String> Function(String phrase) sealAgain);

/// The name of the isolate [deriveWalletKey] runs in.
const deriveWalletKeyIsolateName = 'wallet password key';

/// The encryption key [password] gives with [salt], worked out by [compute]
/// in an isolate of its own: it takes a third of a second or more, which
/// the window's isolate would spend away from drawing.
Future<List<int>> deriveWalletKey(String password, List<int> salt, {DeriveWalletKey compute = argon2idWalletKey}) =>
    Isolate.run(() => compute(password, salt), debugName: deriveWalletKeyIsolateName);

/// The encryption key [password] gives with [salt]: Argon2id (RFC 9106) over
/// the password as UTF-8, 64 MiB, 3 passes, one lane, 32 bytes. Changing it
/// orphans every sealed phrase.
Future<List<int>> argon2idWalletKey(String password, List<int> salt) async {
  final key = await Argon2id(
    memory: 65536,
    iterations: 3,
    parallelism: 1,
    hashLength: 32,
  ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
  return key.extractBytes();
}

/// Seals the recovery phrase with a password the person chooses for the
/// wallet, over the Linux keyring, which any program the same user runs can
/// read while the person is logged in (finding 67).
///
/// The password gives the key ([deriveWalletKey]) that encrypts the phrase
/// (AES-256-GCM). One salt serves the whole install: chosen with the password
/// and stored at the front of every sealed phrase, so every wallet opens with
/// the same key.
///
/// The person types the password once per launch: the key stays in memory
/// until the app quits or [forget] is called. Until then [open] throws
/// [WalletPasswordNeeded].
class WalletPasswordSeal implements RecoveryPhraseSeal {
  WalletPasswordSeal({DeriveWalletKey derive = deriveWalletKey}) : _derive = derive;

  final DeriveWalletKey _derive;

  /// What a sealed phrase starts with: this format, version 1.
  static const _prefix = 'qwp1:';

  static const _saltLength = 16;
  static const _nonceLength = 12;
  static const _macLength = 16;

  static final _cipher = AesGcm.with256bits();

  /// The install's salt and the key the password gave, once chosen or
  /// unlocked in this run.
  ({List<int> salt, SecretKey key})? _unlocked;

  /// The sealed phrase the last [open] could not open for want of the
  /// password: what [unlock] tries a password on.
  String? _waiting;

  /// Sets [password] as the wallet password, with a new salt. For a computer
  /// with no wallet yet: a phrase sealed before cannot be opened after. An
  /// empty password is refused.
  Future<void> choose(String password) async {
    _unlocked = await _newKey(password);
    _waiting = null;
  }

  /// Changes the wallet password from [current] to [next], which gets a new
  /// salt: [reseal] is handed what seals a phrase under [next], and writes
  /// every stored phrase again with it. Until it returns the old key stays
  /// in use; if it fails, the old one is kept and its error goes on. False,
  /// with nothing re-sealed, when [current] is not the wallet password. An
  /// empty [next] is refused; [next] may be [current]. Fails while locked.
  Future<bool> change(String current, String next, ResealPhrases reseal) async {
    if (next.isEmpty) throw ArgumentError.value(next, 'next', 'The wallet password cannot be empty');
    if (!await verify(current)) return false;
    final changed = await _newKey(next);
    await reseal((phrase) => _sealWith(changed, phrase));
    _unlocked = changed;
    return true;
  }

  /// A new salt, and the key [password] gives with it. An empty password is
  /// refused.
  Future<({List<int> salt, SecretKey key})> _newKey(String password) async {
    if (password.isEmpty) throw ArgumentError.value(password, 'password', 'The wallet password cannot be empty');
    final random = Random.secure();
    final salt = List<int>.generate(_saltLength, (_) => random.nextInt(256));
    return (salt: salt, key: SecretKey(await _derive(password, salt)));
  }

  /// Whether [password] opens the sealed phrase the last [open] could not:
  /// if so, every phrase opens from now on. Fails when no phrase is waiting.
  Future<bool> unlock(String password) async {
    final waiting = _waiting;
    if (waiting == null) throw StateError('No sealed recovery phrase is waiting for the wallet password.');
    final (:salt, :box) = _parse(waiting);
    final key = SecretKey(await _derive(password, salt));
    try {
      await _cipher.decrypt(box, secretKey: key);
    } on SecretBoxAuthenticationError {
      return false;
    }
    _unlocked = (salt: salt, key: key);
    _waiting = null;
    return true;
  }

  /// Whether [password] is the wallet password. Fails while locked.
  Future<bool> verify(String password) async {
    final unlocked = _unlocked;
    if (unlocked == null) throw StateError('The wallet password has not been typed in this run.');
    final typed = await _derive(password, unlocked.salt);
    return _sameBytes(typed, await unlocked.key.extractBytes());
  }

  @override
  Future<String> seal(String phrase) async {
    final unlocked = _unlocked;
    if (unlocked == null) throw StateError('No wallet password has been chosen or typed in this run.');
    return _sealWith(unlocked, phrase);
  }

  static Future<String> _sealWith(({List<int> salt, SecretKey key}) unlocked, String phrase) async {
    final box = await _cipher.encrypt(utf8.encode(phrase), secretKey: unlocked.key);
    return '$_prefix${base64.encode([...unlocked.salt, ...box.concatenation()])}';
  }

  @override
  Future<String> open(String sealed) async {
    final (salt: _, :box) = _parse(sealed);
    final unlocked = _unlocked;
    if (unlocked == null) {
      _waiting = sealed;
      throw const WalletPasswordNeeded();
    }
    try {
      return utf8.decode(await _cipher.decrypt(box, secretKey: unlocked.key));
    } on SecretBoxAuthenticationError {
      throw const SealedPhraseUnreadable('it does not match its seal');
    } on FormatException {
      throw const SealedPhraseUnreadable('it is not text');
    }
  }

  @override
  Future<void> forget() async {
    _unlocked = null;
    _waiting = null;
  }

  static ({List<int> salt, SecretBox box}) _parse(String sealed) {
    if (!sealed.startsWith(_prefix)) throw const SealedPhraseUnreadable('it is not sealed');
    final List<int> bytes;
    try {
      bytes = base64.decode(sealed.substring(_prefix.length));
    } on FormatException {
      throw const SealedPhraseUnreadable('its seal is damaged');
    }
    if (bytes.length < _saltLength + _nonceLength + _macLength) {
      throw const SealedPhraseUnreadable('its seal is cut short');
    }
    return (
      salt: bytes.sublist(0, _saltLength),
      box: SecretBox.fromConcatenation(bytes.sublist(_saltLength), nonceLength: _nonceLength, macLength: _macLength),
    );
  }

  /// Whether [a] and [b] hold the same bytes, in a time that does not tell
  /// where they first differ.
  static bool _sameBytes(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a[i] ^ b[i];
    }
    return difference == 0;
  }
}
