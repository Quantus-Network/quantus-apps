import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

// build_macos_dmg.sh, run in a throwaway repository holding the real Xcode
// project file, Info.plist and entitlements. flutter, pod, xcodebuild,
// security, codesign, hdiutil, xcrun and spctl are stand-ins on PATH that
// write each call to calls.log; git, PlistBuddy, perl and plutil are real.

const _uuid = '11111111-2222-3333-4444-555555555555';
const _dmg = 'desktop-app/build/macos/dmg/Quantus-Wallet-0.1.0.dmg';

String _profile({String appId = '8BRRAHLVW5.com.quantus.desktop-wallet', bool push = true, bool developerId = true}) =>
    '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>Name</key>
	<string>Quantus Desktop Developer ID</string>
	<key>UUID</key>
	<string>$_uuid</string>
	${developerId ? '<key>ProvisionsAllDevices</key>\n\t<true/>' : '<key>ProvisionedDevices</key>\n\t<array><string>00000000-0000000000000000</string></array>'}
	<key>Entitlements</key>
	<dict>
		<key>com.apple.application-identifier</key>
		<string>$appId</string>
		${push ? '<key>com.apple.developer.aps-environment</key>\n\t\t<string>production</string>' : ''}
		<key>com.apple.developer.team-identifier</key>
		<string>8BRRAHLVW5</string>
	</dict>
</dict>
</plist>
''';

const _identities =
    '''  1) 0123456789ABCDEF0123456789ABCDEF01234567 "Developer ID Application: Quantus Labs LLC (8BRRAHLVW5)"
     1 valid identities found
''';
const _otherTeamIdentities =
    '''  1) 0123456789ABCDEF0123456789ABCDEF01234567 "Developer ID Application: Someone Else (ZZZZZZZZZZ)"
     1 valid identities found
''';

const _appRuns = '#!/bin/sh\nexec sleep 30\n';
const _appQuits = '#!/bin/sh\necho "quit at launch" >&2\nexit 1\n';
const _accepted = '{"id":"abc","status":"Accepted","message":"Processing complete"}';
const _invalid = '{"id":"abc","status":"Invalid","message":"Processing complete"}';

const _stubs = {
  'flutter': r'''#!/bin/sh
echo "flutter $*" >> "$LOG/calls.log"
''',
  'pod': r'''#!/bin/sh
echo "pod $* in $(basename "$PWD") QUANTUS_SPARKLE=${QUANTUS_SPARKLE:-}" >> "$LOG/calls.log"
''',
  'xcodebuild': r'''#!/bin/sh
echo "xcodebuild $*" >> "$LOG/calls.log"
case " $* " in
  *" archive "*)
    cp macos/Runner.xcodeproj/project.pbxproj "$LOG/archive.pbxproj"
    cp macos/Runner/Info.plist "$LOG/archive-Info.plist"
    ent=$(sed -n 's/.*CODE_SIGN_ENTITLEMENTS = "\(.*\)";/\1/p' macos/Runner.xcodeproj/project.pbxproj | head -n 1)
    if [ -n "$ent" ]; then cp "$ent" "$LOG/archive.entitlements"; fi
    ;;
esac
while [ $# -gt 0 ]; do
  case "$1" in
    -exportOptionsPlist) cp "$2" "$LOG/export-options.plist" ;;
    -exportPath)
      app="$2/Quantus Wallet.app"
      mkdir -p "$app/Contents/MacOS"
      touch "$app/Contents/embedded.provisionprofile"
      if [ ! -f "$LOG/no-sparkle" ]; then mkdir -p "$app/Contents/Frameworks/Sparkle.framework"; fi
      cp "$LOG/app" "$app/Contents/MacOS/Quantus Wallet"
      chmod +x "$app/Contents/MacOS/Quantus Wallet"
      ;;
  esac
  shift
done
''',
  'security': r'''#!/bin/sh
echo "security $*" >> "$LOG/calls.log"
case "$1" in
  cms) cat "$4" ;;
  find-identity) cat "$LOG/identities" ;;
  *) exit 1 ;;
esac
''',
  'codesign': r'''#!/bin/sh
