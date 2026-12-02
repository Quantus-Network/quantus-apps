import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// make_appcast.sh writes the Sparkle feed of a DMG release; xmllint reads it
// back as Sparkle would. The notes are a release's, as
// release/draft_desktop_release.sh drafts them: what's new, the marker line,
// then how to install each build.

const _url =
    'https://github.com/Quantus-Network/quantus-apps/releases/download/desktop-v0.1.0%2B3/Quantus-Wallet-0.1.0.dmg';
const _signature = 'pZ2v0yGx0Nw3b3dA3k1Qe9lU8k0Yq6t4z5h9mA1sYbR1qT0wJ2eK8Vn5Lc4XbD7fGh3Jk6Lm9Np2Qr5St8Uv1Ww==';
const _date = 'Tue, 01 Dec 2026 12:00:00 +0000';
const _marker =
    "<!-- Write what's new above this line. The Mac app shows only that part when it offers this update. -->";
const _install = '**Windows:** `Quantus-Wallet-0.1.0-Setup.exe`. Choose More info, then Run anyway.\n';

/// A release's notes: [whatsNew], the marker line, then the install steps.
String _notes(String whatsNew) => '$whatsNew\n$_marker\n\n$_install';

void main() {
  late Directory dir;
  late String notes;

  setUp(() {
    dir = Directory.systemTemp.createTempSync('make-appcast');
    notes = '${dir.path}/notes.md';
    File(notes).writeAsStringSync(_notes('Faster sync.\nFixes the send sheet.\n'));
  });

  tearDown(() => dir.deleteSync(recursive: true));

  Map<String, String> args({
    String version = '0.1.0',
    String build = '3',
    String url = _url,
    String length = '48213377',
    String signature = _signature,
    String date = _date,
  }) => {
    '--version': version,
    '--build': build,
    '--url': url,
    '--length': length,
    '--signature': signature,
    '--notes-file': notes,
    '--date': date,
  };

  ProcessResult makeAppcast(Map<String, String> args) => Process.runSync('sh', [
    'make_appcast.sh',
    for (final entry in args.entries) ...[entry.key, entry.value],
  ]);

  /// What [xpath] finds in [xml], through xmllint.
  String read(String xml, String xpath) {
    final file = File('${dir.path}/appcast.xml')..writeAsStringSync(xml);
    final result = Process.runSync('xmllint', ['--xpath', xpath, file.path]);
    expect(result.exitCode, 0, reason: '$xpath: ${result.stderr}');
    // xmllint ends each answer with a newline of its own.
    final answer = result.stdout as String;
    expect(answer, endsWith('\n'));
    return answer.substring(0, answer.length - 1);
  }

  String element(String xml, String name) => read(xml, 'string(//*[local-name()="$name"])');
  String enclosure(String xml, String attribute) =>
      read(xml, 'string(//*[local-name()="enclosure"]/@*[local-name()="$attribute"])');

  void expectRefused(ProcessResult result) {
    expect(result.exitCode, isNot(0));
    expect(result.stdout, isEmpty);
    expect(result.stderr, isNotEmpty);
  }

  group('make_appcast.sh', () {
    test('writes a feed whose one item is the release', () {
      final result = makeAppcast(args());

      expect(result.exitCode, 0, reason: '${result.stderr}');
      final xml = result.stdout as String;
      final file = File('${dir.path}/feed.xml')..writeAsStringSync(xml);
      expect(Process.runSync('xmllint', ['--noout', file.path]).exitCode, 0);
      expect(read(xml, 'count(//item)'), '1');
      expect(element(xml, 'version'), '3');
      expect(element(xml, 'shortVersionString'), '0.1.0');
      expect(element(xml, 'pubDate'), _date);
      expect(enclosure(xml, 'url'), _url);
      expect(enclosure(xml, 'length'), '48213377');
      expect(enclosure(xml, 'edSignature'), _signature);
      expect(element(xml, 'description'), '<pre>Faster sync.\nFixes the send sheet.\n</pre>');
    });

    test("asks for the macOS version the app's project builds for", () {
      final project = File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      final targets = RegExp(r'MACOSX_DEPLOYMENT_TARGET = ([0-9.]+);').allMatches(project).map((m) => m[1]).toSet();
      expect(targets, hasLength(1), reason: 'one deployment target in the project');

      final result = makeAppcast(args());

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(element(result.stdout as String, 'minimumSystemVersion'), targets.single);
    });

    test('keeps &, <, > and ]]> in the notes as text', () {
      File(notes).writeAsStringSync(_notes('Swap A & B <fast> ]]> done\n'));

      final result = makeAppcast(args());

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(element(result.stdout as String, 'description'), '<pre>Swap A &amp; B &lt;fast&gt; ]]&gt; done\n</pre>');
    });

    test('shows only the notes above the marker line', () {
      final result = makeAppcast(args());

      expect(result.exitCode, 0, reason: '${result.stderr}');
      final description = element(result.stdout as String, 'description');
      expect(description, '<pre>Faster sync.\nFixes the send sheet.\n</pre>');
      expect(result.stdout, isNot(contains('Run anyway')));
      expect(result.stdout, isNot(contains('Write what')));
    });

    test('reads notes with Windows line endings, as GitHub saves them from its editor', () {
      File(notes).writeAsStringSync(_notes('Faster sync.\nFixes the send sheet.\n').replaceAll('\n', '\r\n'));

      final result = makeAppcast(args());

      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(element(result.stdout as String, 'description'), '<pre>Faster sync.\nFixes the send sheet.\n</pre>');
    });

    test('refuses notes without the marker line', () {
      File(notes).writeAsStringSync('Faster sync.\n\n$_install');

      expectRefused(makeAppcast(args()));
    });

    test('refuses notes with nothing above the marker line', () {
      File(notes).writeAsStringSync(_notes(''));
      expectRefused(makeAppcast(args()));

      File(notes).writeAsStringSync(_notes(' \n\t\n'));
      expectRefused(makeAppcast(args()));
    });

    test('refuses a version, build, URL, length, signature or date that is not one', () {
      expectRefused(makeAppcast(args(version: '0.1')));
      expectRefused(makeAppcast(args(version: '0.1.0+3')));
      expectRefused(makeAppcast(args(build: '3a')));
      expectRefused(makeAppcast(args(url: '')));
      expectRefused(makeAppcast(args(url: 'http://example.com/a.dmg')));
      expectRefused(makeAppcast(args(length: '')));
      expectRefused(makeAppcast(args(length: '12kb')));
      expectRefused(makeAppcast(args(signature: '')));
      expectRefused(makeAppcast(args(signature: 'not base64!')));
      expectRefused(makeAppcast(args(date: '')));
    });

    test('refuses notes it cannot read', () {
      File(notes).deleteSync();

      expectRefused(makeAppcast(args()));
    });
  });
}
