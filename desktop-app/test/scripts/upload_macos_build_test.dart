import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// upload_macos_build.sh, run in a throwaway repository with a local origin.
// flutter, xcodebuild, gh and open are stand-ins on PATH; the git steps are
// real. The script reads the sandbox setting with macOS's PlistBuddy.

const _pubspec = 'name: some_app\nversion: 0.1.0+1\n';
const _xcodebuildExports = '''#!/bin/sh
while [ \$# -gt 0 ]; do [ "\$1" = -exportPath ] && mkdir -p "\$2" && touch "\$2/Quantus Wallet.pkg"; shift; done
''';
const _xcodebuildFails = '#!/bin/sh\necho "archive failed" >&2\nexit 65\n';

void main() {
  late Directory root;
  late String repo;
  late Map<String, String> env;

  ProcessResult git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: repo, environment: env);
    expect(result.exitCode, 0, reason: 'git ${args.join(' ')}: ${result.stderr}');
    return result;
  }

  String gitOut(List<String> args) => (git(args).stdout as String).trim();

  void writeExecutable(String path, String content) {
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    Process.runSync('chmod', ['+x', path]);
  }

  void copyIn(String from, String to) {
    File('$repo/$to').createSync(recursive: true);
    File(from).copySync('$repo/$to');
  }

  ProcessResult upload(List<String> args) =>
      Process.runSync('desktop-app/upload_macos_build.sh', args, workingDirectory: repo, environment: env);

  void rejectCommits() =>
      writeExecutable('$repo/.git/hooks/pre-commit', '#!/bin/sh\necho "hook rejects" >&2\nexit 1\n');

  /// Branch, commit, changed files, release branches and tags.
  Map<String, String> state() => {
    'branch': gitOut(['branch', '--show-current']),
    'head': gitOut(['rev-parse', 'HEAD']),
    'changes': gitOut(['status', '--porcelain', '--untracked-files=no']),
    'releaseBranches': gitOut(['branch', '--list', 'release/*']),
    'tags': gitOut(['tag', '-l']),
  };

  setUp(() {
    root = Directory.systemTemp.createTempSync('upload-macos-build');
    repo = '${root.path}/repo';
    final bin = '${root.path}/bin';
    for (final tool in ['flutter', 'gh', 'open']) {
      writeExecutable('$bin/$tool', '#!/bin/sh\nexit 0\n');
    }
    writeExecutable('$bin/xcodebuild', _xcodebuildExports);
    env = {
      'PATH': '$bin:${Platform.environment['PATH']}',
      'HOME': root.path,
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_CONFIG_NOSYSTEM': '1',
    };

    Directory(repo).createSync();
    git(['init', '-q', '--bare', '${root.path}/origin.git']);
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'Test']);
    git(['config', 'user.email', 'test@example.com']);
    copyIn('upload_macos_build.sh', 'desktop-app/upload_macos_build.sh');
    copyIn('macos/Runner/Release.entitlements', 'desktop-app/macos/Runner/Release.entitlements');
    copyIn('../scripts/bump_version.sh', 'scripts/bump_version.sh');
    copyIn('../scripts/generate_version.sh', 'scripts/generate_version.sh');
    Process.runSync('chmod', ['+x', '$repo/desktop-app/upload_macos_build.sh']);
    File('$repo/desktop-app/pubspec.yaml').writeAsStringSync(_pubspec);
    expect(Process.runSync('sh', ['scripts/generate_version.sh', 'desktop-app'], workingDirectory: repo).exitCode, 0);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'Start']);
    git(['remote', 'add', 'origin', '${root.path}/origin.git']);
    git(['push', '-q', 'origin', 'main']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('upload_macos_build.sh', skip: Platform.isMacOS ? false : 'needs macOS (PlistBuddy)', () {
    test('a failed archive leaves the repository as it was', () {
      writeExecutable('${root.path}/bin/xcodebuild', _xcodebuildFails);
      final before = state();

      final result = upload(['--testnet']);

      expect(result.exitCode, isNot(0));
      expect(state(), before);
    });

    test('a rejected commit on main leaves the repository as it was', () {
      rejectCommits();
      final before = state();

      final result = upload(['--testnet']);

      expect(result.exitCode, isNot(0));
      expect(state(), before);
    });

    test('a rejected commit on a branch leaves the repository as it was', () {
      git(['switch', '-q', '-c', 'some-branch']);
      rejectCommits();
      final before = state();

      final result = upload(['--testnet']);

      expect(result.exitCode, isNot(0));
      expect(state(), before);
    });

    test('the run after a rejected commit succeeds', () {
      rejectCommits();
      expect(upload(['--testnet']).exitCode, isNot(0));
      File('$repo/.git/hooks/pre-commit').deleteSync();

      final result = upload(['--testnet']);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(gitOut(['branch', '--show-current']), 'release/desktop-v0.1.0+2');
      expect(gitOut(['log', '-1', '--format=%s']), 'Desktop: version 0.1.0+2');
      expect(File('$repo/desktop-app/pubspec.yaml').readAsStringSync(), contains('version: 0.1.0+2'));
      expect(gitOut(['ls-remote', 'origin', 'refs/tags/desktop-v0.1.0+2']), isNotEmpty);
    });
  });
}
