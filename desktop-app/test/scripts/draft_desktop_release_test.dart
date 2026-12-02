import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// release/draft_desktop_release.sh, with a stand-in gh on PATH: the draft
// GitHub Release of a desktop version, from the folder holding its files.

const _tag = 'desktop-v0.1.0+3';
const _dmg = 'Quantus-Wallet-0.1.0.dmg';
const _exe = 'Quantus-Wallet-0.1.0-Setup.exe';
const _deb = 'quantus-wallet_0.1.0+3_amd64.deb';
const _rpm = 'quantus-wallet-0.1.0-3.x86_64.rpm';
const _builds = [_dmg, _exe, _deb, _rpm];
const _files = [..._builds, 'SHA256SUMS', 'SHA256SUMS.asc'];

// The line make_appcast.sh cuts the notes at.
const _marker =
    "<!-- Write what's new above this line. The Mac app shows only that part when it offers this update. -->";

// A GitHub with at most one release, kept in $LOG:
//   release.draft  true or false, once the release exists
//   release.notes  its notes
//   assets/<name>  sha256:<digest> of the file as GitHub holds it
// Each call is written to gh.log. `release view` answers through the real jq,
// so the script's --jq expressions are run too. A name in $LOG/corrupt is a
// file GitHub holds with other bytes; $LOG/down is GitHub not answering.
const _gh = r'''#!/bin/bash
set -eu
echo "gh $*" >> "$LOG/gh.log"
[ ! -f "$LOG/down" ] || { echo "HTTP 503: Service Unavailable" >&2; exit 1; }
command="$1 $2"
shift 3

hold() {
  local name digest
  name=$(basename "$1")
  digest=$(sha256sum < "$1" | cut -d' ' -f1)
  if [ -f "$LOG/corrupt" ] && [ "$(cat "$LOG/corrupt")" = "$name" ]; then
    digest=0000000000000000000000000000000000000000000000000000000000000000
  fi
  mkdir -p "$LOG/assets"
  echo "sha256:$digest" > "$LOG/assets/$name"
}

case "$command" in
  "release view")
    [ -f "$LOG/release.draft" ] || { echo "release not found" >&2; exit 1; }
    json=""
    jq=""
    while [ $# -gt 0 ]; do
      case "$1" in
        --json) json=$2; shift ;;
        --jq) jq=$2; shift ;;
      esac
      shift
    done
    case "$json" in
      isDraft) printf '{"isDraft":%s}\n' "$(cat "$LOG/release.draft")" | jq -r "$jq" ;;
      assets)
        for asset in "$LOG"/assets/*; do
          [ -f "$asset" ] || continue
          printf '{"name":"%s","digest":"%s"}\n' "$(basename "$asset")" "$(cat "$asset")"
        done | jq -s '{assets: .}' | jq -r "$jq"
        ;;
      *) echo "unknown --json $json" >&2; exit 1 ;;
    esac
    ;;
  "release create")
    [ ! -f "$LOG/release.draft" ] || { echo "a release with the same tag name already exists" >&2; exit 1; }
    draft=false
    while [ $# -gt 0 ]; do
      case "$1" in
        --draft) draft=true ;;
        --notes-file) cp "$2" "$LOG/release.notes"; shift ;;
        --title) shift ;;
        --*) ;;
        *) hold "$1" ;;
      esac
      shift
    done
    echo "$draft" > "$LOG/release.draft"
    ;;
  "release upload")
    [ -f "$LOG/release.draft" ] || { echo "release not found" >&2; exit 1; }
    clobber=false
    for arg in "$@"; do [ "$arg" != --clobber ] || clobber=true; done
    for arg in "$@"; do
      case "$arg" in
        --*) ;;
        *)
          if [ -f "$LOG/assets/$(basename "$arg")" ] && [ "$clobber" = false ]; then
            echo "asset under the same name already exists" >&2
            exit 1
          fi
          hold "$arg"
          ;;
      esac
    done
    ;;
  *) echo "unknown gh $command" >&2; exit 1 ;;
esac
''';

