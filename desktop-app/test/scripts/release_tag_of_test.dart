import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// release_tag_of.sh, run in a throwaway repository with a local origin: which
// desktop-v tag names the last commit of a merged pull request.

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

  void tag(String name) {
    git(['tag', '-a', name, '-m', name]);
    git(['push', '-q', 'origin', 'refs/tags/$name']);
  }

  ProcessResult releaseTagOf(String sha) =>
      Process.runSync('desktop-app/release_tag_of.sh', [sha], workingDirectory: repo, environment: env);

  void expectRefused(ProcessResult result) {
    expect(result.exitCode, isNot(0));
    expect(result.stdout, isEmpty);
    expect(result.stderr, isNotEmpty);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('release-tag-of');
    repo = '${root.path}/repo';
    env = {'HOME': root.path, 'GIT_CONFIG_GLOBAL': '/dev/null', 'GIT_CONFIG_NOSYSTEM': '1'};
    Directory(repo).createSync();
    git(['init', '-q', '--bare', '${root.path}/origin.git']);
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'Test']);
    git(['config', 'user.email', 'test@example.com']);
    File('$repo/desktop-app/release_tag_of.sh')
      ..createSync(recursive: true)
      ..writeAsStringSync(File('release_tag_of.sh').readAsStringSync());
    Process.runSync('chmod', ['+x', '$repo/desktop-app/release_tag_of.sh']);
    git(['add', '-A']);
    commit('Start');
    git(['remote', 'add', 'origin', '${root.path}/origin.git']);
    git(['push', '-q', 'origin', 'main']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('release_tag_of.sh', () {
    test('prints the desktop-v tag that names the commit', () {
      final sha = commit('Desktop: version 0.1.0+2');
      tag('desktop-v0.1.0+2');

      final result = releaseTagOf(sha);

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect((result.stdout as String).trim(), 'desktop-v0.1.0+2');
    });

    test("after two uploads on one branch, prints the later upload's tag for its commit", () {
      commit('Desktop: version 0.1.0+2');
      tag('desktop-v0.1.0+2');
      final later = commit('Desktop: version 0.1.0+3');
      tag('desktop-v0.1.0+3');

      final result = releaseTagOf(later);

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect((result.stdout as String).trim(), 'desktop-v0.1.0+3');
    });

    test('refuses a commit that no desktop-v tag names, such as one pushed after the upload', () {
      commit('Desktop: version 0.1.0+2');
      tag('desktop-v0.1.0+2');
      final after = commit('A fix pushed after the upload');
      git(['push', '-q', 'origin', 'main']);

      expectRefused(releaseTagOf(after));
    });

    test("ignores the other apps' tags on the commit", () {
      final sha = commit('Wallet: version 1.2.3');
      tag('wallet-v1.2.3');

      expectRefused(releaseTagOf(sha));
    });

    test('refuses a commit that two desktop-v tags name', () {
      final sha = commit('Desktop: version 0.1.0+2');
      tag('desktop-v0.1.0+2');
      tag('desktop-v0.1.0+3');

      expectRefused(releaseTagOf(sha));
    });

    test('refuses a tag that is only here, not on origin', () {
      final sha = commit('Desktop: version 0.1.0+2');
      git(['tag', '-a', 'desktop-v0.1.0+2', '-m', 'local only']);

      expectRefused(releaseTagOf(sha));
    });
  });
}
