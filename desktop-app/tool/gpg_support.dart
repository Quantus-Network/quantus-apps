// What tool/sign_desktop_release_test.dart and
// tool/manage_release_key_test.dart share: throwaway GnuPG homes, release keys
// made in them, and gpg's machine-readable key listings.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const releaseKeyName = 'Quantus Labs Desktop Releases <security@quantus.com>';
const testPassphrase = 'test passphrase';

/// A throwaway directory removed after the test.
Directory tempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });
  return dir;
}

/// A throwaway GnuPG home. Its agent is stopped and the home removed after the
/// test.
class GpgHome {
  GpgHome() : path = Directory.systemTemp.createTempSync('gpg_').path {
    Process.runSync('chmod', ['700', path]);
    addTearDown(() {
      Process.runSync('gpgconf', ['--homedir', path, '--kill', 'all']);
      Directory(path).deleteSync(recursive: true);
    });
  }

  final String path;

  /// Runs gpg in this home without prompting, the passphrase given when a
  /// secret key asks for one.
  String gpg(List<String> args) {
    final result = Process.runSync('gpg', [
      '--homedir',
      path,
      '--batch',
      '--pinentry-mode',
      'loopback',
      '--passphrase',
      testPassphrase,
      ...args,
    ]);
    expect(result.exitCode, 0, reason: 'gpg ${args.join(' ')}: ${result.stderr}');
    return result.stdout as String;
  }

  /// Makes a key like manage_release_key.sh's: a certify-only main key and one
  /// signing subkey. Returns their fingerprints.
  ({String primary, String subkey}) makeReleaseKey({String name = releaseKeyName}) {
    gpg(['--quick-generate-key', name, 'ed25519', 'cert', '5y']);
    final primary = keys().primary;
    gpg(['--quick-add-key', primary, 'ed25519', 'sign', '2y']);
    return (primary: primary, subkey: keys().subkeys.single.fingerprint);
  }

  /// The one key in this home.
  KeyListing keys({bool secret = false}) =>
      KeyListing.parse(gpg(['--with-colons', '--fixed-list-mode', secret ? '--list-secret-keys' : '--list-keys']));

  String exportPublic(String primary) => gpg(['--armor', '--export', primary]);

  /// The secret part of [subkey] alone, as CI is given it.
  String exportSigningSubkey(String subkey) => gpg(['--armor', '--export-secret-subkeys', '$subkey!']);

  /// Revokes the subkey at [index] (1 is the first) as compromised.
  void revokeSubkey(String primary, int index) {
    final commands = File('$path/revoke-commands')..writeAsStringSync('key $index\nrevkey\ny\n1\n\ny\nsave\n');
    gpg(['--command-file', commands.path, '--edit-key', primary]);
  }
}

/// A key file's key, read without a keyring.
KeyListing keyFile(String path) {
  final home = GpgHome();
  return KeyListing.parse(
    home.gpg(['--with-colons', '--fixed-list-mode', '--import-options', 'show-only', '--import', path]),
  );
}

/// A subkey in gpg's colon listing.
class Subkey {
  Subkey(this.fields, this.fingerprint);

  final List<String> fields;
  final String fingerprint;

  bool get revoked => fields[1] == 'r';
  String get capabilities => fields[11];
  int get created => int.parse(fields[5]);
  int? get expires => fields[6].isEmpty ? null : int.parse(fields[6]);

  /// `#` when only a stub of the secret is there, not the secret itself.
  String get secretToken => fields.length > 14 ? fields[14] : '';
}

/// One key in gpg's colon listing (`--with-colons --fixed-list-mode`): its
/// main key and subkeys.
class KeyListing {
  KeyListing._(this.mainFields, this.primary, this.userIds, this.subkeys);

  factory KeyListing.parse(String colons) {
    List<String>? main;
    String? primary;
    final subkeys = <Subkey>[];
    final userIds = <String>[];
    List<String>? pendingSub;
    for (final line in colons.split('\n')) {
      final fields = line.split(':');
      switch (fields.first) {
        case 'pub' || 'sec':
          expect(main, isNull, reason: 'one key only');
          main = fields;
        case 'sub' || 'ssb':
          pendingSub = fields;
        case 'uid':
          userIds.add(fields[9]);
        case 'fpr':
          if (pendingSub != null) {
            subkeys.add(Subkey(pendingSub, fields[9]));
            pendingSub = null;
          } else {
            primary ??= fields[9];
          }
      }
    }
    expect(main, isNotNull, reason: 'a key is listed:\n$colons');
    return KeyListing._(main!, primary!, userIds, subkeys);
  }

  final List<String> mainFields;
  final String primary;
  final List<String> userIds;
  final List<Subkey> subkeys;

  bool get revoked => mainFields[1] == 'r';
  String get capabilities => mainFields[11];
  int get algorithm => int.parse(mainFields[3]);
  int get created => int.parse(mainFields[5]);
  int? get expires => mainFields[6].isEmpty ? null : int.parse(mainFields[6]);
  String get secretToken => mainFields.length > 14 ? mainFields[14] : '';
}

const day = 24 * 60 * 60;
