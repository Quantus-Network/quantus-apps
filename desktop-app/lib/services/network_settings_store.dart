import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';

/// Keeps [NetworkSettings] across launches.
abstract interface class NetworkSettingsStore {
  /// What is stored; the build's network, not revealed, when nothing is.
  Future<NetworkSettings> read();

  Future<void> write(NetworkSettings settings);
}

/// [NetworkSettingsStore] in a file of the app's own, apart from the wallet's
/// preferences: a wallet reset wipes those, and must not move the app to
/// another network.
class FileNetworkSettingsStore implements NetworkSettingsStore {
  FileNetworkSettingsStore({
    Future<Directory> Function() directory = getApplicationSupportDirectory,
    NetworkKind buildKind = NetworkSettings.buildKind,
    Future<void> Function(File file, String contents) writeContents = _writeAndFlush,
  }) : _directory = directory,
       _buildKind = buildKind,
       _writeContents = writeContents;

  final Future<Directory> Function() _directory;
  final NetworkKind _buildKind;

  /// Writes [contents] into a file and onto the disk; tests make it fail
  /// partway.
  final Future<void> Function(File file, String contents) _writeContents;

  static Future<void> _writeAndFlush(File file, String contents) => file.writeAsString(contents, flush: true);

  Future<File> _file() async => File('${(await _directory()).path}/network.json');

  /// Throws a [FormatException] for a file that is not what [write] makes:
  /// the app does not start on a network the person did not choose.
  @override
  Future<NetworkSettings> read() async {
    final file = await _file();
    if (!await file.exists()) return NetworkSettings(kind: _buildKind);
    final json = jsonDecode(await file.readAsString());
    if (json is! Map<String, dynamic>) throw const FormatException('The network file does not hold an object');
    return NetworkSettings.fromJson(json);
  }

  /// Writes a file beside the network file, then puts it in that file's place
  /// in one step, only once all of it is on the disk: a save that fails or is
  /// cut short leaves what was stored before, which the next start reads.
  @override
  Future<void> write(NetworkSettings settings) async {
    final file = await _file();
    final draft = File('${file.path}.tmp');
    await draft.create(recursive: true);
    await _writeContents(draft, jsonEncode(settings.toJson()));
    await draft.rename(file.path);
  }
}

final networkSettingsStoreProvider = Provider<NetworkSettingsStore>((ref) => FileNetworkSettingsStore());
