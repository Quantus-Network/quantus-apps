import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// scripts/bump_release.sh (and its app-local wrappers) and scripts/check_build.sh,
// run in a throwaway repository.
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
  ProcessResult bump(List<String> args) => run('sh', ['scripts/bump_release.sh', ...args]);
  ProcessResult check([String app = 'mobile-app']) => run('sh', ['../scripts/check_build.sh', '.'], folder: app);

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
    for (final app in ['mobile-app', 'cold-wallet-app', 'desktop-app']) {
      file('$app/pubspec.yaml')
        ..createSync(recursive: true)
        ..writeAsStringSync('name: some_app\nversion: 1.2.0+20\n');
      if (app != 'desktop-app') File('../$app/bump_release.sh').copySync('$repo/$app/bump_release.sh');
      expectPasses(run('sh', ['scripts/generate_version.sh', app]));
    }
    commit('sdk/lib/sdk.dart', '// sdk\n');
    git(['push', '-q', '-u', 'origin', 'main']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('bump_release.sh', () {
    test('raises only the build number in one commit, tags it and pushes both to origin', () {
      final before = git(['rev-parse', 'HEAD']);
      final result = run('./bump_release.sh', [], folder: 'mobile-app');
      expectPasses(result);

      final head = git(['rev-parse', 'HEAD']);
      expect(git(['rev-parse', 'HEAD~1']), before);
      expect(git(['rev-parse', 'origin/main']), head);
      expect(git(['rev-parse', 'refs/tags/wallet-v1.2.0+21^{commit}']), head);
      expect(git(['ls-remote', '--tags', 'origin', 'refs/tags/wallet-v1.2.0+21']), startsWith(head));
      expect(git(['show', '$head:mobile-app/pubspec.yaml']), contains('version: 1.2.0+21'));
      expect(git(['show', '$head:mobile-app/lib/generated/version.g.dart']), contains("appBuildNumber = '21'"));
      expect(git(['status', '--porcelain']), isEmpty);
      expect(result.stdout, contains('Pushed 1.2.0+21 ($head) and tag wallet-v1.2.0+21 to origin.'));
    });

    test('uses cold-wallet-v prefix and supports --major, --minor, --patch and --version', () {
      expectPasses(run('cold-wallet-app/bump_release.sh', ['--minor']));
      expect(git(['rev-parse', 'refs/tags/cold-wallet-v1.3.0+21^{commit}']), git(['rev-parse', 'HEAD']));

      expectPasses(bump(['cold-wallet-app', '--patch']));
      expect(git(['rev-parse', 'refs/tags/cold-wallet-v1.3.1+22^{commit}']), git(['rev-parse', 'HEAD']));

      expectPasses(bump(['cold-wallet-app', '--major']));
      expect(git(['rev-parse', 'refs/tags/cold-wallet-v2.0.0+23^{commit}']), git(['rev-parse', 'HEAD']));

      expectPasses(bump(['cold-wallet-app', '--version', '2.1.0']));
      expect(git(['rev-parse', 'refs/tags/cold-wallet-v2.1.0+24^{commit}']), git(['rev-parse', 'HEAD']));
    });

    test('refuses non-main branch, unknown app, bad option, dirty tree, untracked files and existing tag', () {
      final head = git(['rev-parse', 'HEAD']);
      expectRefused(bump(['desktop-app']), 'Unknown phone app');
      expectRefused(bump(['mobile-app', '--huge']), 'Unknown option');
      expectRefused(run('mobile-app/bump_release.sh', ['cold-wallet-app']), 'Unknown option');

      // Tracked modification
      file('sdk/lib/sdk.dart').writeAsStringSync('// edited\n');
      expectRefused(bump(['mobile-app']), 'Working tree is not clean');
      git(['checkout', '--', 'sdk/lib/sdk.dart']);

      // Untracked file
      file('mobile-app/lib/stray.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// stray\n');
      expectRefused(bump(['mobile-app']), 'Working tree is not clean');
      file('mobile-app/lib/stray.dart').deleteSync();

      // Existing local tag rolls back version files
      git(['tag', 'wallet-v1.2.0+21']);
      expectRefused(bump(['mobile-app']), 'already exists');
      expect(file('mobile-app/pubspec.yaml').readAsStringSync(), contains('version: 1.2.0+20'));
      git(['tag', '-d', 'wallet-v1.2.0+21']);

      // Existing remote tag rolls back local commit and tag
      git(['tag', 'wallet-v1.2.0+21']);
      git(['push', '-q', 'origin', 'refs/tags/wallet-v1.2.0+21']);
      git(['tag', '-d', 'wallet-v1.2.0+21']);
      expectRefused(bump(['mobile-app']), 'rolled back local commit and tag');
      expect(git(['rev-parse', 'HEAD']), head);
      expect(git(['tag', '--list', 'wallet-v1.2.0+21']), isEmpty);
      expect(file('mobile-app/pubspec.yaml').readAsStringSync(), contains('version: 1.2.0+20'));
      git(['push', '-q', 'origin', ':refs/tags/wallet-v1.2.0+21']);

      // Local main ahead of origin/main
      commit('sdk/lib/ahead.dart', '// ahead\n');
      expectRefused(bump(['mobile-app']), "Local main is not origin's main");
      git(['reset', '-q', '--hard', head]);

      // Non-main branch
      git(['checkout', '-q', '-b', 'feature/x']);
      expectRefused(bump(['mobile-app']), 'Switch to main');
      git(['checkout', '-q', 'main']);

      expect(git(['rev-parse', 'HEAD']), head);
      expect(git(['status', '--porcelain']), isEmpty);
    });
  });

  group('check_build.sh', () {
    setUp(() {
      expectPasses(bump(['mobile-app']));
    });

    test('passes for the tagged commit on origin/main', () => expectPasses(check()));

    test('passes after bumping and editing other apps', () {
      expectPasses(bump(['cold-wallet-app']));
      commit('desktop-app/lib/main.dart', '// desktop\n');
      commit('cold-wallet-app/lib/main.dart', '// cold\n');

      expectPasses(check('mobile-app'));
    });

    test('passes when checked out directly at the tag even after unrelated commits on main', () {
      commit('.github/workflows/ci.yml', '# changed\n');
      git(['push', '-q', 'origin', 'main']);
      expectRefused(check(), '.github/workflows/ci.yml');

      git(['checkout', '-q', 'wallet-v1.2.0+21']);
      expectPasses(check());
    });

    test('works with annotated tags too', () {
      final commitSha = git(['rev-parse', 'HEAD']);
      git(['tag', '-d', 'wallet-v1.2.0+21']);
      git(['push', '-q', 'origin', ':refs/tags/wallet-v1.2.0+21']);
      git(['tag', '-a', 'wallet-v1.2.0+21', '-m', 'Wallet 1.2.0+21', commitSha]);
      git(['push', '-q', 'origin', 'refs/tags/wallet-v1.2.0+21']);

      expectPasses(check());
    });

    test('refuses commits made since in the app or shared packages', () {
      commit('mobile-app/lib/main.dart', '// new\n');
      expectRefused(check(), 'mobile-app/lib/main.dart');

      git(['revert', '--no-edit', 'HEAD']);
      expectPasses(check());

      commit('sdk/lib/sdk.dart', '// new\n');
      expectRefused(check(), 'sdk/lib/sdk.dart');
    });

    test('refuses uncommitted changes and untracked files', () {
      file('sdk/lib/sdk.dart').writeAsStringSync('// edited\n');
      file('mobile-app/lib/new.dart')
        ..createSync(recursive: true)
        ..writeAsStringSync('// new\n');

      final result = check();

      expectRefused(result, 'sdk/lib/sdk.dart');
      expectRefused(result, 'mobile-app/lib/new.dart');
    });

    test('refuses a build number set by hand without a tag', () {
      commit('mobile-app/pubspec.yaml', 'name: some_app\nversion: 1.2.0+22\n');

      expectRefused(check(), 'No tag wallet-v1.2.0+22');
    });

    test('refuses when the tag or commit is not pushed to origin/main', () {
      commit('mobile-app/pubspec.yaml', 'name: some_app\nversion: 1.2.0+22\n');
      git(['tag', 'wallet-v1.2.0+22']);
      expectRefused(check(), 'not on origin/main');

      // Pushing only main without the tag still fails
      git(['push', '-q', 'origin', 'main']);
      expectRefused(check(), 'not pushed to origin');

      git(['push', '-q', 'origin', 'refs/tags/wallet-v1.2.0+22']);
      expectPasses(check());
    });

    test('refuses when the commit was pushed only to a feature branch, not main', () {
      git(['checkout', '-q', '-b', 'feature/test']);
      commit('mobile-app/pubspec.yaml', 'name: some_app\nversion: 1.2.0+22\n');
      git(['tag', 'wallet-v1.2.0+22']);
      git(['push', '-q', 'origin', 'feature/test', 'refs/tags/wallet-v1.2.0+22']);

      expectRefused(check(), 'not on origin/main');
    });
  });
}
