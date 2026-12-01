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
// Writes each call to gh.log; `pr list` answers with open-pr, if there is one.
const _gh = r'''#!/bin/sh
echo "gh $*" >> "$LOG/gh.log"
if [ "$1 $2" = "pr list" ] && [ -f "$LOG/open-pr" ]; then cat "$LOG/open-pr"; fi
''';

void main() {
  late Directory root;
  late String repo;
  late String log;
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

  List<String> ghCalls() {
    final file = File('$log/gh.log');
    return file.existsSync() ? file.readAsLinesSync() : [];
  }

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
    log = '${root.path}/log';
    Directory(log).createSync();
    final bin = '${root.path}/bin';
    for (final tool in ['flutter', 'open']) {
      writeExecutable('$bin/$tool', '#!/bin/sh\nexit 0\n');
    }
    writeExecutable('$bin/gh', _gh);
    writeExecutable('$bin/xcodebuild', _xcodebuildExports);
    env = {
      'PATH': '$bin:${Platform.environment['PATH']}',
      'HOME': root.path,
      'LOG': log,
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

    test('--release labels the pull request it opens desktop-release', () {
      final result = upload(['--mainnet', '--release']);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final create = ghCalls().singleWhere((call) => call.startsWith('gh pr create'));
      expect(create, contains('--label desktop-release'));
    });

    test('--release labels the open pull request of the branch desktop-release', () {
      git(['switch', '-q', '-c', 'some-branch']);
      File('$log/open-pr').writeAsStringSync('https://github.com/example/repo/pull/7\n');

      final result = upload(['--mainnet', '--release']);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(ghCalls().where((call) => call.startsWith('gh pr create')), isEmpty);
      expect(ghCalls(), contains('gh pr edit https://github.com/example/repo/pull/7 --add-label desktop-release'));
    });

    test('--release refuses --testnet and --no-pr, leaving the repository as it was', () {
      final before = state();

      for (final args in [
        ['--testnet', '--release'],
        ['--mainnet', '--release', '--no-pr'],
      ]) {
        final result = upload(args);
        expect(result.exitCode, isNot(0), reason: args.join(' '));
        expect(result.stderr, isNotEmpty, reason: args.join(' '));
        expect(state(), before, reason: args.join(' '));
      }
      expect(ghCalls(), isEmpty);
    });
  });
}
