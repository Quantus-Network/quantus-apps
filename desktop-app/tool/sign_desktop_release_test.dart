// Runs release/sign_desktop_release.sh with throwaway keys and the real gpg:
//
//   flutter test tool/sign_desktop_release_test.dart
//
// It needs gpg and sha256sum. CI runs it on its Linux runner
// (.github/workflows/desktop_linux_build.yml).
//
// The script runs from a throwaway copy of release/ whose public key is a key
// made for the test, so the real release key is never needed.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

import 'gpg_support.dart';

const _releaseFiles = {
  'Quantus-Wallet-0.1.0.dmg': 'a disk image',
  'Quantus-Wallet-Setup-0.1.0.exe': 'an installer',
  'quantus-wallet-0.1.0-2.x86_64.rpm': 'an rpm',
  'quantus-wallet_0.1.0+2_amd64.deb': 'a deb',
};

/// A folder holding a release's files.
Directory _releaseFolder() {
  final folder = tempDir('release_');
  _releaseFiles.forEach((name, content) => File('${folder.path}/$name').writeAsStringSync(content));
  return folder;
}

/// A throwaway copy of release/ whose committed key is [publicKey].
String _scriptWithKey(String publicKey) {
  final release = tempDir('release_script_');
  File('release/sign_desktop_release.sh').copySync('${release.path}/sign_desktop_release.sh');
  Process.runSync('chmod', ['+x', '${release.path}/sign_desktop_release.sh']);
  File('${release.path}/quantus-desktop-release-key.asc').writeAsStringSync(publicKey);
  return '${release.path}/sign_desktop_release.sh';
}

ProcessResult _sign(
  String script, {
  required String? folder,
  required String? key,
  required String? passphrase,
  String? callerGnupgHome,
}) {
  final environment = {...Platform.environment}
    ..remove('DESKTOP_RELEASE_GPG_KEY')
    ..remove('DESKTOP_RELEASE_GPG_PASSPHRASE');
  if (key != null) environment['DESKTOP_RELEASE_GPG_KEY'] = key;
  if (passphrase != null) environment['DESKTOP_RELEASE_GPG_PASSPHRASE'] = passphrase;
  if (callerGnupgHome != null) environment['GNUPGHOME'] = callerGnupgHome;
  return Process.runSync(script, [?folder], environment: environment, includeParentEnvironment: false);
}

List<String> _names(Directory folder) => folder.listSync().map((e) => e.uri.pathSegments.last).toList()..sort();

