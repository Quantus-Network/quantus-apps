import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _version = '1.2.0+20';

// scripts/record_build.sh, which the phone apps' iOS upload scripts build
// through, run in a throwaway repository with an app in it.
void main() {
  late Directory root;
  late String repo;

  ProcessResult run(String tool, List<String> args) => Process.runSync(
    tool,
    args,
    workingDirectory: repo,
    environment: {'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1'},
  );

  String git(List<String> args) {
    final result = run('git', args);
    expect(result.exitCode, 0, reason: 'git ${args.join(' ')}: ${result.stderr}');
    return (result.stdout as String).trim();
  }

  File file(String path) => File('$repo/$path');
  String records() => file('app/build_commits.txt').readAsStringSync();

  ProcessResult build([String command = 'touch built']) =>
      run('sh', ['scripts/record_build.sh', 'app', 'sh', '-c', command]);

  void commitAndPush(String message) {
    git(['commit', '-q', '-a', '-m', message]);
    git(['push', '-q', 'origin', 'main']);
  }

  void expectRefused(ProcessResult result, String reason, {bool built = false}) {
    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains(reason));
    expect(file('app/built').existsSync(), built);
    expect(records(), isEmpty);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('record-build');
    repo = '${root.path}/repo';
    Directory('$repo/scripts').createSync(recursive: true);
    for (final script in ['record_build.sh', 'generate_version.sh']) {
      File('../scripts/$script').copySync('$repo/scripts/$script');
    }
    file('app/pubspec.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync('name: some_app\nversion: $_version\n');
    file('app/build_commits.txt').createSync();
    file('other/build_commits.txt').createSync(recursive: true);
    expect(run('sh', ['scripts/generate_version.sh', 'app']).exitCode, 0);

    git(['init', '-q', '--bare', '${root.path}/origin.git']);
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'Test']);
    git(['config', 'user.email', 'test@example.com']);
    git(['remote', 'add', 'origin', '${root.path}/origin.git']);
    git(['add', '-A']);
    commitAndPush('Start');
  });

  tearDown(() => root.deleteSync(recursive: true));

  test('builds in the app folder and records the version with its commit', () {
    final result = build();

    expect(result.exitCode, 0, reason: '${result.stderr}');
    expect(file('app/built').existsSync(), isTrue);
    expect(records(), '$_version ${git(['rev-parse', 'HEAD'])}\n');
  });

  test('records the same build once, also while the records are not committed', () {
    file('other/build_commits.txt').writeAsStringSync('1.0.0+1 abc\n');
    expect(build().exitCode, 0);
    final recorded = records();

    final again = build();

    expect(again.exitCode, 0, reason: '${again.stderr}');
    expect(records(), recorded);
  });

  test('keeps the record of earlier versions', () {
    expect(build().exitCode, 0);
    final recorded = records();
    file('app/pubspec.yaml').writeAsStringSync('name: some_app\nversion: 1.2.0+21\n');
    expect(run('sh', ['scripts/generate_version.sh', 'app']).exitCode, 0);
    commitAndPush('Build 21');

    expect(build().exitCode, 0);

    expect(records(), '${recorded}1.2.0+21 ${git(['rev-parse', 'HEAD'])}\n');
  });

  test('refuses a version recorded with another commit', () {
    expect(build().exitCode, 0);
    final recorded = records();
    commitAndPush('Record build 20');
    file('app/built').deleteSync();

    final result = build();

    expect(result.exitCode, isNot(0));
    expect(result.stderr, contains('already recorded'));
    expect(file('app/built').existsSync(), isFalse);
    expect(records(), recorded);
  });

  test('refuses uncommitted changes', () {
    file('app/pubspec.yaml').writeAsStringSync('name: some_app\nversion: 1.2.0+21\n');

    expectRefused(build(), 'app/pubspec.yaml');
  });

  test('refuses a committed version without its regenerated version.g.dart', () {
    file('app/pubspec.yaml').writeAsStringSync('name: some_app\nversion: 1.2.0+21\n');
    commitAndPush('Build 21');

    expectRefused(build(), 'app/lib/generated/version.g.dart');
  });

  test('refuses a commit that is not pushed', () {
    git(['commit', '-q', '--allow-empty', '-m', 'Local only']);

    expectRefused(build(), 'is not pushed');
  });

  test('records nothing when the build fails', () {
    expectRefused(build('echo "no signing" >&2; exit 65'), 'no signing');
  });

  test('records nothing when the build changes a tracked file', () {
    expectRefused(build('touch built; echo >> pubspec.yaml'), 'app/pubspec.yaml', built: true);
  });

  test('records nothing when HEAD moves during the build', () {
    expectRefused(build('touch built; git commit -q --allow-empty -m Meanwhile'), 'HEAD moved', built: true);
  });
}