void main() {
  late Directory root;
  late String dir;
  late String log;
  late Map<String, String> env;

  void writeSums({List<String> of = _builds}) {
    final sorted = [...of]..sort();
    final sums = Process.runSync('sha256sum', ['--', ...sorted], workingDirectory: dir);
    expect(sums.exitCode, 0, reason: '${sums.stderr}');
    File('$dir/SHA256SUMS').writeAsStringSync(sums.stdout as String);
  }

  ProcessResult draft({String tag = _tag}) =>
      Process.runSync('bash', ['release/draft_desktop_release.sh', tag, dir], environment: env);

  List<String> ghCalls() {
    final file = File('$log/gh.log');
    return file.existsSync() ? file.readAsLinesSync() : [];
  }

  List<String> ghCallsOf(String command) => ghCalls().where((call) => call.startsWith('gh $command ')).toList();

  String notes() => File('$log/release.notes').readAsStringSync();

  /// A release GitHub already has, holding [files] with bytes of its own.
  void existingRelease({required bool draft, String notes = '', List<String> files = _files}) {
    File('$log/release.draft').writeAsStringSync('$draft\n');
    File('$log/release.notes').writeAsStringSync(notes);
    for (final name in files) {
      File('$log/assets/$name')
        ..createSync(recursive: true)
        ..writeAsStringSync('sha256:${'1' * 64}\n');
    }
  }

  void expectDrafted(ProcessResult result) => expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');

  void expectRefused(ProcessResult result) {
    expect(result.exitCode, isNot(0), reason: '${result.stdout}');
    expect(result.stderr, isNotEmpty);
  }

  /// Refused before anything was asked of GitHub.
  void expectRefusedUnasked(ProcessResult result) {
    expectRefused(result);
    expect(ghCalls(), isEmpty);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('draft-desktop-release');
    dir = '${root.path}/release';
    log = '${root.path}/log';
    Directory(dir).createSync();
    Directory(log).createSync();
    final gh = File('${root.path}/bin/gh')
      ..createSync(recursive: true)
      ..writeAsStringSync(_gh);
    Process.runSync('chmod', ['+x', gh.path]);
    env = {'PATH': '${root.path}/bin:${Platform.environment['PATH']}', 'HOME': root.path, 'LOG': log};

    for (final name in _builds) {
      File('$dir/$name').writeAsStringSync('the bytes of $name\n');
    }
    writeSums();
    File('$dir/SHA256SUMS.asc').writeAsStringSync('-----BEGIN PGP SIGNATURE-----\n');
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('draft_desktop_release.sh', () {
    test("drafts the tag's release with its four builds, SHA256SUMS and the signature", () {
      expectDrafted(draft());

      final create = ghCallsOf('release create').single;
      expect(create, startsWith('gh release create $_tag '));
      expect(create, contains(' --verify-tag '));
      expect(create, contains(' --draft '));
      expect(create, contains(' --latest=false '));
      expect(create, contains(' --title Quantus Desktop Wallet 0.1.0+3 '));
      for (final name in _files) {
        expect(create, contains(' $dir/$name'), reason: name);
      }
      expect(ghCallsOf('release upload'), isEmpty);
      expect(File('$log/release.draft').readAsStringSync().trim(), 'true');
      expect(Directory('$log/assets').listSync().map((file) => file.uri.pathSegments.last).toSet(), _files.toSet());
    });

    for (final missing in _builds) {
      test('refuses a folder without $missing', () {
        File('$dir/$missing').deleteSync();
        writeSums(of: _builds.where((name) => name != missing).toList());

        expectRefusedUnasked(draft());
      });
    }

    test('refuses a build named for another version', () {
      const other = 'quantus-wallet_0.1.0+2_amd64.deb';
      File('$dir/$_deb').renameSync('$dir/$other');
      writeSums(of: [_dmg, _exe, other, _rpm]);

      expectRefusedUnasked(draft());
    });

    test('refuses a folder holding anything else', () {
      File('$dir/build-info.txt').writeAsStringSync('extra\n');
      expectRefusedUnasked(draft());

      File('$dir/build-info.txt').deleteSync();
      Directory('$dir/logs').createSync();
      expectRefusedUnasked(draft());
    });

    test('refuses without SHA256SUMS or its signature', () {
      File('$dir/SHA256SUMS.asc').renameSync('${root.path}/asc');
      expectRefusedUnasked(draft());

      File('${root.path}/asc').renameSync('$dir/SHA256SUMS.asc');
      File('$dir/SHA256SUMS').deleteSync();
      expectRefusedUnasked(draft());
    });

    test('refuses a SHA256SUMS that does not list exactly the four builds as they are', () {
      final sums = File('$dir/SHA256SUMS');
      final listed = sums.readAsLinesSync();

      sums.writeAsStringSync('${listed.skip(1).join('\n')}\n');
      expectRefusedUnasked(draft());

      sums.writeAsStringSync('${listed.join('\n')}\n${'a' * 64}  notes.txt\n');
      expectRefusedUnasked(draft());

      sums.writeAsStringSync('${listed.join('\n')}\n${listed.first}\n');
      expectRefusedUnasked(draft());

      sums.writeAsStringSync('${listed.join('\n')}\n');
      File('$dir/$_dmg').writeAsStringSync('other bytes\n');
      expectRefusedUnasked(draft());
    });

    test('refuses a tag that is not desktop-vX.Y.Z+N', () {
      for (final tag in ['desktop-v0.1.0', 'v0.1.0+3', 'wallet-v0.1.0+3', 'desktop-v0.1+3', 'desktop-v0.1.0+3-rc']) {
        expectRefusedUnasked(draft(tag: tag));
      }
    });

    test('with the draft there already, replaces its six files and keeps its notes', () {
      existingRelease(draft: true, notes: 'Written by hand.\n');

      expectDrafted(draft());

      expect(ghCallsOf('release create'), isEmpty);
      final upload = ghCallsOf('release upload').single;
      expect(upload, startsWith('gh release upload $_tag '));
      expect(upload, contains(' --clobber'));
      for (final name in _files) {
        expect(upload, contains(' $dir/$name'), reason: name);
      }
      expect(notes(), 'Written by hand.\n');
    });

    test('refuses a release that is already published', () {
      existingRelease(draft: false);

      expectRefused(draft());

      expect(ghCallsOf('release create'), isEmpty);
      expect(ghCallsOf('release upload'), isEmpty);
    });

    test('fails when the release cannot be looked up, and drafts nothing', () {
      File('$log/down').writeAsStringSync('');

      expectRefused(draft());

      expect(ghCallsOf('release create'), isEmpty);
      expect(ghCallsOf('release upload'), isEmpty);
    });

    test("fails when GitHub's copy of a file differs from the one in the folder", () {
      File('$log/corrupt').writeAsStringSync(_exe);

      final result = draft();

      expectRefused(result);
      expect(result.stderr, contains(_exe));
    });

    test('fails when the draft holds a file that is not of this release', () {
      existingRelease(draft: true, files: [..._files, 'Quantus-Wallet-0.0.9.dmg']);

      final result = draft();

      expectRefused(result);
      expect(result.stderr, contains('Quantus-Wallet-0.0.9.dmg'));
    });

    test("the notes leave what's new to be written above the marker, then say how to install each build", () {
      expectDrafted(draft());

      final lines = notes().split('\n');
      expect(lines.first, _marker);
      final below = lines.skip(1).join('\n');
      for (final name in _builds) {
        expect(below, contains(name), reason: name);
      }
      expect(below, contains('More info'));
      expect(below, contains('Run anyway'));
      expect(below, contains('sudo apt install ./$_deb'));
      expect(below, contains('sudo dnf install ./$_rpm'));
      expect(
        below,
        contains('https://github.com/Quantus-Network/quantus-apps/blob/main/desktop-app/release/README.md'),
      );
    });

    test("the notes ask for the macOS version the app's project builds for", () {
      final project = File('macos/Runner.xcodeproj/project.pbxproj').readAsStringSync();
      final target = RegExp(r'MACOSX_DEPLOYMENT_TARGET = ([0-9]+)\.0;').firstMatch(project)![1];

      expectDrafted(draft());

      expect(notes(), contains('macOS $target or later'));
    });

    test("make_appcast.sh refuses the notes as drafted, and takes them once what's new is written", () {
      expectDrafted(draft());
      final drafted = notes();
      ProcessResult makeAppcast(String notes) {
        final file = File('${root.path}/notes.md')..writeAsStringSync(notes);
        return Process.runSync('sh', [
          'make_appcast.sh',
          '--version',
          '0.1.0',
          '--build',
          '3',
          '--url',
          'https://github.com/Quantus-Network/quantus-apps/releases/download/desktop-v0.1.0%2B3/$_dmg',
          '--length',
          '48213377',
          '--signature',
          'pZ2v0yGx0Nw3b3dA3k1Qe9lU8k0Yq6t4z5h9mA1sYbR1qT0wJ2eK8Vn5Lc4XbD7fGh3Jk6Lm9Np2Qr5St8Uv1Ww==',
          '--notes-file',
          file.path,
          '--date',
          'Tue, 01 Dec 2026 12:00:00 +0000',
        ]);
      }

      final asDrafted = makeAppcast(drafted);
      expect(asDrafted.exitCode, isNot(0));
      expect(asDrafted.stdout, isEmpty);

      final written = makeAppcast('Faster sync.\n\n$drafted');
      expect(written.exitCode, 0, reason: '${written.stderr}');
      expect(written.stdout, contains('<description>&lt;pre&gt;Faster sync.\n&lt;/pre&gt;</description>'));
      expect(written.stdout, isNot(contains(_exe)));
    });
  });
}
