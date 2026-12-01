// Runs release/manage_release_key.sh against a throwaway keyring with the
// real gpg:
//
//   flutter test tool/manage_release_key_test.dart
//
// It needs gpg. CI runs it on its Linux runner
// (.github/workflows/desktop_linux_build.yml).
//
// The script runs from a throwaway copy of release/, with GNUPGHOME set to a
// throwaway keyring, QUANTUS_RELEASE_KEY_PASSPHRASE answering gpg instead of
// its prompt, and `gh` a stand-in on PATH that keeps each call's arguments and
// what was piped into it.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'gpg_support.dart';

const _gh = r'''#!/bin/sh
n=$(ls "$LOG" | grep -c '^gh-call-.*\.args$')
echo "$*" > "$LOG/gh-call-$n.args"
cat > "$LOG/gh-call-$n.stdin"
''';

/// The key's owner: a keyring, a copy of release/, and the script run there.
class _Owner {
  _Owner() {
    keyring = GpgHome();
    release = tempDir('release_dir_');
    log = tempDir('log_');
    tmp = tempDir('tmp_');
    for (final script in ['manage_release_key.sh', 'sign_desktop_release.sh']) {
      File('release/$script').copySync('${release.path}/$script');
      Process.runSync('chmod', ['+x', '${release.path}/$script']);
    }
    final bin = tempDir('bin_');
    File('${bin.path}/gh').writeAsStringSync(_gh);
    Process.runSync('chmod', ['+x', '${bin.path}/gh']);
    path = '${bin.path}:${Platform.environment['PATH']}';
  }

  late final GpgHome keyring;
  late final Directory release;
  late final Directory log;
  late final Directory tmp;
  late final String path;

  String get publicKey => '${release.path}/quantus-desktop-release-key.asc';

  ProcessResult run(List<String> args) => Process.runSync(
    '${release.path}/manage_release_key.sh',
    args,
    environment: {
      'GNUPGHOME': keyring.path,
      'QUANTUS_RELEASE_KEY_PASSPHRASE': testPassphrase,
      'PATH': path,
      'LOG': log.path,
      'TMPDIR': tmp.path,
    },
  );

  ProcessResult ok(List<String> args) {
    final result = run(args);
    expect(result.exitCode, 0, reason: '${args.join(' ')}:\n${result.stdout}\n${result.stderr}');
    return result;
  }

  /// Makes the key with `create`, its backup in a throwaway folder.
  Directory create() {
    final backup = tempDir('backup_');
    ok(['create', '--backup', backup.path]);
    return backup;
  }

  /// Adds a signing subkey with `rotate`, the new backup in a throwaway folder.
  Directory rotate() {
    final backup = tempDir('backup_');
    ok(['rotate', '--backup', backup.path]);
    return backup;
  }

  /// Removes every secret key from the keyring, as the README asks once the
  /// backup is safe, leaving the public key.
  void deleteSecrets() {
    keyring.gpg(['--yes', '--delete-secret-keys', keyring.keys().primary]);
    expect(keyring.gpg(['--with-colons', '--list-secret-keys']).trim(), isEmpty);
  }

  List<({String args, String stdin})> get ghCalls {
    final calls = log.listSync().map((e) => e.path).where((p) => p.endsWith('.args')).toList()..sort();
    return [
      for (final call in calls)
        (
          args: File(call).readAsStringSync().trim(),
          stdin: File(call.replaceFirst(RegExp(r'\.args$'), '.stdin')).readAsStringSync(),
        ),
    ];
  }
}

int _now() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// That [expires] is [years] years from [from], as gpg counts them.
void _expectYearsAfter(int? expires, int from, int years) {
  expect(expires, isNotNull);
  expect(expires! - from, inInclusiveRange(years * 365 * day - day, years * 366 * day + day));
}

