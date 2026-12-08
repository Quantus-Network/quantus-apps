import 'dart:convert';
import 'dart:isolate';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/sealed_phrase_unreadable.dart';
import 'package:quantus_desktop_wallet/services/wallet_password_seal.dart';

const _phrase = 'abandon ability able about above absent absorb abstract absurd abuse access accident';

/// Stands in for Argon2id, which takes a second per call in a test: as
/// deterministic, and counts its calls.
class _FakeDerive {
  int calls = 0;

  Future<List<int>> call(String password, List<int> salt) async {
    calls++;
    return (await Sha256().hash([...utf8.encode(password), ...salt])).bytes;
  }
}

/// The salt of [sealed]: the 16 bytes after its prefix.
List<int> _saltOf(String sealed) => base64.decode(sealed.substring('qwp1:'.length)).sublist(0, 16);

void main() {
  late _FakeDerive derive;
  late WalletPasswordSeal seal;

  setUp(() {
    derive = _FakeDerive();
    seal = WalletPasswordSeal(derive: derive.call);
  });

  /// A seal as the app has it at its next start: nothing in memory.
  WalletPasswordSeal nextLaunch() => WalletPasswordSeal(derive: derive.call);

  Matcher unreadable(String reason) => throwsA(isA<SealedPhraseUnreadable>().having((e) => e.reason, 'reason', reason));

  group('sealing and opening', () {
    test('a chosen password seals the phrase; opening gives it back; the sealed text starts with qwp1: '
        'and holds no word of the phrase', () async {
      await seal.choose('correct horse');
      final sealed = await seal.seal(_phrase);

      expect(sealed, startsWith('qwp1:'));
      for (final word in _phrase.split(' ')) {
        expect(sealed, isNot(contains(word)));
      }
      expect(await seal.open(sealed), _phrase);
    });

    test('sealing the same phrase twice gives different text, and both open', () async {
      await seal.choose('correct horse');
      final first = await seal.seal(_phrase);
      final second = await seal.seal(_phrase);

      expect(second, isNot(first));
      expect(await seal.open(first), _phrase);
      expect(await seal.open(second), _phrase);
    });

    test('an empty password is refused, and nothing is kept to seal with', () async {
      await expectLater(seal.choose(''), throwsArgumentError);

      await expectLater(seal.seal(_phrase), throwsStateError);
      expect(derive.calls, 0);
    });

    test('sealing before a password was chosen or unlocked fails: a phrase is never stored as it is', () async {
      await expectLater(seal.seal(_phrase), throwsStateError);
    });
  });

  group('locked at start', () {
    late String sealed;

    setUp(() async {
      await seal.choose('correct horse');
      sealed = await seal.seal(_phrase);
      derive.calls = 0;
    });

    test('opening a phrase before the password was typed asks for it, without deriving a key', () async {
      await expectLater(nextLaunch().open(sealed), throwsA(isA<WalletPasswordNeeded>()));
      expect(derive.calls, 0);
    });

    test('the right password unlocks, with the salt stored in the phrase; the key is derived once '
        'for every open and seal after', () async {
      final launch = nextLaunch();
      await expectLater(launch.open(sealed), throwsA(isA<WalletPasswordNeeded>()));

      expect(await launch.unlock('correct horse'), isTrue);
      expect(await launch.open(sealed), _phrase);
      expect(await launch.open(await launch.seal('another phrase')), 'another phrase');
      expect(derive.calls, 1);
    });

    test('a wrong password does not unlock: the phrase stays sealed', () async {
      final launch = nextLaunch();
      await expectLater(launch.open(sealed), throwsA(isA<WalletPasswordNeeded>()));

      expect(await launch.unlock('wrong horse'), isFalse);
      await expectLater(launch.open(sealed), throwsA(isA<WalletPasswordNeeded>()));
      expect(await launch.unlock('correct horse'), isTrue, reason: 'it can be tried again');
    });

    test('unlocking with no sealed phrase waiting to be opened fails', () async {
      await expectLater(nextLaunch().unlock('correct horse'), throwsStateError);
    });

    test('another wallet added later is sealed with the same salt and key, without asking again', () async {
      final launch = nextLaunch();
      await expectLater(launch.open(sealed), throwsA(isA<WalletPasswordNeeded>()));
      await launch.unlock('correct horse');

      final second = await launch.seal('another phrase');

      expect(_saltOf(second), _saltOf(sealed));
      expect(derive.calls, 1);
      final third = nextLaunch();
      await expectLater(third.open(second), throwsA(isA<WalletPasswordNeeded>()));
      expect(await third.unlock('correct horse'), isTrue);
      expect(await third.open(second), 'another phrase');
    });
  });

  group('verifying for an approval', () {
    test('only the wallet password passes', () async {
      await seal.choose('correct horse');

      expect(await seal.verify('correct horse'), isTrue);
      expect(await seal.verify('wrong horse'), isFalse);
      expect(await seal.verify(''), isFalse);
    });

    test('verifying while locked fails', () async {
      await expectLater(seal.verify('correct horse'), throwsStateError);
    });
  });

  group('changing the password', () {
    late String sealed;

    /// How many times the re-sealing step ran.
    var reseals = 0;

    /// A re-sealing step that opens [sealed] with the key in use and seals
    /// it again with what it is handed; its result goes to [onResealed].
    ResealPhrases resealing(void Function(String resealed) onResealed) => (sealAgain) async {
      reseals++;
      onResealed(await sealAgain(await seal.open(sealed)));
    };

    setUp(() async {
      reseals = 0;
      await seal.choose('correct horse');
      sealed = await seal.seal(_phrase);
    });

    test('the right current password re-seals the phrase under the new one, with a new salt: at the next start '
        'the new password opens it and the old does not', () async {
      late String resealed;

      expect(await seal.change('correct horse', 'battery staple', resealing((r) => resealed = r)), isTrue);

      expect(resealed, startsWith('qwp1:'));
      expect(_saltOf(resealed), isNot(_saltOf(sealed)));
      final launch = nextLaunch();
      await expectLater(launch.open(resealed), throwsA(isA<WalletPasswordNeeded>()));
      expect(await launch.unlock('correct horse'), isFalse);
      expect(await launch.unlock('battery staple'), isTrue);
      expect(await launch.open(resealed), _phrase);
    });

    test('after a change only the new password passes, and a phrase sealed after opens with it', () async {
      await seal.change('correct horse', 'battery staple', resealing((_) {}));

      expect(await seal.verify('battery staple'), isTrue);
      expect(await seal.verify('correct horse'), isFalse);
      final later = await seal.seal('another phrase');
      final launch = nextLaunch();
      await expectLater(launch.open(later), throwsA(isA<WalletPasswordNeeded>()));
      expect(await launch.unlock('battery staple'), isTrue);
      expect(await launch.open(later), 'another phrase');
    });

    test('the same password again is taken, and re-seals with a new salt', () async {
      late String resealed;

      expect(await seal.change('correct horse', 'correct horse', resealing((r) => resealed = r)), isTrue);

      expect(_saltOf(resealed), isNot(_saltOf(sealed)));
      expect(await seal.verify('correct horse'), isTrue);
      final launch = nextLaunch();
      await expectLater(launch.open(resealed), throwsA(isA<WalletPasswordNeeded>()));
      expect(await launch.unlock('correct horse'), isTrue);
    });

    test('while re-sealing the old key is still in use: the new one only once every phrase is written', () async {
      final duringReseal = <Object>[];

      await seal.change('correct horse', 'battery staple', (sealAgain) async {
        duringReseal
          ..add(await seal.open(sealed))
          ..add(await seal.verify('correct horse'));
      });

      expect(duringReseal, [_phrase, true]);
      expect(await seal.verify('battery staple'), isTrue);
    });

    test(
      'a wrong current password changes nothing: false, nothing re-sealed, and the old password still works',
      () async {
        expect(await seal.change('wrong horse', 'battery staple', resealing((_) {})), isFalse);

        expect(reseals, 0);
        expect(await seal.verify('correct horse'), isTrue);
        expect(await seal.open(sealed), _phrase);
      },
    );

    test('an empty new password is refused before anything is re-sealed', () async {
      await expectLater(seal.change('correct horse', '', resealing((_) {})), throwsArgumentError);

      expect(reseals, 0);
      expect(await seal.verify('correct horse'), isTrue);
    });

    test('a re-seal that fails keeps the old password, and its error reaches the caller', () async {
      final failure = StateError('the keyring refused the write');

      await expectLater(
        seal.change('correct horse', 'battery staple', (sealAgain) async {
          await sealAgain(_phrase);
          throw failure;
        }),
        throwsA(same(failure)),
      );

      expect(await seal.verify('correct horse'), isTrue);
      expect(await seal.verify('battery staple'), isFalse);
      expect(await seal.open(sealed), _phrase);
    });

    test('changing before the password was typed in this run fails, and re-seals nothing', () async {
      await expectLater(nextLaunch().change('correct horse', 'battery staple', resealing((_) {})), throwsStateError);

      expect(reseals, 0);
    });
  });

  test('forgetting locks it again: the phrase cannot be opened, nor a password verified', () async {
    await seal.choose('correct horse');
    final sealed = await seal.seal(_phrase);

    await seal.forget();

    await expectLater(seal.open(sealed), throwsA(isA<WalletPasswordNeeded>()));
    await expectLater(seal.verify('correct horse'), throwsStateError);
    await expectLater(seal.seal(_phrase), throwsStateError);
  });

  group('a stored value it did not seal, or one changed since', () {
    late String sealed;

    setUp(() async {
      await seal.choose('correct horse');
      sealed = await seal.seal(_phrase);
    });

    test('without the prefix', () async {
      await expectLater(seal.open(_phrase), unreadable('it is not sealed'));
      await expectLater(seal.open('qhs1:${sealed.substring(5)}'), unreadable('it is not sealed'));
    });

    test('with damaged base64', () async {
      await expectLater(seal.open('qwp1:not base64!'), unreadable('its seal is damaged'));
    });

    test('cut short', () async {
      final bytes = base64.decode(sealed.substring(5));
      await expectLater(
        seal.open('qwp1:${base64.encode(bytes.sublist(0, 16 + 12 + 15))}'),
        unreadable('its seal is cut short'),
      );
    });

    test('with one byte changed', () async {
      final bytes = base64.decode(sealed.substring(5));
      bytes[bytes.length - 20] ^= 1;
      await expectLater(seal.open('qwp1:${base64.encode(bytes)}'), unreadable('it does not match its seal'));
    });

    test('damaged while locked: refused before the password is asked for', () async {
      await expectLater(nextLaunch().open('qwp1:not base64!'), unreadable('its seal is damaged'));
    });
  });

  group('the key from the password', () {
    final salt = List<int>.generate(16, (i) => i);

    test('is Argon2id with 64 MiB, 3 passes, one lane and 32 bytes, over the password as UTF-8', () async {
      final expected = await Argon2id(
        memory: 65536,
        iterations: 3,
        parallelism: 1,
        hashLength: 32,
      ).deriveKey(secretKey: SecretKey(utf8.encode('pässword')), nonce: salt);

      expect(await deriveWalletKey('pässword', salt), await expected.extractBytes());
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('is derived off the isolate that draws the window', () async {
      final ranIn = await deriveWalletKey(
        'password',
        salt,
        compute: (_, _) async => utf8.encode(Isolate.current.debugName ?? ''),
      );

      expect(utf8.decode(ranIn), deriveWalletKeyIsolateName);
      expect(Isolate.current.debugName, isNot(deriveWalletKeyIsolateName));
    });
  });
}
