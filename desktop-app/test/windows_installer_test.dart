import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/providers/notifications_provider.dart';

const _script = 'windows/installer/quantus_wallet.iss';

/// The installer script as written.
String _source() => File(_script).readAsStringSync();

/// The installer script as Inno Setup's preprocessor hands it on: each
/// `{#Name}` of a `#define` in the script replaced by its value. Those the
/// build script defines (the version and folders) stay as they are.
String _iss() => _source().replaceAllMapped(RegExp(r'\{#(\w+)\}'), (match) => _define(match[1]!) ?? match[0]!);

/// The lines of one `[Section]` of the installer script, comments left out.
List<String> _section(String name) {
  final lines = _iss().split(RegExp(r'\r?\n'));
  final start = lines.indexWhere((line) => line.trim().toLowerCase() == '[${name.toLowerCase()}]');
  if (start < 0) return [];
  return lines
      .skip(start + 1)
      .takeWhile((line) => !line.trim().startsWith('['))
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith(';'))
      .toList();
}

/// A `[Setup]` directive's value.
String? _setup(String directive) {
  for (final line in _section('Setup')) {
    final match = RegExp('^${RegExp.escape(directive)}\\s*=\\s*(.*)\$', caseSensitive: false).firstMatch(line);
    if (match != null) return match[1]!.trim();
  }
  return null;
}

/// A `#define`'s value, without its quotes.
String? _define(String name) =>
    RegExp('^#define\\s+${RegExp.escape(name)}\\s+"([^"]*)"', multiLine: true).firstMatch(_source())?[1];

/// One entry's parameters: `Name: value` pairs split by semicolons outside
/// quotes. A quoted value is given as written between its outer quotes, its
/// doubled quotes left doubled.
Map<String, String> _parameters(String entry) {
  final parts = <String>[];
  final part = StringBuffer();
  var quoted = false;
  for (final char in entry.split('')) {
    if (char == '"') quoted = !quoted;
    if (char == ';' && !quoted) {
      parts.add(part.toString());
      part.clear();
    } else {
      part.write(char);
    }
  }
  parts.add(part.toString());
  return {
    for (final parameter in parts.map((part) => part.trim()).where((part) => part.isNotEmpty))
      parameter.substring(0, parameter.indexOf(':')).trim(): _unquote(
        parameter.substring(parameter.indexOf(':') + 1).trim(),
      ),
  };
}

String _unquote(String value) =>
    value.length >= 2 && value.startsWith('"') && value.endsWith('"') ? value.substring(1, value.length - 1) : value;

/// A string value of the `.exe`'s version resource in `Runner.rc`.
String _versionValue(String name) => RegExp(
  'VALUE "${RegExp.escape(name)}", "([^"]*)"',
).firstMatch(File('windows/runner/Runner.rc').readAsStringSync())![1]!;

/// The executable CMake builds.
String _binaryName() =>
    RegExp(r'set\(BINARY_NAME "([^"]+)"\)').firstMatch(File('windows/CMakeLists.txt').readAsStringSync())![1]!;

/// The notification activator as a registry key name.
String get _activatorClsid => '{${DesktopLocalNotifications.windowsActivatorGuid}}';

const _guid = r'[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{4}-[0-9A-Fa-f]{12}';

