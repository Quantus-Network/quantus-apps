// Runs build_linux_packages.sh against a stand-in app and reads the .deb and
// .rpm it makes with the real dpkg and rpm tools, which only Linux has:
//
//   flutter test tool/build_linux_packages_test.dart
//
// It needs dpkg-dev, rpm and a C compiler. CI runs it on its Linux runner
// (.github/workflows/desktop_linux_build.yml).
//
// The script runs in a throwaway copy of desktop-app holding the real
// packaging files. `flutter` is a stand-in on PATH that writes each call to
// calls.log and, for `build linux`, compiles a small program linked against a
// library of its own in lib/, laid out as Flutter lays out its bundle.
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

const _deb = 'build/linux/packages/quantus-wallet_0.1.0+2_amd64.deb';
const _rpm = 'build/linux/packages/quantus-wallet-0.1.0-2.x86_64.rpm';

const _iconSizes = [16, 24, 32, 48, 64, 128, 256, 512];

/// An app icon's path in the hicolor theme, under linux/packaging/ in the
/// repository and under /usr/share/ once installed.
String _icon(int size) => 'icons/hicolor/${size}x$size/apps/com.quantus.desktop-wallet.png';

const _flutterBuilds = r'''#!/bin/sh
echo "flutter $*" >> "$LOG/calls.log"
if [ "$1 $2" = "build linux" ]; then
  bundle=build/linux/x64/release/bundle
  mkdir -p "$bundle/lib" "$bundle/data/flutter_assets"
  printf 'int bundled(void) { return 0; }\n' > "$LOG/bundled.c"
  printf 'int bundled(void);\nint main(void) { return bundled(); }\n' > "$LOG/main.c"
  cc -shared -fPIC -Wl,-soname,libbundled.so -o "$bundle/lib/libbundled.so" "$LOG/bundled.c"
  cc -o "$bundle/quantus_desktop_wallet" "$LOG/main.c" -L"$bundle/lib" -lbundled -Wl,-rpath,'$ORIGIN/lib'
  echo '{}' > "$bundle/data/flutter_assets/AssetManifest.json"
  # Flutter installs the bundle's libraries without the execute bit.
  chmod 644 "$bundle/lib/libbundled.so"
fi
''';

const _flutterBuildsNothing = r'''#!/bin/sh
echo "flutter $*" >> "$LOG/calls.log"
''';

class _Run {
  _Run(this.dir, this.result);

  final Directory dir;
  final ProcessResult result;

  String get calls {
    final file = File('${dir.path}/calls.log');
    return file.existsSync() ? file.readAsStringSync() : '';
  }

  List<String> get packages {
    final out = Directory('${dir.path}/app/build/linux/packages');
    if (!out.existsSync()) return [];
    return out.listSync().map((e) => e.uri.pathSegments.last).toList()..sort();
  }

  String run(String executable, List<String> args) {
    final result = Process.runSync(executable, args, workingDirectory: '${dir.path}/app');
    expect(result.exitCode, 0, reason: '$executable ${args.join(' ')}: ${result.stderr}');
    return (result.stdout as String).trim();
  }
}

/// Each file of the .rpm, with its flags (`c` marks a configuration file). The
/// flags come first: an ordinary file has none, and an empty field at the end
/// of the output would be lost to [_Run.run]'s trim.
Map<String, String> _rpmFileFlags(_Run run) {
  final output = run.run('rpm', ['-qp', '--queryformat', '[%{FILEFLAGS:fflags}|%{FILENAMES}\n]', _rpm]);
  return {
    for (final line in output.split('\n')) line.substring(line.indexOf('|') + 1): line.substring(0, line.indexOf('|')),
  };
}

