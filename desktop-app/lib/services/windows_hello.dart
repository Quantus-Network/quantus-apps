import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// How a Windows Hello request ended without an answer.
enum WindowsHelloFailure {
  /// The person closed or cancelled the Windows Hello prompt.
  cancelled,

  /// The key is not on this PC: never made, deleted, or gone with a Windows
  /// Hello PIN reset or a cleared security chip.
  keyGone,

  /// Anything else; the exception's detail says what.
  failed,
}

class WindowsHelloException implements Exception {
  const WindowsHelloException(this.failure, [this.detail]);

  final WindowsHelloFailure failure;

  /// What Windows answered, for a [WindowsHelloFailure.failed].
  final String? detail;

  @override
  String toString() => 'Windows Hello: ${failure.name}${detail == null ? '' : ' ($detail)'}';
}

/// Whether [error] is the person cancelling a Windows Hello prompt.
bool isWindowsHelloCancelled(Object error) =>
    error is WindowsHelloException && error.failure == WindowsHelloFailure.cancelled;

/// The keys Windows Hello keeps for this app: each one stays in the PC's
/// security chip where it has one, and signs only after the person passes a
/// Windows Hello prompt (face, fingerprint or PIN).
abstract interface class WindowsHelloKeys {
  /// Whether this PC has Windows Hello set up: at least a PIN.
  Future<bool> isSupported();

  /// Makes the key [name]; Windows Hello asks the person. A key of that name
  /// that already exists is an error, never replaced.
  Future<void> create(String name);

  /// The key [name]'s signature of [challenge]; Windows Hello asks the person.
  Future<Uint8List> sign(String name, Uint8List challenge);

  /// Deletes the key [name]; a key that is not there is already deleted.
  Future<void> delete(String name);
}

/// [WindowsHelloKeys] through the Windows runner (windows/runner/windows_hello.cpp).
class ChannelWindowsHelloKeys implements WindowsHelloKeys {
  const ChannelWindowsHelloKeys();

  static const channel = MethodChannel('app.quantus/windows_hello');

  @override
  Future<bool> isSupported() async => (await _call<bool>('isSupported', const {}))!;

  @override
  Future<void> create(String name) => _call<void>('create', {'name': name});

  @override
  Future<Uint8List> sign(String name, Uint8List challenge) async =>
      (await _call<Uint8List>('sign', {'name': name, 'challenge': challenge}))!;

  @override
  Future<void> delete(String name) => _call<void>('delete', {'name': name});

  Future<T?> _call<T>(String method, Map<String, Object> arguments) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'cancelled' => const WindowsHelloException(WindowsHelloFailure.cancelled),
        'keyGone' => const WindowsHelloException(WindowsHelloFailure.keyGone),
        _ => WindowsHelloException(WindowsHelloFailure.failed, '${e.code}: ${e.message}'),
      };
    }
  }
}

final windowsHelloKeysProvider = Provider<WindowsHelloKeys>((ref) => const ChannelWindowsHelloKeys());
