import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show ProviderListenable;
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/qr_tuning_controls.dart';
import 'package:quantus_cold_wallet/providers/settings_providers.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';

/// An animated QR with its frame/FPS/bytes summary and, for more than one
/// frame, a pause button that opens the tuning sheet. The frames and the
/// paused flag live in providers, so every screen that shows a QR behaves the
/// same and keeps no QR state of its own.
class UrQrPanel extends ConsumerWidget {
  /// The codes to loop through.
  final ProviderListenable<List<String>> frames;

  /// The most bytes one of these codes carries, when their kind stops below
  /// the bytes-per-frame setting.
  final int? maxFrameBytes;

  /// [payload] as UR parts.
  UrQrPanel({super.key, required UrPayload payload}) : frames = urQrFramesProvider(payload), maxFrameBytes = null;

  /// Codes of another kind, which loop and tune the same way.
  const UrQrPanel.frames(this.frames, {super.key, this.maxFrameBytes});

  Future<void> _pauseAndTune(BuildContext context, WidgetRef ref) async {
    final paused = ref.read(qrPausedProvider.notifier);
    paused.pause();
    await BottomSheetContainer.show<void>(
      context,
      builder: (ctx) => const BottomSheetContainer(title: 'QR display options', child: QrTuningControls()),
    );
    paused.resume();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final settings = ref.watch(coldSettingsProvider);
    final parts = ref.watch(frames);
    final paused = ref.watch(qrPausedProvider);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Center(
          child: AnimatedUrQr(parts: parts, fps: settings.qrFps, paused: paused),
        ),
        const SizedBox(height: 12),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${parts.length} ${parts.length == 1 ? 'frame' : 'frames'} · ${settings.qrFps} FPS · '
              '${min(settings.qrBytes, maxFrameBytes ?? settings.qrBytes)} bytes',
              style: text.caption.copyWith(color: colors.textMuted),
            ),
            if (parts.length > 1) ...[
              const SizedBox(width: 12),
              _PauseButton(onTap: () => _pauseAndTune(context, ref)),
            ],
          ],
        ),
        if (parts.length > 1) ...[
          const SizedBox(height: 16),
          Text(
            'Animated QR — keep both devices steady until the other device finishes scanning.',
            style: text.caption.copyWith(color: colors.textMuted),
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

class _PauseButton extends StatelessWidget {
  final VoidCallback onTap;

  const _PauseButton({required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final bar = Container(
      width: 3,
      height: 12,
      decoration: BoxDecoration(color: colors.textContent, borderRadius: BorderRadius.circular(1.5)),
    );
    return Semantics(
      button: true,
      label: 'Pause and tune',
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(color: colors.bgSurface2, shape: BoxShape.circle),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            spacing: 3,
            children: [bar, bar],
          ),
        ),
      ),
    );
  }
}
