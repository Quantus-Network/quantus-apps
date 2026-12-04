import 'dart:async';
import 'dart:typed_data';

import 'package:quantus_desktop_wallet/services/windows_hello.dart';

/// Windows Hello as the app sees it: one key per name, made on [create],
/// whose signature of a challenge is the same each time, as an RSA PKCS #1
/// v1.5 signature is. Each [create] and [sign] is a prompt the person answers.
class FakeWindowsHello implements WindowsHelloKeys {
  /// Whether this PC has Windows Hello set up.
  bool isReady = true;

  /// When set, asking whether Windows Hello is set up fails with this.
  Object? readyError;

  /// When set, asking whether Windows Hello is set up waits for this first.
  Future<void>? readyGate;

  /// How many times it was asked whether Windows Hello is set up.
  int readyChecks = 0;

  /// The keys this PC holds, by name, as the bytes their signatures mix in.
  final keys = <String, int>{};
  int _nextKey = 1;

  int creates = 0;
  int signs = 0;
  int deletes = 0;

  /// The answer to the next prompts: null lets them through.
  WindowsHelloFailure? promptAnswer;

  /// When set, [sign] waits for it before answering.
  Completer<void>? signGate;

  @override
  Future<bool> isSupported() async {
    readyChecks++;
    await readyGate;
    if (readyError case final error?) throw error;
    return isReady;
  }

  @override
  Future<void> create(String name) async {
    creates++;
    if (promptAnswer case final failure?) throw WindowsHelloException(failure);
    if (keys.containsKey(name)) throw const WindowsHelloException(WindowsHelloFailure.failed, 'the key exists');
    keys[name] = _nextKey++;
  }

  @override
  Future<Uint8List> sign(String name, Uint8List challenge) async {
    signs++;
    await signGate?.future;
    final key = keys[name];
    if (key == null) throw const WindowsHelloException(WindowsHelloFailure.keyGone);
    if (promptAnswer case final failure?) throw WindowsHelloException(failure);
    return Uint8List.fromList([for (var i = 0; i < 256; i++) (challenge[i % challenge.length] * 31 + key + i) & 0xff]);
  }

  @override
  Future<void> delete(String name) async {
    deletes++;
    keys.remove(name);
  }
}