void main() {
  group('create', () {
    test('makes a certify-only main key for 5 years and a signing subkey for 2 years', () {
      final owner = _Owner();
      final before = _now();

      owner.create();

      final key = owner.keyring.keys();
      expect(key.userIds, [releaseKeyName]);
      expect(key.capabilities.replaceAll(RegExp('[A-Z]'), ''), 'c', reason: 'the main key only certifies');
      expect(key.algorithm, 22, reason: 'EdDSA (ed25519)');
      _expectYearsAfter(key.expires, before, 5);
      expect(key.subkeys, hasLength(1));
      expect(key.subkeys.single.capabilities, 's');
      _expectYearsAfter(key.subkeys.single.expires, before, 2);
    });

    test('writes the public key to the repository and the secret key and revocation to the backup', () {
      final owner = _Owner();

      final backup = owner.create();

      final primary = owner.keyring.keys().primary;
      final public = File(owner.publicKey).readAsStringSync();
      expect(public, startsWith('-----BEGIN PGP PUBLIC KEY BLOCK-----'));
      expect(public, isNot(contains('PRIVATE KEY BLOCK')));
      expect(keyFile(owner.publicKey).primary, primary);
      expect(
        File('${backup.path}/quantus-release-key-SECRET.asc').readAsStringSync(),
        startsWith('-----BEGIN PGP PRIVATE KEY BLOCK-----'),
      );
      expect(
        File('${backup.path}/quantus-release-key-REVOKE.rev').readAsStringSync(),
        contains(':-----BEGIN PGP PUBLIC KEY BLOCK-----'),
      );
    });

    test('refuses when the release key already exists, or without a backup folder', () {
      final owner = _Owner();
      owner.create();
      final primary = owner.keyring.keys().primary;

      final again = owner.run(['create', '--backup', tempDir('backup_').path]);
      final noBackup = _Owner().run(['create']);

      expect(again.exitCode, isNot(0));
      expect(again.stderr, contains(primary));
      expect(owner.keyring.keys().subkeys, hasLength(1));
      expect(noBackup.exitCode, isNot(0));
      expect(noBackup.stderr, contains('--backup'));
    });
  });

  test('status lists the keys and says whether the repository\'s public key is up to date', () {
    final owner = _Owner();
    owner.create();
    final key = owner.keyring.keys();

    final upToDate = owner.ok(['status']).stdout as String;
    File(owner.publicKey).writeAsStringSync('stale');
    final stale = owner.ok(['status']).stdout as String;

    expect(upToDate, contains(key.primary));
    expect(upToDate, contains(key.subkeys.single.fingerprint));
    expect(upToDate, contains('up to date'));
    expect(stale, contains('OUT OF DATE'));
  });

  test('extend moves the signing subkey\'s expiry to 2 years from today, in the repository too', () {
    final owner = _Owner();
    owner.create();
    final key = owner.keyring.keys();
    owner.keyring.gpg(['--quick-set-expire', key.primary, '30d', key.subkeys.single.fingerprint]);
    final before = _now();

    owner.ok(['extend']);

    _expectYearsAfter(owner.keyring.keys().subkeys.single.expires, before, 2);
    _expectYearsAfter(keyFile(owner.publicKey).subkeys.single.expires, before, 2);
  });

  test('rotate adds a signing subkey for 2 years and keeps the old one, in the repository too', () {
    final owner = _Owner();
    owner.create();
    final old = owner.keyring.keys().subkeys.single.fingerprint;

    owner.rotate();

    final subkeys = owner.keyring.keys().subkeys;
    expect(subkeys, hasLength(2));
    expect(subkeys.first.fingerprint, old);
    expect(subkeys.map((s) => s.capabilities), ['s', 's']);
    expect(subkeys.map((s) => s.revoked), [false, false]);
    expect(keyFile(owner.publicKey).subkeys.map((s) => s.fingerprint), subkeys.map((s) => s.fingerprint));
  });

  // The new subkey's secret exists only on this Mac until it is backed up: a
  // backup made before rotate cannot give it to CI later.
  group('rotate\'s backup', () {
    test('holds the main key and every subkey with their secrets', () {
      final owner = _Owner();
      owner.create();

      final backup = owner.rotate();

      final restored = GpgHome();
      restored.gpg(['--import', '${backup.path}/quantus-release-key-SECRET.asc']);
      final secret = restored.keys(secret: true);
      expect(secret.primary, owner.keyring.keys().primary);
      expect(secret.secretToken, isNot('#'));
      expect(secret.subkeys.map((s) => s.fingerprint), owner.keyring.keys().subkeys.map((s) => s.fingerprint));
      expect(secret.subkeys.map((s) => s.secretToken), everyElement(isNot('#')));
    });

    test('is required: rotate without --backup adds no subkey', () {
      final owner = _Owner();
      owner.create();

      final result = owner.run(['rotate']);

      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('--backup'));
      expect(owner.keyring.keys().subkeys, hasLength(1));
    });
  });

  // The README's routine: secrets are deleted from the Mac once backed up, and
  // a backup is imported to work on the key later.
  group('restored from a backup', () {
    test('made before the newest subkey, extend and ci-secret refuse and CI keeps its secret', () {
      final owner = _Owner();
      final before = owner.create();
      owner.rotate();
      final newest = owner.keyring.keys().subkeys.last.fingerprint;
      owner.deleteSecrets();
      owner.keyring.gpg(['--import', '${before.path}/quantus-release-key-SECRET.asc']);
      final expiry = owner.keyring.keys().subkeys.last.expires;

      final extend = owner.run(['extend']);
      final ciSecret = owner.run(['ci-secret']);

      expect(extend.exitCode, isNot(0));
      expect(extend.stderr, contains(newest));
      expect(owner.keyring.keys().subkeys.last.expires, expiry);
      expect(ciSecret.exitCode, isNot(0));
      expect(ciSecret.stderr, contains(newest));
      expect(ciSecret.stderr, contains('backup'));
      expect(owner.ghCalls, isEmpty);
      expect(owner.tmp.listSync(), isEmpty);
    });

    test('made by the rotate that made the newest subkey, extend and ci-secret work', () {
      final owner = _Owner();
      owner.create();
      final after = owner.rotate();
      final newest = owner.keyring.keys().subkeys.last.fingerprint;
      owner.deleteSecrets();
      owner.keyring.gpg(['--import', '${after.path}/quantus-release-key-SECRET.asc']);

      owner.ok(['extend']);
      owner.ok(['ci-secret']);

      final ci = GpgHome();
      ci.gpg(['--import', (File('${ci.path}/secret.asc')..writeAsStringSync(owner.ghCalls.first.stdin)).path]);
      final withSecret = ci.keys(secret: true).subkeys.where((s) => s.secretToken != '#');
      expect(withSecret.map((s) => s.fingerprint), [newest]);
      expect(owner.tmp.listSync(), isEmpty);
    });
  });

  group('revoke-subkey', () {
    test('revokes the subkey in the keyring and the repository', () {
      final owner = _Owner();
      owner.create();
      owner.rotate();
      final first = owner.keyring.keys().subkeys.first.fingerprint;

      owner.ok(['revoke-subkey', first]);

      expect(owner.keyring.keys().subkeys.map((s) => s.revoked), [true, false]);
      expect(keyFile(owner.publicKey).subkeys.map((s) => s.revoked), [true, false]);
    });

    test('refuses the main key and a fingerprint that is not a subkey', () {
      final owner = _Owner();
      owner.create();
      final primary = owner.keyring.keys().primary;

      final main = owner.run(['revoke-subkey', primary]);
      final unknown = owner.run(['revoke-subkey', '0000000000000000000000000000000000000000']);

      expect(main.exitCode, isNot(0));
      expect(main.stderr, contains('revoke-key'));
      expect(unknown.exitCode, isNot(0));
      expect(unknown.stderr, contains('0000000000000000000000000000000000000000'));
      expect(owner.keyring.keys().revoked, isFalse);
      expect(owner.keyring.keys().subkeys.single.revoked, isFalse);
    });
  });

  test('revoke-key revokes the whole key from the backup\'s revocation certificate, guard and all', () {
    final owner = _Owner();
    final backup = owner.create();

    owner.ok(['revoke-key', '${backup.path}/quantus-release-key-REVOKE.rev']);

    expect(owner.keyring.keys().revoked, isTrue);
    expect(keyFile(owner.publicKey).revoked, isTrue);
  });

  group('ci-secret', () {
    test('gives CI only the newest signing subkey, then its passphrase, and leaves no file behind', () {
      final owner = _Owner();
      owner.create();
      owner.rotate();
      final key = owner.keyring.keys();

      owner.ok(['ci-secret']);

      final calls = owner.ghCalls;
      expect(calls.map((c) => c.args), [
        'secret set DESKTOP_RELEASE_GPG_KEY --repo Quantus-Network/quantus-apps',
        'secret set DESKTOP_RELEASE_GPG_PASSPHRASE --repo Quantus-Network/quantus-apps',
      ]);
      final ci = GpgHome();
      ci.gpg(['--import', (File('${ci.path}/secret.asc')..writeAsStringSync(calls.first.stdin)).path]);
      final secret = ci.keys(secret: true);
      expect(secret.primary, key.primary);
      expect(secret.secretToken, '#', reason: 'the main key\'s secret is not there');
      final withSecret = secret.subkeys.where((s) => s.secretToken != '#');
      expect(withSecret.map((s) => s.fingerprint), [key.subkeys.last.fingerprint]);
      expect(owner.tmp.listSync(), isEmpty);
    });

    test('sends nothing when no signing subkey is valid', () {
      final owner = _Owner();
      owner.create();
      owner.ok(['revoke-subkey', owner.keyring.keys().subkeys.single.fingerprint]);

      final result = owner.run(['ci-secret']);

      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('rotate'));
      expect(owner.ghCalls, isEmpty);
      expect(owner.tmp.listSync(), isEmpty);
    });
  });

  test('after rotate and ci-secret, sign_desktop_release.sh signs with the new subkey', () {
    final owner = _Owner();
    owner.create();
    owner.rotate();
    owner.ok(['ci-secret']);
    final key = owner.keyring.keys();
    final folder = tempDir('release_files_');
    File('${folder.path}/quantus-wallet_0.1.0+2_amd64.deb').writeAsStringSync('a deb');

    final result = Process.runSync(
      '${owner.release.path}/sign_desktop_release.sh',
      [folder.path],
      environment: {
        'DESKTOP_RELEASE_GPG_KEY': owner.ghCalls.first.stdin,
        'DESKTOP_RELEASE_GPG_PASSPHRASE': testPassphrase,
        'PATH': owner.path,
      },
    );

    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    final verifier = GpgHome();
    verifier.gpg(['--import', owner.publicKey]);
    final status = verifier.gpg([
      '--status-fd',
      '1',
      '--verify',
      '${folder.path}/SHA256SUMS.asc',
      '${folder.path}/SHA256SUMS',
    ]);
    expect(status, contains('VALIDSIG ${key.subkeys.last.fingerprint} '));
  });
}