void main() {
  // Installed for all users, the app's files can be changed only by an
  // administrator, so another program of the person cannot tamper with them.
  // "Only me" stays possible without an administrator.
  test('asks whether to install for all users or only for me, all users first', () {
    expect(_setup('PrivilegesRequired'), 'admin');
    expect(_setup('PrivilegesRequiredOverridesAllowed'), 'dialog');
  });

  test('says in the install mode dialog why all users is recommended', () {
    expect(_section('Messages'), [
      'PrivilegesRequiredOverrideText1=%1 can be installed for all users (requires administrative privileges), '
          'or for you only. For all users, only an administrator can change the app\'s files, which keeps other '
          'programs from tampering with your wallet.',
    ]);
  });

  test('installs under Program Files for all users and under the person\'s own Programs folder for only me', () {
    expect(_setup('DefaultDirName'), r'{autopf}\Quantus Wallet');
    final script = _iss()
        .split(RegExp(r'\r?\n'))
        .where((line) => !line.trim().startsWith(';'))
        .join('\n')
        .toLowerCase();
    for (final perUser in ['{localappdata}', '{userpf}', '{userprograms}', '{userdesktop}', 'HKCU']) {
      expect(script, isNot(contains(perUser.toLowerCase())), reason: perUser);
    }
  });

  // An update installs for the same people as the version before it, without
  // asking again.
  test('installs an update the way the version before it was installed', () {
    expect(_setup('UsePreviousPrivileges'), anyOf(isNull, 'yes'));
  });

  // Windows matches a new installer to the installed app by its AppId, so a
  // newer version installs over the old one instead of beside it.
  test('has a fixed AppId of its own, not the notification activator\'s', () {
    final appId = _setup('AppId');
    expect(appId, matches(RegExp('^\\{\\{$_guid\\}\$')), reason: 'the leading brace doubled, as Inno Setup escapes it');
    expect(appId!.toLowerCase(), isNot(contains(DesktopLocalNotifications.windowsActivatorGuid.toLowerCase())));
  });

  test('names the publisher and copyright as the .exe\'s details do', () {
    expect(_setup('AppPublisher'), _versionValue('CompanyName'));
    expect(_setup('AppCopyright'), _versionValue('LegalCopyright'));
  });

  test('installs and starts the .exe CMake builds', () {
    expect(_define('AppExeName'), '${_binaryName()}.exe');
    final shortcuts = _section('Icons');
    expect(shortcuts, isNotEmpty);
    for (final shortcut in shortcuts) {
      expect(_parameters(shortcut)['Filename'], '{app}\\${_binaryName()}.exe');
    }
  });

  // Windows files notifications under the app ID of the shortcut that started
  // the app, and a click on one while the app is closed goes to the
  // shortcut's activator.
  test('gives its shortcuts the app\'s notification identity', () {
    final shortcuts = _section('Icons').map(_parameters).toList();
    expect(shortcuts.where((shortcut) => shortcut['Name'] == r'{autoprograms}\Quantus Wallet'), hasLength(1));
    expect(shortcuts.where((shortcut) => shortcut['Name'] == r'{autodesktop}\Quantus Wallet'), hasLength(1));
    for (final shortcut in shortcuts) {
      expect(shortcut['AppUserModelID'], DesktopLocalNotifications.windowsAppUserModelId, reason: shortcut['Name']);
      expect(
        shortcut['AppUserModelToastActivatorCLSID'],
        DesktopLocalNotifications.windowsActivatorGuid,
        reason: shortcut['Name'],
      );
    }
  });

  // HKA: the machine's keys when installed for all users, the person's own
  // when installed only for them.
  test('registers the .exe to start for a notification click, and removes what it and the app registered', () {
    final entries = _section('Registry').map(_parameters).toList();
    for (final entry in entries) {
      expect(entry['Root'], 'HKA', reason: entry['Subkey']);
    }
    final server = entries.singleWhere(
      (entry) => entry['Subkey'] == 'Software\\Classes\\CLSID\\{$_activatorClsid\\LocalServer32',
    );
    expect(server['ValueType'], 'string');
    expect(server['ValueName'], '');
    expect(server['ValueData'], '""{app}\\${_binaryName()}.exe""');

    Map<String, String> removed(String subkey) => entries.singleWhere((entry) => entry['Subkey'] == subkey);
    expect(removed('Software\\Classes\\CLSID\\{$_activatorClsid')['Flags'], 'uninsdeletekey');
    // Written by the notifications plugin when the app starts.
    final appId = DesktopLocalNotifications.windowsAppUserModelId;
    for (final subkey in [
      'Software\\Classes\\AppUserModelId\\$appId',
      'Software\\Microsoft\\Windows\\CurrentVersion\\PushNotifications\\Backup\\$appId',
    ]) {
      expect(removed(subkey)['Flags']!.split(' ').toSet(), {'uninsdeletekey', 'dontcreatekey'}, reason: subkey);
    }
  });

  // Next to the .exe, as Flutter's Windows guide says: Microsoft's runtime
  // installer would need administrator rights.
  test('ships the Visual C++ runtime next to the app', () {
    final files = _section('Files').map(_parameters).toList();
    for (final dll in ['msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll']) {
      final file = files.singleWhere((file) => file['Source'] == '{#RuntimeDir}\\$dll', orElse: () => {});
      expect(file['DestDir'], '{app}', reason: dll);
    }
  });

  // The wallet, its settings and the recovery phrase outlive an uninstall, so
  // installing again finds the wallet.
  test('leaves the wallet\'s data when it uninstalls', () {
    expect(_section('UninstallDelete'), isEmpty);
    expect(_section('InstallDelete'), isEmpty);
    expect(_iss().toLowerCase(), isNot(contains('{userappdata}')));
  });
}
