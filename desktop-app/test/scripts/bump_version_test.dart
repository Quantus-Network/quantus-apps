import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// The repository's shared release scripts, run on a copy of an app's files.
const _bump = '../scripts/bump_version.sh';
const _generate = '../scripts/generate_version.sh';

const _pubspec = '''name: some_app
description: An app.
version: 0.1.0+2
publish_to: none

environment:
  sdk: ^3.0.0
''';

const _versionFile = "const appVersion = '0.1.0';\nconst appBuildNumber = '2';\n";

void main() {
  late Directory app;

  setUp(() {
    app = Directory.systemTemp.createTempSync('bump-version');
    File('${app.path}/pubspec.yaml').writeAsStringSync(_pubspec);
    Directory('${app.path}/lib/generated').createSync(recursive: true);
    File('${app.path}/lib/generated/version.g.dart').writeAsStringSync(_versionFile);
  });

  tearDown(() => app.deleteSync(recursive: true));

  String pubspec() => File('${app.path}/pubspec.yaml').readAsStringSync();
  String versionFile() => File('${app.path}/lib/generated/version.g.dart').readAsStringSync();
  ProcessResult bump([List<String> args = const []]) => Process.runSync('sh', [_bump, app.path, ...args]);

  void expectBumpedTo(ProcessResult result, String version, String build) {
    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect((result.stdout as String).trim(), '$version+$build');
    expect(pubspec(), _pubspec.replaceFirst('version: 0.1.0+2', 'version: $version+$build'));
    expect(versionFile(), "const appVersion = '$version';\nconst appBuildNumber = '$build';\n");
  }

  void expectRefused(ProcessResult result) {
    expect(result.exitCode, isNot(0));
    expect(result.stderr, isNotEmpty);
    expect(pubspec(), _pubspec);
    expect(versionFile(), _versionFile);
  }

  group('bump_version.sh', () {
    test('without --version raises only the build number', () {
      expectBumpedTo(bump(), '0.1.0', '3');
    });

    test('--version sets the version and still raises the build number', () {
      expectBumpedTo(bump(['--version', '0.2.0']), '0.2.0', '3');
    });

    test('--version the same as the current one raises only the build number', () {
      expectBumpedTo(bump(['--version', '0.1.0']), '0.1.0', '3');
    });

    test('--major, --minor and --patch raise that part and the build number', () {
      for (final (part, version) in [('--patch', '0.1.1'), ('--minor', '0.2.0'), ('--major', '1.0.0')]) {
        File('${app.path}/pubspec.yaml').writeAsStringSync(_pubspec);
        expectBumpedTo(bump([part]), version, '3');
      }
    });

    test('refuses more than one way to set the version', () {
      expectRefused(bump(['--major', '--patch']));
      expectRefused(bump(['--version', '0.2.0', '--minor']));
    });

    test('refuses a version lower than the current one', () {
      expectRefused(bump(['--version', '0.0.9']));
    });

    test('refuses a version that is not X.Y.Z', () {
      expectRefused(bump(['--version', '0.2']));
      expectRefused(bump(['--version', '0.2.0+5']));
    });
  });

  group('generate_version.sh', () {
    test('refuses to run without an app folder', () {
      final result = Process.runSync('sh', [_generate]);
      expect(result.exitCode, isNot(0));
      expect(result.stderr, isNotEmpty);
    });
  });
}
