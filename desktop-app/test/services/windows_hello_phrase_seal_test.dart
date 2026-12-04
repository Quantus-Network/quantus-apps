import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/sealed_phrase_unreadable.dart';
import 'package:quantus_desktop_wallet/services/wallet_password_seal.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';
import 'package:quantus_desktop_wallet/services/windows_hello_phrase_seal.dart';

import 'fake_windows_hello.dart';

const _phrase = 'abandon ability able about above absent absorb abstract absurd abuse access accident';

Matcher _failsWith(WindowsHelloFailure failure) =>
    throwsA(isA<WindowsHelloException>().having((e) => e.failure, 'failure', failure));

void main() {
  late FakeWindowsHello hello;
  late WindowsHelloPhraseSeal seal;

  setUp(() {
    hello = FakeWindowsHello();
    seal = WindowsHelloPhraseSeal(hello);
  });

  test('sealing then opening gives the phrase back, and the sealed text holds no word of it', () async {
    final sealed = await seal.seal(_phrase);

    for (final word in _phrase.split(' ')) {
      expect(sealed, isNot(contains(word)));
    }
    expect(await seal.open(sealed), _phrase);
    expect(await WindowsHelloPhraseSeal(hello).open(sealed), _phrase, reason: 'the app started next opens it too');
  });

  test('the sealed form starts with qhs1:, and sealing the same phrase twice gives different text', () async {
    final first = await seal.seal(_phrase);
    final second = await seal.seal(_phrase);

    expect(first, startsWith('qhs1:'));
    expect(second, startsWith('qhs1:'));
    expect(second, isNot(first));
  });

  test('the first seal creates the Windows Hello key; later seals and opens reuse it', () async {
    final sealed = await seal.seal(_phrase);
    expect(hello.keys.keys, [WindowsHelloPhraseSeal.keyName]);
    expect(hello.creates, 1);

    final nextLaunch = WindowsHelloPhraseSeal(hello);
    await nextLaunch.open(sealed);
    await nextLaunch.seal('another phrase');

    expect(hello.creates, 1);
  });

  test('once unlocked, Windows Hello is not asked again in the same run', () async {
    final sealed = await seal.seal(_phrase);
    final signsToSeal = hello.signs;
    await seal.open(sealed);
    await seal.seal('another phrase');
    expect(hello.signs, signsToSeal);

    final nextLaunch = WindowsHelloPhraseSeal(hello);
    hello.signGate = Completer();
    final both = Future.wait([nextLaunch.open(sealed), nextLaunch.open(sealed)]);
    await pumpEventQueue();
    hello.signGate!.complete();

    expect(await both, [_phrase, _phrase]);
    expect(hello.signs, signsToSeal + 1, reason: 'two opens at once share one prompt');
  });

  test('a cancelled prompt fails as cancelled, and the next attempt asks again', () async {
    final sealed = await seal.seal(_phrase);
    final nextLaunch = WindowsHelloPhraseSeal(hello);
    hello.promptAnswer = WindowsHelloFailure.cancelled;

    await expectLater(nextLaunch.open(sealed), _failsWith(WindowsHelloFailure.cancelled));
    final signsSoFar = hello.signs;

    hello.promptAnswer = null;
    expect(await nextLaunch.open(sealed), _phrase);
    expect(hello.signs, signsSoFar + 1);
  });

  test('a missing key fails as key gone', () async {
    final sealed = await seal.seal(_phrase);
    hello.keys.clear();

    await expectLater(WindowsHelloPhraseSeal(hello).open(sealed), _failsWith(WindowsHelloFailure.keyGone));
    expect(hello.creates, 1, reason: 'opening never makes a new key');
  });

  test('a stored value not in sealed form fails, and is never returned as a phrase', () async {
    await expectLater(seal.open(_phrase), throwsA(isA<SealedPhraseUnreadable>()));
    await expectLater(seal.open('qhs1:not base64!'), throwsA(isA<SealedPhraseUnreadable>()));
    await expectLater(seal.open('qhs1:AAAA'), throwsA(isA<SealedPhraseUnreadable>()));
  });

  test('a sealed value with one byte changed fails, and no phrase comes out', () async {
    final sealed = await seal.seal(_phrase);
    final bytes = base64Decode(sealed.substring('qhs1:'.length));

    for (final at in [0, 12, bytes.length ~/ 2, bytes.length - 1]) {
      final changed = Uint8List.fromList(bytes)..[at] ^= 0x01;
      await expectLater(
        seal.open('qhs1:${base64Encode(changed)}'),
        throwsA(isA<SealedPhraseUnreadable>()),
        reason: 'byte $at',
      );
    }
  });

  test('forgetting deletes the key and the unlock: the next open asks again', () async {
    final sealed = await seal.seal(_phrase);

    await seal.forget();

    expect(hello.keys, isEmpty);
    await expectLater(seal.open(sealed), _failsWith(WindowsHelloFailure.keyGone));
    await WindowsHelloPhraseSeal(hello).forget();
    expect(hello.deletes, 2, reason: 'forgetting when no key exists succeeds');
  });

  test('a fixed signature always gives the same encryption key', () async {
    final signature = Uint8List.fromList([for (var i = 0; i < 256; i++) i]);

    final key = await WindowsHelloPhraseSeal.keyFromSignature(signature);

    expect(
      hex(await key.extractBytes()),
      // HKDF-SHA256 (RFC 5869) of the bytes 0..255, worked out apart from
      // this code; see the test's note on how.
      _expectedKeyOfBytes0To255,
    );
  });

  test('Windows gets the Windows Hello seal, Linux the wallet password, macOS none', () {
    final walletPassword = WalletPasswordSeal();

    expect(phraseSealFor(TargetPlatform.windows, hello, walletPassword), isA<WindowsHelloPhraseSeal>());
    expect(phraseSealFor(TargetPlatform.linux, hello, walletPassword), same(walletPassword));
    expect(phraseSealFor(TargetPlatform.macOS, hello, walletPassword), isNull);
  });
}

String hex(List<int> bytes) => [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();

// Worked out with Python's standard library, not with this code:
//   import hmac, hashlib
//   salt = b'Quantus Wallet recovery phrase seal'
//   prk = hmac.new(salt, bytes(range(256)), hashlib.sha256).digest()
//   hmac.new(prk, b'AES-256-GCM key, version 1' + b'\x01', hashlib.sha256).hexdigest()
const _expectedKeyOfBytes0To255 = 'ddfc3fd9aa5333e4f63adc793a4811a6346ee86ec07bb921ab92ad84cab360de';
