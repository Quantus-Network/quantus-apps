import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// upload_macos_build.sh, run in a throwaway repository with a local origin.
// flutter, xcodebuild, gh and open are stand-ins on PATH; the git steps are
// real. The script reads the sandbox setting with macOS's PlistBuddy.

const _pubspec = 'name: some_app\nversion: 0.1.0+1\n';
// Archives an app, with Sparkle in it when sparkle-in-archive exists, and
// exports a package.
const _xcodebuildExports = r'''#!/bin/sh
while [ $# -gt 0 ]; do
  case "$1" in
    -archivePath)
      app="$2/Products/Applications/Quantus Wallet.app"
      mkdir -p "$app/Contents/Frameworks"
      if [ -f "$LOG/sparkle-in-archive" ]; then mkdir -p "$app/Contents/Frameworks/Sparkle.framework"; fi
      ;;
    -exportPath) mkdir -p "$2" && touch "$2/Quantus Wallet.pkg" ;;
  esac
  shift
done
''';
// Writes each call to pod.log, with the folder and QUANTUS_SPARKLE.
const _pod = r'''#!/bin/sh
echo "pod $* in $(basename "$PWD") QUANTUS_SPARKLE=${QUANTUS_SPARKLE:-}" >> "$LOG/pod.log"
''';
const _xcodebuildFails = '#!/bin/sh\necho "archive failed" >&2\nexit 65\n';
// Writes each call to flutter.log.
const _flutter = r'''#!/bin/sh
echo "flutter $*" >> "$LOG/flutter.log"
''';
// Writes each call to gh.log; `pr list` answers with open-pr, if there is one:
// the open pull request's url, title and whether it is labelled
// desktop-release, a tab apart, as the script asks for.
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

  List<String> calls(String tool) {
    final file = File('$log/$tool.log');
    return file.existsSync() ? file.readAsLinesSync() : [];
  }

  List<String> ghCalls() => calls('gh');

  String configCall() => calls('flutter').singleWhere((call) => call.startsWith('flutter build macos'));

  void openPr(String title, {bool labelled = false}) =>
      File('$log/open-pr').writeAsStringSync('https://github.com/example/repo/pull/7\t$title\t$labelled\n');

  const removeLabel = 'gh pr edit https://github.com/example/repo/pull/7 --remove-label desktop-release';

  /// The calls that put the desktop-release label on a pull request.
  List<String> labelCalls() => ghCalls()
      .where((call) => call.contains('--label desktop-release') || call.contains('--add-label desktop-release'))
      .toList();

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
    writeExecutable('$bin/open', '#!/bin/sh\nexit 0\n');
    writeExecutable('$bin/flutter', _flutter);
    writeExecutable('$bin/gh', _gh);
    writeExecutable('$bin/pod', _pod);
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

    test('without flags builds for mainnet', () {
      final result = upload([]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(configCall(), contains('--config-only'));
      expect(configCall(), isNot(contains('RUN_ON_TESTNET')));
    });

    test('without flags labels the pull request it opens desktop-release', () {
      final result = upload([]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final create = ghCalls().singleWhere((call) => call.startsWith('gh pr create'));
      expect(create, contains('--label desktop-release'));
    });

    test('without flags labels the open pull request of the branch desktop-release', () {
      git(['switch', '-q', '-c', 'some-branch']);
      openPr('Desktop: something');

      final result = upload([]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(ghCalls().where((call) => call.startsWith('gh pr create')), isEmpty);
      expect(ghCalls(), contains('gh pr edit https://github.com/example/repo/pull/7 --add-label desktop-release'));
    });

    test("renames the branch's open pull request it made to the new version", () {
      git(['switch', '-q', '-c', 'release/desktop-v0.1.0+1']);
      openPr('Desktop: version 0.1.0+1');

      final result = upload([]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(ghCalls(), contains('gh pr edit https://github.com/example/repo/pull/7 --title Desktop: version 0.1.0+2'));
    });

    test("keeps the title of the branch's open pull request it did not make", () {
      git(['switch', '-q', '-c', 'some-branch']);
      openPr('Desktop: a feature');

      final result = upload([]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(ghCalls().where((call) => call.contains('--title')), isEmpty);
    });

    test('--no-release opens the pull request without the label', () {
      final result = upload(['--no-release']);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(ghCalls().where((call) => call.startsWith('gh pr create')), hasLength(1));
      expect(labelCalls(), isEmpty);
    });

    test('--testnet builds for testnet and opens the pull request without the label, saying why', () {
      final result = upload(['--testnet']);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(configCall(), contains('--dart-define=RUN_ON_TESTNET=true'));
      expect(ghCalls().where((call) => call.startsWith('gh pr create')), hasLength(1));
      expect(labelCalls(), isEmpty);
      expect(result.stdout, contains('not labelled desktop-release'));
    });

    test('--no-pr opens no pull request and adds no label', () {
      final result = upload(['--no-pr']);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(ghCalls(), isEmpty);
      expect(result.stdout, contains('not labelled desktop-release'));
    });

    for (final optOut in ['--no-release', '--testnet', '--no-pr']) {
      test('$optOut takes the label off the open pull request of the branch', () {
        git(['switch', '-q', '-c', 'some-branch']);
        openPr('Desktop: a feature', labelled: true);

        final result = upload([optOut]);

        expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
        expect(ghCalls(), contains(removeLabel));
        expect(ghCalls().where((call) => call.contains('--add-label') || call.startsWith('gh pr create')), isEmpty);
      });
    }

    test('without flags keeps the label on an open pull request that has it', () {
      git(['switch', '-q', '-c', 'some-branch']);
      openPr('Desktop: a feature', labelled: true);

      final result = upload([]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(ghCalls(), isNot(contains(removeLabel)));
    });

    test('installs the pods without Sparkle before archiving', () {
      final result = upload([]);

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(calls('pod'), ['pod install in macos QUANTUS_SPARKLE=']);
    });

    test('fails when the archived app has Sparkle in it, leaving the repository as it was', () {
      File('$log/sparkle-in-archive').writeAsStringSync('');
      final before = state();

      final result = upload([]);

      expect(result.exitCode, isNot(0));
      expect(result.stderr, contains('Sparkle'));
      expect(state(), before);
      expect(ghCalls(), isEmpty);
    });

    test('refuses --testnet with --mainnet, leaving the repository as it was', () {
      final before = state();

      final result = upload(['--testnet', '--mainnet']);

      expect(result.exitCode, isNot(0));
      expect(result.stderr, isNotEmpty);
      expect(state(), before);
      expect(ghCalls(), isEmpty);
    });
  });
}
