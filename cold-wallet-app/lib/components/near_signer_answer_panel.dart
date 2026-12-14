import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/ur_qr_panel.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';
import 'package:quantus_cold_wallet/services/near_signer/frame.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';

/// A NEAR Signer answer for the computer that asked. One that carries only a
/// status is a single code with its text underneath for typing in, as NEAR
/// Signer shows it. A signature or a key is too long for one code and loops
/// as frames.
class NearSignerAnswerPanel extends StatelessWidget {
  final NearSignerResponse answer;

  const NearSignerAnswerPanel({super.key, required this.answer});

  @override
  Widget build(BuildContext context) {
    if (!answer.fitsSingleCode) {
      return UrQrPanel.frames(nearSignerFramesProvider(answer), maxFrameBytes: NearSignerFrame.maxFragmentSize);
    }
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    return Column(
      children: [
        AnimatedUrQr(parts: [answer.text]),
        const SizedBox(height: 12),
        Text(
          'Show this code to your computer, or type it in there:',
          style: text.caption.copyWith(color: colors.textMuted),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        SelectableText(
          answer.groupedText,
          style: text.dataAddress.copyWith(color: colors.textContent),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
