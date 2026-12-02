import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  // People check a desktop release's SHA256SUMS.asc against this key, and
  // release/sign_desktop_release.sh checks its own signature against it. Its
  // secret parts never belong in the repository.
  test('the committed release key is one public key block, without a private key', () {
    final key = File('release/quantus-desktop-release-key.asc').readAsStringSync();

    expect(RegExp('-----BEGIN PGP PUBLIC KEY BLOCK-----').allMatches(key).length, 1);
    expect(key.trimRight(), endsWith('-----END PGP PUBLIC KEY BLOCK-----'));
    expect(key, isNot(contains('PRIVATE KEY BLOCK')));
  });
}
