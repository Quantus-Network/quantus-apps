import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// release_commit_of.sh, run in a throwaway repository with a local origin:
// the commit a desktop-v tag on origin names.

void main() {
  late Directory root;
  late String repo;
  late Map<String, String> env;

  ProcessResult git(List<String> args) {
    final result = Process.runSync('git', args, workingDirectory: repo, environment: env);
    expect(result.exitCode, 0, reason: 'git ${args.join(' ')}: ${result.stderr}');
    return result;
  }

  String commit(String message) {
    git(['commit', '-q', '--allow-empty', '-m', message]);
    return (git(['rev-parse', 'HEAD']).stdout as String).trim();
  }

  ProcessResult releaseCommitOf(String tag) =>
      Process.runSync('desktop-app/release_commit_of.sh', [tag], workingDirectory: repo, environment: env);

  void expectRefused(ProcessResult result) {
    expect(result.exitCode, isNot(0));
    expect(result.stdout, isEmpty);
    expect(result.stderr, isNotEmpty);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('release-commit-of');
    repo = '${root.path}/repo';
    env = {
      'HOME': root.path,
      'PATH': Platform.environment['PATH']!,
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_CONFIG_NOSYSTEM': '1',
    };
    Directory(repo).createSync();
    git(['init', '-q', '--bare', '${root.path}/origin.git']);
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'Test']);
    git(['config', 'user.email', 'test@example.com']);
    File('$repo/desktop-app/release_commit_of.sh')
      ..createSync(recursive: true)
      ..writeAsStringSync(File('release_commit_of.sh').readAsStringSync());
    Process.runSync('chmod', ['+x', '$repo/desktop-app/release_commit_of.sh']);
    git(['add', '-A']);
    commit('Start');
    git(['remote', 'add', 'origin', '${root.path}/origin.git']);
    git(['push', '-q', 'origin', 'main']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('release_commit_of.sh', () {
    test('prints the commit that the tag on origin names, not the tag itself', () {
      final sha = commit('Desktop: version 0.1.0+3');
      git(['tag', '-a', 'desktop-v0.1.0+3', '-m', 'Quantus Wallet 0.1.0+3']);
      git(['push', '-q', 'origin', 'refs/tags/desktop-v0.1.0+3']);
      commit('Later work');

      final result = releaseCommitOf('desktop-v0.1.0+3');

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect((result.stdout as String).trim(), sha);
    });

    test('prints the commit of a tag made without a message', () {
      final sha = commit('Desktop: version 0.1.0+3');
      git(['tag', 'desktop-v0.1.0+3']);
      git(['push', '-q', 'origin', 'refs/tags/desktop-v0.1.0+3']);

      final result = releaseCommitOf('desktop-v0.1.0+3');

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect((result.stdout as String).trim(), sha);
    });

    test('tells a tag from a longer one that starts the same', () {
      final sha = commit('Desktop: version 0.1.0+3');
      git(['tag', '-a', 'desktop-v0.1.0+3', '-m', 'Quantus Wallet 0.1.0+3']);
      commit('Desktop: version 0.1.0+30');
      git(['tag', '-a', 'desktop-v0.1.0+30', '-m', 'Quantus Wallet 0.1.0+30']);
      git(['push', '-q', 'origin', 'refs/tags/desktop-v0.1.0+3', 'refs/tags/desktop-v0.1.0+30']);

      final result = releaseCommitOf('desktop-v0.1.0+3');

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect((result.stdout as String).trim(), sha);
    });

    test('refuses a tag that is only here, not on origin', () {
      commit('Desktop: version 0.1.0+3');
      git(['tag', '-a', 'desktop-v0.1.0+3', '-m', 'local only']);

      expectRefused(releaseCommitOf('desktop-v0.1.0+3'));
    });

    test('refuses a name that is not desktop-vX.Y.Z+N', () {
      final sha = commit('Wallet: version 1.2.3+4');
      git(['tag', '-a', 'wallet-v1.2.3+4', '-m', 'Wallet']);
      git(['push', '-q', 'origin', 'refs/tags/wallet-v1.2.3+4', 'main']);

      expectRefused(releaseCommitOf('wallet-v1.2.3+4'));
      expectRefused(releaseCommitOf('desktop-v0.1.0'));
      expectRefused(releaseCommitOf('desktop-v*'));
      expectRefused(releaseCommitOf('main'));
      expectRefused(releaseCommitOf(sha));
    });
  });
}