/// Copies what the script reads into a throwaway desktop-app and runs it with
/// [flutter] as the stand-in Flutter tool.
/// Without [missingIcon], the size of an icon it leaves out.
_Run _runScript({required String flutter, String version = '0.1.0+2', List<String> args = const [], int? missingIcon}) {
  final dir = Directory.systemTemp.createTempSync('linux_packages_');
  addTearDown(() => dir.deleteSync(recursive: true));
  final app = Directory('${dir.path}/app')..createSync();

  File('build_linux_packages.sh').copySync('${app.path}/build_linux_packages.sh');
  Process.runSync('chmod', ['+x', '${app.path}/build_linux_packages.sh']);
  final packaging = Directory('${app.path}/linux/packaging')..createSync(recursive: true);
  File(
    'linux/packaging/com.quantus.desktop-wallet.desktop',
  ).copySync('${packaging.path}/com.quantus.desktop-wallet.desktop');
  final copied = Process.runSync('cp', ['-R', 'linux/packaging/icons', '${packaging.path}/icons']);
  expect(copied.exitCode, 0, reason: '${copied.stderr}');
  if (missingIcon != null) {
    File('${packaging.path}/${_icon(missingIcon)}').deleteSync();
  }
  File('${app.path}/pubspec.yaml').writeAsStringSync('name: quantus_desktop_wallet\nversion: $version\n');

  final bin = Directory('${dir.path}/bin')..createSync();
  File('${bin.path}/flutter').writeAsStringSync(flutter);
  Process.runSync('chmod', ['+x', '${bin.path}/flutter']);

  final result = Process.runSync(
    '${app.path}/build_linux_packages.sh',
    args,
    workingDirectory: app.path,
    environment: {'PATH': '${bin.path}:${Platform.environment['PATH']}', 'LOG': dir.path},
  );
  return _Run(dir, result);
}

