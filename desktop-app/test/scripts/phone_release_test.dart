import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _recordHeader = '# <version> <commit that set it>\n';

// scripts/bump_release.sh, which sets the phone apps' build numbers, and
// scripts/check_build.sh, which their upload scripts ask whether a build is
// the commit of its number, run in a throwaway repository.
void main() {
  late Directory root;
  late String repo;

  ProcessResult run(String tool, List<String> args, {String folder = ''}) => Process.runSync(
    tool,
    args,
    workingDirectory: '$repo/$folder',
    environment: {'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1'},
  );

  String git(List<String> args) {
    final result = run('git', args);
    expect(result.exitCode, 0, reason: 'git ${args.join(' ')}: ${result.stderr}');
    return (result.stdout as String).trim();
  }

  File file(String path) => File('$repo/$path');
  String records() => file('phone-app/build_commits.txt').readAsStringSync();
  ProcessResult bump(List<String> args) => run('sh', ['scripts/bump_release.sh', ...args]);
  ProcessResult check() => run('sh', ['../scripts/check_build.sh', '.'], folder: 'phone-app');
  void push() => git(['push', '-q', 'origin', 'main']);

  void commit(String path, String content) {
    file(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'Change $path']);
  }

  void expectRefused(ProcessResult result, String reason) {
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains(reason));
  }

  void expectPasses(ProcessResult result) => expect(result.exitCode, 0, reason: '${result.stderr}');

  setUp(() {
    root = Directory.systemTemp.createTempSync('phone-release');
    repo = '${root.path}/repo';
    Directory('$repo/scripts').createSync(recursive: true);
    for (final script in ['bump_release.sh', 'check_build.sh', 'bump_version.sh', 'generate_version.sh']) {
      File('../scripts/$script').copySync('$repo/scripts/$script');
    }
    git(['init', '-q', '--bare', '${root.path}/origin.git']);
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'Test']);
    git(['config', 'user.email', 'test@example.com']);
    git(['remote', 'add', 'origin', '${root.path}/origin.git']);
    for (final app in ['phone-app', 'other-app']) {
      file('$app/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: some_app\nversion: 1.2.0+20\n');
      file('$app/build_commits.txt').writeAsStringSync(_recordHeader);
      expectPasses(run('sh', ['scripts/generate_version.sh', app]));
    }
    commit('sdk/lib/sdk.dart', '// sdk\n');
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('bump_release.sh', () {
    test('raises only the build number, and records the commit that did', () {
      expectPasses(bump(['phone-app']));

      final release = git(['rev-parse', 'HEAD~1']);
      expect(records(), '${_recordHeader}1.2.0+21 $release\n');
      expect(git(['show', '$release:phone-app/pubspec.yaml']), contains('version: 1.2.0+21'));
      expect(git(['show', '$release:phone-app/lib/generated/version.g.dart']), contains("appBuildNumber = '21'"));
      expect(git(['diff', '--name-only', release, 'HEAD']), 'phone-app/build_commits.txt');
      expect(git(['status', '--porcelain']), isEmpty);
    });

    test('raises a part of the version too, and keeps earlier records', () {
      expectPasses(bump(['phone-app']));
      final recorded = records();

      expectPasses(bump(['phone-app', '--minor']));

      expect(records(), '${recorded}1.3.0+22 ${git(['rev-parse', 'HEAD~1'])}\n');
    });

    test('refuses uncommitted changes, an app without records and a bad option', () {
      final head = git(['rev-parse', 'HEAD']);
      expectRefused(bump(['sdk']), 'sdk/build_commits.txt');
      expectRefused(bump(['phone-app', '--huge']), 'Unknown option');
      file('sdk/lib/sdk.dart').writeAsStringSync('// edited\n');
      expectRefused(bump(['phone-app']), 'uncommitted changes');
      expect(git(['rev-parse', 'HEAD']), head);
      expect(records(), _recordHeader);
    });
  });

  group('check_build.sh', () {
    setUp(() {
      expectPasses(bump(['phone-app']));
      push();
    });

    test('passes for the recorded commit', () => expectPasses(check()));

    test('passes after a release and other work of another app', () {
      expectPasses(bump(['other-app']));
      commit('other-app/lib/main.dart', '// other\n');

      expectPasses(check());
    });

    test('refuses commits made since, in the app or in what it is built from', () {
      commit('phone-app/lib/main.dart', '// new\n');
      expectRefused(check(), 'phone-app/lib/main.dart');

      git(['revert', '--no-edit', 'HEAD']);
      expectPasses(check());

      commit('sdk/lib/sdk.dart', '// new\n');
      expectRefused(check(), 'sdk/lib/sdk.dart');
    });

    test('refuses uncommitted changes and files git does not know', () {
      file('sdk/lib/sdk.dart').writeAsStringSync('// edited\n');
      file('phone-app/lib/new.dart').writeAsStringSync('// new\n');

      final result = check();

      expectRefused(result, 'sdk/lib/sdk.dart');
      expectRefused(result, 'phone-app/lib/new.dart');
    });

    test('refuses a build number that was set by hand', () {
      commit('phone-app/pubspec.yaml', 'name: some_app\nversion: 1.2.0+22\n');

      expectRefused(check(), 'no commit for 1.2.0+22');
    });

    test('refuses a commit that is not pushed', () {
      expectPasses(bump(['phone-app']));
      expectRefused(check(), 'not pushed');

      push();
      expectPasses(check());
    });
  });
}
