import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/providers/settings_providers.dart';

/// Bytes to show as a UR QR, equal by content so they can key a provider
/// family: two screens showing the same bytes share one set of frames.
@immutable
class UrPayload {
  final Uint8List bytes;

  /// Optional floor on fragment length (e.g. for ~151 KiB ZK proofs that exceed
  /// the 256-frame UR limit at the default 300-byte fragment size).
  final int? minQrBytes;

  const UrPayload(this.bytes, {this.minQrBytes});

  int get requiredMinQrBytes {
    final payloadFloor = minUrFragmentLength(bytes.length);
    return minQrBytes == null ? payloadFloor : math.max(minQrBytes!, payloadFloor);
  }

  int effectiveBytes(int configuredQrBytes) => math.max(configuredQrBytes, requiredMinQrBytes);

  @override
  bool operator ==(Object other) =>
      other is UrPayload && minQrBytes == other.minQrBytes && listEquals(bytes, other.bytes);

  @override
  int get hashCode => Object.hash(minQrBytes, Object.hashAll(bytes));
}

/// The UR frames for a payload at the user's bytes-per-frame setting (clamped
/// up to [UrPayload.minQrBytes] when required by payload size).
final urQrFramesProvider = Provider.autoDispose.family<List<String>, UrPayload>((ref, payload) {
  final qrBytes = ref.watch(coldSettingsProvider.select((s) => s.qrBytes));
  return encodeUrForQr(data: payload.bytes, maxFragmentLength: payload.effectiveBytes(qrBytes));
});

/// Whether the QR animation on screen is paused, as while its tuning sheet is
/// open. One QR is shown at a time, so one flag serves every QR screen.
class QrPausedController extends Notifier<bool> {
  @override
  bool build() => false;

  void pause() => state = true;

  void resume() => state = false;
}

final qrPausedProvider = NotifierProvider.autoDispose<QrPausedController, bool>(QrPausedController.new);