void main() {
  setUpAll(() {
    if (!Platform.isLinux) fail('This reads the packages with dpkg and rpm, which only Linux has.');
  });

  group('a build', () {
    late _Run run;

    setUpAll(() {
      run = _runScript(flutter: _flutterBuilds);
      expect(run.result.exitCode, 0, reason: '${run.result.stdout}\n${run.result.stderr}');
    });

    test('builds the release app from the lockfile, then makes one .deb and one .rpm', () {
      expect(run.calls, 'flutter pub get --enforce-lockfile\nflutter build linux --release\n');
      expect(run.packages, ['quantus-wallet-0.1.0-2.x86_64.rpm', 'quantus-wallet_0.1.0+2_amd64.deb']);
    });

    group('the .deb', () {
      test('holds the app in /opt, a command on the PATH and the launcher entry, and nothing in /etc', () {
        final contents = run.run('dpkg-deb', ['--contents', _deb]);

        for (final path in [
          './opt/quantus-wallet/quantus_desktop_wallet',
          './opt/quantus-wallet/lib/libbundled.so',
          './opt/quantus-wallet/data/flutter_assets/AssetManifest.json',
          './usr/bin/quantus-wallet -> /opt/quantus-wallet/quantus_desktop_wallet',
          './usr/share/applications/com.quantus.desktop-wallet.desktop',
        ]) {
          expect(contents, contains(path));
        }
        expect(contents, isNot(contains('./etc/')));
        for (final line in contents.split('\n')) {
          expect(line, contains('root/root'), reason: 'every file is root\'s: $line');
        }
      });

      test('the launcher entry is the one in linux/packaging', () {
        final root = '${run.dir.path}/deb-extracted';
        run.run('dpkg-deb', ['--extract', _deb, root]);

        expect(
          File('$root/usr/share/applications/com.quantus.desktop-wallet.desktop').readAsStringSync(),
          File('linux/packaging/com.quantus.desktop-wallet.desktop').readAsStringSync(),
        );
      });

      test('holds the app icon at each size in the hicolor theme, as in linux/packaging', () {
        final root = '${run.dir.path}/deb-icons';
        run.run('dpkg-deb', ['--extract', _deb, root]);

        for (final size in _iconSizes) {
          expect(
            File('$root/usr/share/${_icon(size)}').readAsBytesSync(),
            File('linux/packaging/${_icon(size)}').readAsBytesSync(),
            reason: '$size px',
          );
        }
      });

      test('is quantus-wallet 0.1.0+2 for amd64, with no configuration files of the system', () {
        expect(run.run('dpkg-deb', ['--field', _deb, 'Package']), 'quantus-wallet');
        expect(run.run('dpkg-deb', ['--field', _deb, 'Version']), '0.1.0+2');
        expect(run.run('dpkg-deb', ['--field', _deb, 'Architecture']), 'amd64');
        expect(run.run('dpkg-deb', ['--field', _deb, 'Maintainer']), 'Quantus Labs <security@quantus.com>');
        expect(run.run('dpkg-deb', ['--info', _deb]), isNot(contains('conffiles')));
      });

      test('depends on the system libraries the app uses, not on those it carries', () {
        final depends = run.run('dpkg-deb', ['--field', _deb, 'Depends']);

        expect(depends, contains('libc6'));
        expect(depends, isNot(contains('bundled')));
        expect(depends, isNot(contains('quantus-wallet')));
        expect(run.run('dpkg-deb', ['--field', _deb, 'Recommends']), 'gnome-keyring | kwalletmanager');
      });
    });

    group('the .rpm', () {
      test('holds the same files, and nothing in /etc', () {
        final files = run.run('rpm', ['-qpl', _rpm]).split('\n');

        expect(
          files,
          containsAll([
            '/opt/quantus-wallet/quantus_desktop_wallet',
            '/opt/quantus-wallet/lib/libbundled.so',
            '/opt/quantus-wallet/data/flutter_assets/AssetManifest.json',
            '/usr/bin/quantus-wallet',
            '/usr/share/applications/com.quantus.desktop-wallet.desktop',
            for (final size in _iconSizes) '/usr/share/${_icon(size)}',
          ]),
        );
        expect(
          run.run('rpm', ['-qp', '--queryformat', '[%{FILENAMES} %{FILELINKTOS}\n]', _rpm]),
          contains('/usr/bin/quantus-wallet /opt/quantus-wallet/quantus_desktop_wallet'),
        );
        expect(files.where((file) => file.startsWith('/etc/')), isEmpty);
      });

      test('its icons are the ones in linux/packaging', () {
        // 8 is SHA-256.
        expect(run.run('rpm', ['-qp', '--queryformat', '%{FILEDIGESTALGO}', _rpm]), '8');
        final digests = run.run('rpm', ['-qp', '--queryformat', '[%{FILENAMES} %{FILEDIGESTS}\n]', _rpm]);

        for (final size in _iconSizes) {
          final source = sha256.convert(File('linux/packaging/${_icon(size)}').readAsBytesSync());
          expect(digests, contains('/usr/share/${_icon(size)} $source'), reason: '$size px');
        }
      });

      test('is quantus-wallet 0.1.0, release 2, for x86_64, with no configuration files', () {
        expect(
          run.run('rpm', ['-qp', '--queryformat', '%{NAME} %{VERSION} %{RELEASE} %{ARCH}', _rpm]),
          'quantus-wallet 0.1.0 2 x86_64',
        );
        expect(run.run('rpm', ['-qp', '--queryformat', '%{PACKAGER}', _rpm]), 'Quantus Labs <security@quantus.com>');
        final flags = _rpmFileFlags(run);

        expect(flags, hasLength(run.run('rpm', ['-qpl', _rpm]).split('\n').length), reason: 'every file is read');
        expect(flags.values.last, isEmpty, reason: 'the last file is an ordinary one, with no flags');
        expect([
          for (final MapEntry(key: file, value: fileFlags) in flags.entries)
            if (fileFlags.contains('c')) file,
        ], isEmpty);
      });

      test('requires the system libraries the app uses, and neither needs nor offers those it carries', () {
        final requires = run.run('rpm', ['-qpR', _rpm]);
        final provides = run.run('rpm', ['-qp', '--provides', _rpm]);

        expect(requires, contains('libc.so.6()(64bit)'));
        expect(requires, isNot(contains('libbundled')));
        expect(provides, isNot(contains('libbundled')));
      });
    });
  });

  group('the script stops and makes no package', () {
    test('when the build leaves no app', () {
      final run = _runScript(flutter: _flutterBuildsNothing);

      expect(run.result.exitCode, isNot(0));
      expect(run.result.stderr, contains('quantus_desktop_wallet'));
      expect(run.packages, isEmpty);
    });

    test('when an icon size is missing', () {
      final run = _runScript(flutter: _flutterBuilds, missingIcon: 64);

      expect(run.result.exitCode, isNot(0));
      expect(run.result.stderr, contains(_icon(64)));
      expect(run.packages, isEmpty);
    });

    test('when pubspec.yaml has no X.Y.Z+N version', () {
      final run = _runScript(flutter: _flutterBuilds, version: '0.1.0');

      expect(run.result.exitCode, isNot(0));
      expect(run.result.stderr, contains('X.Y.Z+N'));
      expect(run.calls, isEmpty);
      expect(run.packages, isEmpty);
    });

    test('when given an option it does not know', () {
      final run = _runScript(flutter: _flutterBuilds, args: ['--testnet']);

      expect(run.result.exitCode, isNot(0));
      expect(run.result.stderr, contains('--testnet'));
      expect(run.calls, isEmpty);
      expect(run.packages, isEmpty);
    });
  });
}