echo "codesign $*" >> "$LOG/calls.log"
''',
  'hdiutil': r'''#!/bin/sh
echo "hdiutil $*" >> "$LOG/calls.log"
while [ $# -gt 1 ]; do
  if [ "$1" = -srcfolder ]; then
    for f in "$2"/*; do
      if [ -L "$f" ]; then echo "$(basename "$f") -> $(readlink "$f")"; else basename "$f"; fi
    done > "$LOG/dmg-contents"
  fi
  shift
done
touch "$1"
''',
  'xcrun': r'''#!/bin/sh
echo "xcrun $*" >> "$LOG/calls.log"
if [ "$1 $2" = "notarytool submit" ]; then cat "$LOG/notary-result"; fi
''',
  'spctl': r'''#!/bin/sh
echo "spctl $*" >> "$LOG/calls.log"
''',
};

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

  String writeProfile(String name, String content) {
    final path = '${root.path}/profiles/$name.provisionprofile';
    File(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    return path;
  }

  ProcessResult build([List<String>? args]) => Process.runSync(
    'desktop-app/build_macos_dmg.sh',
    args ?? ['--profile', writeProfile('developer-id', _profile()), '--notary-profile', 'quantus-notary'],
    workingDirectory: repo,
    environment: env,
  );

  List<String> calls() {
    final file = File('$log/calls.log');
    return file.existsSync() ? file.readAsLinesSync() : [];
  }

  bool built() => calls().any((call) => call.startsWith('flutter ') || call.startsWith('xcodebuild '));

  String plistValue(String path, String key) {
    final result = Process.runSync('/usr/libexec/PlistBuddy', ['-c', 'Print :$key', path]);
    expect(result.exitCode, 0, reason: '$key in $path: ${result.stderr}');
    return (result.stdout as String).trim();
  }

  /// The commit and the changed tracked files, the project file's and
  /// Info.plist's text included.
  Map<String, String> state() => {
    'head': gitOut(['rev-parse', 'HEAD']),
    'changes': gitOut(['status', '--porcelain', '--untracked-files=no']),
    'project': File('$repo/desktop-app/macos/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
    'infoPlist': File('$repo/desktop-app/macos/Runner/Info.plist').readAsStringSync(),
  };

  void expectRefusedBeforeBuilding(ProcessResult result) {
    expect(result.exitCode, isNot(0));
    expect(result.stderr, isNotEmpty);
    expect(built(), isFalse, reason: calls().join('\n'));
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('build-macos-dmg');
    repo = '${root.path}/repo';
    log = '${root.path}/log';
    Directory(log).createSync();
    final bin = '${root.path}/bin';
    _stubs.forEach((tool, script) => writeExecutable('$bin/$tool', script));
    File('$log/identities').writeAsStringSync(_identities);
    File('$log/app').writeAsStringSync(_appRuns);
    File('$log/notary-result').writeAsStringSync(_accepted);
    env = {
      'PATH': '$bin:${Platform.environment['PATH']}',
      'HOME': root.path,
      'LOG': log,
      'GIT_CONFIG_GLOBAL': '/dev/null',
      'GIT_CONFIG_NOSYSTEM': '1',
    };

    Directory(repo).createSync();
    git(['init', '-q', '-b', 'main']);
    git(['config', 'user.name', 'Test']);
    git(['config', 'user.email', 'test@example.com']);
    copyIn('build_macos_dmg.sh', 'desktop-app/build_macos_dmg.sh');
    copyIn('macos/Runner/Release.entitlements', 'desktop-app/macos/Runner/Release.entitlements');
    copyIn('macos/Runner.xcodeproj/project.pbxproj', 'desktop-app/macos/Runner.xcodeproj/project.pbxproj');
    copyIn('macos/Runner/Info.plist', 'desktop-app/macos/Runner/Info.plist');
    Process.runSync('chmod', ['+x', '$repo/desktop-app/build_macos_dmg.sh']);
    File('$repo/desktop-app/pubspec.yaml').writeAsStringSync('name: some_app\nversion: 0.1.0+3\n');
    git(['add', '-A']);
    git(['commit', '-q', '-m', 'Start']);
  });

  tearDown(() => root.deleteSync(recursive: true));

  group('build_macos_dmg.sh', skip: Platform.isMacOS ? false : 'needs macOS (PlistBuddy, plutil)', () {
    test('refuses uncommitted changes and builds nothing', () {
      File(
        '$repo/desktop-app/macos/Runner.xcodeproj/project.pbxproj',
      ).writeAsStringSync('// edited\n', mode: FileMode.append);
      final before = state();

      final result = build();

      expectRefusedBeforeBuilding(result);
      expect(state(), before);
    });

    test('refuses to start without --profile or --notary-profile', () {
      final profile = writeProfile('developer-id', _profile());
      expectRefusedBeforeBuilding(build(['--notary-profile', 'quantus-notary']));
      expectRefusedBeforeBuilding(build(['--profile', profile]));
    });

    test('refuses a profile for another bundle ID', () {
      final profile = writeProfile('other-app', _profile(appId: '8BRRAHLVW5.com.quantus.miner'));
      expectRefusedBeforeBuilding(build(['--profile', profile, '--notary-profile', 'quantus-notary']));
    });

    test('refuses a profile without push', () {
      final profile = writeProfile('no-push', _profile(push: false));
      expectRefusedBeforeBuilding(build(['--profile', profile, '--notary-profile', 'quantus-notary']));
    });

    test('refuses a profile that is not Developer ID', () {
      final profile = writeProfile('development', _profile(developerId: false));
      expectRefusedBeforeBuilding(build(['--profile', profile, '--notary-profile', 'quantus-notary']));
    });

    test("refuses when the keychain has no Developer ID Application certificate of the app's team", () {
      File('$log/identities').writeAsStringSync(_otherTeamIdentities);
      expectRefusedBeforeBuilding(build());
    });

    test('builds for mainnet', () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final flutterCalls = calls().where((call) => call.startsWith('flutter '));
      expect(flutterCalls, contains(startsWith('flutter build macos --release --config-only')));
      expect(flutterCalls.where((call) => call.contains('RUN_ON_TESTNET')), isEmpty);
    });

    test('archives Runner signed manually for Developer ID, with production push and hardened runtime', () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final archive = calls().singleWhere((call) => call.startsWith('xcodebuild ') && call.endsWith(' archive'));
      expect(archive, contains('ENABLE_HARDENED_RUNTIME=YES'));
      final project = File('$log/archive.pbxproj').readAsStringSync();
      final start = project.indexOf('33CC10FD2044A3C60003C045 /* Release */ = {');
      final runnerRelease = project.substring(start, project.indexOf('name = Release;', start));
      expect(runnerRelease, contains('CODE_SIGN_STYLE = Manual;'));
      expect(runnerRelease, contains('CODE_SIGN_IDENTITY = "Developer ID Application";'));
      expect(runnerRelease, contains('PROVISIONING_PROFILE_SPECIFIER = $_uuid;'));
      expect(runnerRelease, contains('DEVELOPMENT_TEAM = 8BRRAHLVW5;'));
      final entitlements = '$log/archive.entitlements';
      expect(plistValue(entitlements, 'com.apple.developer.aps-environment'), 'production');
      expect(plistValue(entitlements, 'com.apple.security.app-sandbox'), 'true');
    });

    test('exports for Developer ID with the profile', () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final options = '$log/export-options.plist';
      expect(plistValue(options, 'method'), 'developer-id');
      expect(plistValue(options, 'signingStyle'), 'manual');
      expect(plistValue(options, 'teamID'), '8BRRAHLVW5');
      expect(plistValue(options, 'signingCertificate'), 'Developer ID Application');
      expect(plistValue(options, 'provisioningProfiles:com.quantus.desktop-wallet'), _uuid);
    });

    test('fails and makes no DMG when the exported app quits at launch', () {
      File('$log/app').writeAsStringSync(_appQuits);

      final result = build();

      expect(result.exitCode, isNot(0));
      expect(calls().where((call) => call.startsWith('hdiutil ')), isEmpty);
      expect(File('$repo/$_dmg').existsSync(), isFalse);
    });

    test('makes Quantus-Wallet-<version>.dmg from the app and an Applications link', () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      expect(File('$repo/$_dmg').existsSync(), isTrue);
      expect(
        File('$log/dmg-contents').readAsLinesSync(),
        unorderedEquals(['Applications -> /Applications', 'Quantus Wallet.app']),
      );
    });

    test('signs, notarizes, staples and checks the DMG, in that order', () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final all = calls();
      int indexOf(bool Function(String) match) {
        final index = all.indexWhere(match);
        expect(index, isNot(-1), reason: all.join('\n'));
        return index;
      }

      final sign = indexOf((call) => call.startsWith('codesign ') && call.endsWith('Quantus-Wallet-0.1.0.dmg'));
      final notarize = indexOf((call) => call.startsWith('xcrun notarytool submit'));
      final staple = indexOf((call) => call.startsWith('xcrun stapler staple'));
      final check = indexOf((call) => call.startsWith('spctl ') && call.endsWith('Quantus-Wallet-0.1.0.dmg'));
      expect(sign < notarize && notarize < staple && staple < check, isTrue, reason: all.join('\n'));
      expect(all[notarize], contains('--keychain-profile quantus-notary'));
      expect(all[notarize], contains('--wait'));
    });

    test('fails and leaves no DMG when notarization is not accepted', () {
      File('$log/notary-result').writeAsStringSync(_invalid);

      final result = build();

      expect(result.exitCode, isNot(0));
      expect(calls().where((call) => call.startsWith('xcrun stapler')), isEmpty);
      expect(File('$repo/$_dmg').existsSync(), isFalse);
    });

    test('installs the pods with Sparkle after writing the Xcode settings and before archiving', () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final all = calls();
      final config = all.indexWhere((call) => call.startsWith('flutter build macos'));
      final pods = all.indexWhere((call) => call.startsWith('pod install'));
      final archive = all.indexWhere((call) => call.startsWith('xcodebuild ') && call.endsWith(' archive'));
      expect(config < pods && pods < archive, isTrue, reason: all.join('\n'));
      expect(all[pods], endsWith('in macos QUANTUS_SPARKLE=1'));
    });

    test("archives with Sparkle's settings in Info.plist", () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final info = '$log/archive-Info.plist';
      expect(
        plistValue(info, 'SUFeedURL'),
        'https://github.com/Quantus-Network/quantus-apps/releases/download/desktop-appcast/appcast.xml',
      );
      expect(plistValue(info, 'SUPublicEDKey'), 'J+GqcMd7OpLTUWqjAWqhYuEOF7kUAQosFFAfZTOc/u8=');
      expect(plistValue(info, 'SUEnableAutomaticChecks'), 'true');
      expect(plistValue(info, 'SUScheduledCheckInterval'), '86400');
      expect(plistValue(info, 'SUAutomaticallyUpdate'), 'false');
      expect(plistValue(info, 'SUEnableInstallerLauncherService'), 'true');
    });

    test("archives with the sandbox exceptions Sparkle's installer needs", () {
      final result = build();

      expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
      final entitlements = '$log/archive.entitlements';
      expect(plistValue(entitlements, 'com.apple.security.app-sandbox'), 'true');
      const exceptions = 'com.apple.security.temporary-exception.mach-lookup.global-name';
      expect(plistValue(entitlements, '$exceptions:0'), 'com.quantus.desktop-wallet-spks');
      expect(plistValue(entitlements, '$exceptions:1'), 'com.quantus.desktop-wallet-spki');
    });

    test('fails and makes no DMG when the exported app has no Sparkle', () {
      File('$log/no-sparkle').writeAsStringSync('');

      final result = build();

      expect(result.exitCode, isNot(0));
      expect(calls().where((call) => call.startsWith('hdiutil ')), isEmpty);
      expect(File('$repo/$_dmg').existsSync(), isFalse);
    });

    test('leaves the repository as it was, after a build and after a failed one', () {
      final before = state();

      expect(build().exitCode, 0);
      expect(state(), before);

      File('$log/notary-result').writeAsStringSync(_invalid);
      expect(build().exitCode, isNot(0));
      expect(state(), before);
    });
  });
}
