import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// push_appcast.sh, run in a throwaway repository with a local origin: the
// Sparkle feed committed to origin's branch desktop-appcast. The feeds are
// the ones make_appcast.sh writes.

const _branch = 'refs/heads/desktop-appcast';
// The line make_appcast.sh cuts a release's notes at.
const _marker =
    "<!-- Write what's new above this line. The Mac app shows only that part when it offers this update. -->";

void main() {
  late Directory root;
  late String repo;
  late String origin;
  late Map<String, String> env;

  ProcessResult git(List<String> args, {String? gitDir}) {
    final result = Process.runSync(
      'git',
      [if (gitDir != null) '--git-dir=$gitDir', ...args],
      workingDirectory: repo,
      environment: env,
    );
    expect(result.exitCode, 0, reason: 'git ${args.join(' ')}: ${result.stderr}');
    return result;
  }

  String inOrigin(List<String> args) => (git(args, gitDir: origin).stdout as String).trim();

  /// The commit origin's feed branch is at, or null when origin has no such
  /// branch.
  String? feedCommit() {
    final found = Process.runSync('git', ['--git-dir=$origin', 'rev-parse', '--verify', '--quiet', _branch]);
    return found.exitCode == 0 ? (found.stdout as String).trim() : null;
  }

  /// A feed for [build], as make_appcast.sh writes it, in a file.
  String feed({required String build, String version = '0.1.0', String notes = 'Faster sync.\n'}) {
    final notesFile = File('${root.path}/notes-$build.md')..writeAsStringSync('$notes\n$_marker\n');
    final made = Process.runSync('sh', [
      'make_appcast.sh',
      '--version',
      version,
      '--build',
      build,
      '--url',
      'https://github.com/Quantus-Network/quantus-apps/releases/download/desktop-v$version%2B$build/Quantus-Wallet-$version.dmg',
      '--length',
      '48213377',
      '--signature',
      'pZ2v0yGx0Nw3b3dA3k1Qe9lU8k0Yq6t4z5h9mA1sYbR1qT0wJ2eK8Vn5Lc4XbD7fGh3Jk6Lm9Np2Qr5St8Uv1Ww==',
      '--notes-file',
      notesFile.path,
      '--date',
      'Tue, 01 Dec 2026 12:00:00 +0000',
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    final file = File('${root.path}/appcast-$build-${notes.hashCode}.xml')..writeAsStringSync(made.stdout as String);
    return file.path;
  }

  ProcessResult pushAppcast(String file) =>
      Process.runSync('desktop-app/push_appcast.sh', [file], workingDirectory: repo, environment: env);

  void expectPushed(ProcessResult result) => expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');

  void expectRefused(ProcessResult result) {
    expect(result.exitCode, isNot(0), reason: '${result.stdout}');
    expect(result.stderr, isNotEmpty);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('push-appcast');
    repo = '${root.path}/repo';
    origin = '${root.path}/origin.git';
    env = {
      'HOME': root.path,
      'PATH': Platform.environment['PATH']!,
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_CONFIG_NOSYSTEM': '1',
    };
    Directory(repo).createSync();
    git(['init', '-q', '--bare', origin]);
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'Test']);
    git(['config', 'user.email', 'test@example.com']);
    File('$repo/desktop-app/push_appcast.sh')
      ..createSync(recursive: true)
      ..writeAsStringSync(File('push_appcast.sh').readAsStringSync());
    Process.runSync('chmod', ['+x', '$repo/desktop-app/push_appcast.sh']);
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'Start']);
    git(['remote', 'add', 'origin', origin]);
    git(['push', '-q', 'origin', 'main']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('push_appcast.sh', () {
    test('with no feed branch on origin, creates it holding only appcast.xml', () {
      final file = feed(build: '3');

      expectPushed(pushAppcast(file));

      expect(feedCommit(), isNotNull);
      expect(inOrigin(['ls-tree', '-r', '--name-only', _branch]), 'appcast.xml');
      expect(git(['show', '$_branch:appcast.xml'], gitDir: origin).stdout, File(file).readAsStringSync());
      expect(inOrigin(['rev-list', '--count', _branch]), '1');
    });

    test('with the feed branch there, adds one commit that replaces the file and keeps the earlier ones', () {
      expectPushed(pushAppcast(feed(build: '3')));
      final first = feedCommit()!;
      final file = feed(build: '4');

      expectPushed(pushAppcast(file));

      expect(inOrigin(['rev-list', '--count', _branch]), '2');
      expect(inOrigin(['rev-parse', '$_branch^']), first);
      expect(inOrigin(['ls-tree', '-r', '--name-only', _branch]), 'appcast.xml');
      expect(git(['show', '$_branch:appcast.xml'], gitDir: origin).stdout, File(file).readAsStringSync());
    });

    test('refuses a feed whose build is older than the one the branch offers', () {
      expectPushed(pushAppcast(feed(build: '4')));
      final offered = feedCommit();

      expectRefused(pushAppcast(feed(build: '3')));

      expect(feedCommit(), offered);
    });

    test('offers the same build again with other notes, as when its feed is written again', () {
      expectPushed(pushAppcast(feed(build: '3')));
      final first = feedCommit()!;
      final file = feed(build: '3', notes: 'Faster sync, said better.\n');

      expectPushed(pushAppcast(file));

      expect(inOrigin(['rev-parse', '$_branch^']), first);
      expect(git(['show', '$_branch:appcast.xml'], gitDir: origin).stdout, File(file).readAsStringSync());
    });

    test('pushing the feed the branch already holds succeeds and changes nothing', () {
      final file = feed(build: '3');
      expectPushed(pushAppcast(file));
      final offered = feedCommit();

      expectPushed(pushAppcast(file));

      expect(feedCommit(), offered);
    });

    test('leaves the checkout it runs from as it was', () {
      final head = (git(['rev-parse', 'HEAD']).stdout as String).trim();

      expectPushed(pushAppcast(feed(build: '3')));
      expectPushed(pushAppcast(feed(build: '4')));

      expect((git(['rev-parse', 'HEAD']).stdout as String).trim(), head);
      expect((git(['branch', '--show-current']).stdout as String).trim(), 'main');
      expect(git(['status', '--porcelain']).stdout, isEmpty);
      expect((git(['branch', '--list', '--format=%(refname:short)']).stdout as String).trim(), 'main');
    });

    test('refuses a file that is not a feed, and a missing one', () {
      String file(String name, String text) => (File('${root.path}/$name')..writeAsStringSync(text)).path;
      String item(String inside) =>
          '<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><item>$inside</item></channel></rss>\n';
      const name = '<sparkle:shortVersionString>0.1.0</sparkle:shortVersionString>';

      expectRefused(pushAppcast(file('not-xml.xml', 'Faster sync.\n')));
      expectRefused(pushAppcast(file('no-build.xml', item(name))));
      expectRefused(pushAppcast(file('build-not-a-number.xml', item('<sparkle:version>3a</sparkle:version>$name'))));
      expectRefused(pushAppcast(file('no-version-name.xml', item('<sparkle:version>3</sparkle:version>'))));
      expectRefused(pushAppcast('${root.path}/missing.xml'));

      expect(feedCommit(), isNull);
    });

    test('refuses when the feed branch on origin holds no appcast.xml', () {
      git(['push', '-q', 'origin', 'main:$_branch']);
      final before = feedCommit();

      expectRefused(pushAppcast(feed(build: '3')));

      expect(feedCommit(), before);
    });
  });
}
