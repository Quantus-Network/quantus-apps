import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/near_signer_answer_panel.dart';
import 'package:quantus_cold_wallet/components/step_header.dart';
import 'package:quantus_cold_wallet/components/ur_qr_panel.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';

/// Step 3 of signing (Figma Cold Wallet / Transmitting): the answer as an
/// animated QR for whoever asked to scan. This device cannot tell when they
/// have every frame, so signing ends when the user taps Done; back returns to
/// the review.
class SignatureQrView extends StatelessWidget {
  final String title;
  final String subtitle;
  final Widget code;

  /// [signed] as a UR code for the Quantus hot wallet.
  SignatureQrView({super.key, required Uint8List signed})
    : title = 'Show the signature',
      subtitle =
          'Hold your phone up to this screen. The code keeps repeating until your phone has the whole signature.',
      code = UrQrPanel(payload: UrPayload(signed));

  /// [answer], which carries [what], for the computer behind a NEAR Signer
  /// request.
  SignatureQrView.nearSigner(NearSignerResponse answer, {super.key, required String what})
    : title = 'Show the $what',
      subtitle =
          "Hold this screen up to your computer's camera. The code keeps repeating until your computer has the "
          'whole $what.',
      code = NearSignerAnswerPanel(answer: answer);

  @override
  Widget build(BuildContext context) {
    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Sign'),
      mainContent: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StepHeader(step: 3, total: 3, title: title, subtitle: subtitle),
            const SizedBox(height: 24),
            code,
            const SizedBox(height: 24),
          ],
        ),
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: 'Done',
          padding: coldButtonPadding,
          onTap: () => Navigator.popUntil(context, (r) => r.isFirst),
        ),
      ),
    );
  }
}