void main() {
  late GpgHome keyHome;
  late ({String primary, String subkey}) releaseKey;
  late String publicKey;
  late String signingSubkey;

  setUpAll(() {
    keyHome = GpgHome();
    releaseKey = keyHome.makeReleaseKey();
    publicKey = keyHome.exportPublic(releaseKey.primary);
    signingSubkey = keyHome.exportSigningSubkey(releaseKey.subkey);
  });

  group('a signed release', () {
    late Directory folder;
    late ProcessResult result;

    setUp(() {
      folder = _releaseFolder();
      result = _sign(_scriptWithKey(publicKey), folder: folder.path, key: signingSubkey, passphrase: testPassphrase);
      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    });

    test('has SHA256SUMS listing every file of the release by name, which sha256sum accepts', () {
      final expected = [
        for (final name in _releaseFiles.keys.toList()..sort())
          '${sha256.convert(File('${folder.path}/$name').readAsBytesSync())}  $name',
      ];

      expect(File('${folder.path}/SHA256SUMS').readAsLinesSync(), expected);
      final check = Process.runSync('sha256sum', ['-c', 'SHA256SUMS'], workingDirectory: folder.path);
      expect(check.exitCode, 0, reason: '${check.stdout}${check.stderr}');
      expect(_names(folder), [..._releaseFiles.keys, 'SHA256SUMS', 'SHA256SUMS.asc']..sort());
    });

    test('has SHA256SUMS.asc, a signature by the release key that its public key alone verifies', () {
      final verifier = GpgHome();
      final keyFile = File('${verifier.path}/release-key.asc')..writeAsStringSync(publicKey);
      verifier.gpg(['--import', keyFile.path]);

      final status = verifier.gpg([
        '--status-fd',
        '1',
        '--verify',
        '${folder.path}/SHA256SUMS.asc',
        '${folder.path}/SHA256SUMS',
      ]);

      expect(File('${folder.path}/SHA256SUMS.asc').readAsStringSync(), startsWith('-----BEGIN PGP SIGNATURE-----'));
      expect(status, contains('[GNUPG:] GOODSIG'));
      expect(status, matches(RegExp('VALIDSIG ${releaseKey.subkey} .* ${releaseKey.primary}\$', multiLine: true)));
    });
  });

  group('the script stops and writes nothing', () {
    void expectRefused(ProcessResult result, Directory? folder, String message) {
      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains(message));
      if (folder != null) expect(_names(folder), _releaseFiles.keys.toList()..sort());
    }

    test('when the signing key is not the committed release key\'s', () {
      final other = GpgHome();
      final otherKey = other.makeReleaseKey();
      final folder = _releaseFolder();

      final result = _sign(
        _scriptWithKey(publicKey),
        folder: folder.path,
        key: other.exportSigningSubkey(otherKey.subkey),
        passphrase: testPassphrase,
      );

      expectRefused(result, folder, releaseKey.primary);
    });

    test('when the passphrase is wrong', () {
      final folder = _releaseFolder();

      final result = _sign(
        _scriptWithKey(publicKey),
        folder: folder.path,
        key: signingSubkey,
        passphrase: 'not the passphrase',
      );

      expectRefused(result, folder, 'sign');
    });

    test('when the committed key has revoked the signing subkey', () {
      final revoking = GpgHome();
      revoking.gpg(['--import', (File('${revoking.path}/key.asc')..writeAsStringSync(publicKey)).path]);
      revoking.gpg([
        '--import',
        (File(
          '${revoking.path}/secret.asc',
        )..writeAsStringSync(keyHome.gpg(['--armor', '--export-secret-keys', releaseKey.primary]))).path,
      ]);
      revoking.revokeSubkey(releaseKey.primary, 1);
      final folder = _releaseFolder();

      final result = _sign(
        _scriptWithKey(revoking.exportPublic(releaseKey.primary)),
        folder: folder.path,
        key: signingSubkey,
        passphrase: testPassphrase,
      );

      expectRefused(result, folder, 'quantus-desktop-release-key.asc');
    });

    test('when the signing key or its passphrase is not set', () {
      final script = _scriptWithKey(publicKey);
      final folder = _releaseFolder();

      expectRefused(
        _sign(script, folder: folder.path, key: null, passphrase: testPassphrase),
        folder,
        'DESKTOP_RELEASE_GPG_KEY',
      );
      expectRefused(
        _sign(script, folder: folder.path, key: signingSubkey, passphrase: null),
        folder,
        'DESKTOP_RELEASE_GPG_PASSPHRASE',
      );
    });

    test('when the folder is not given, does not exist or is empty', () {
      final script = _scriptWithKey(publicKey);
      final empty = tempDir('empty_');

      expectRefused(_sign(script, folder: null, key: signingSubkey, passphrase: testPassphrase), null, 'Usage');
      expectRefused(
        _sign(script, folder: '${empty.path}/missing', key: signingSubkey, passphrase: testPassphrase),
        null,
        'No such folder',
      );
      final emptyResult = _sign(script, folder: empty.path, key: signingSubkey, passphrase: testPassphrase);
      expect(emptyResult.exitCode, isNot(0));
      expect(emptyResult.stderr, contains('no files'));
      expect(empty.listSync(), isEmpty);
    });

    test('when the folder already holds SHA256SUMS', () {
      final folder = _releaseFolder();
      File('${folder.path}/SHA256SUMS').writeAsStringSync('an old one');

      final result = _sign(
        _scriptWithKey(publicKey),
        folder: folder.path,
        key: signingSubkey,
        passphrase: testPassphrase,
      );

      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('SHA256SUMS'));
      expect(File('${folder.path}/SHA256SUMS').readAsStringSync(), 'an old one');
      expect(File('${folder.path}/SHA256SUMS.asc').existsSync(), isFalse);
    });
  });

  test('the keyring of whoever runs it is left alone', () {
    final caller = tempDir('caller_gnupg_');

    final result = _sign(
      _scriptWithKey(publicKey),
      folder: _releaseFolder().path,
      key: signingSubkey,
      passphrase: testPassphrase,
      callerGnupgHome: caller.path,
    );

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(caller.listSync(), isEmpty);
  });
}
