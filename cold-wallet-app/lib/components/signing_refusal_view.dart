import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/near_signer_answer_panel.dart';
import 'package:quantus_cold_wallet/components/outcome_view.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/rejected_screen.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/ui/asker.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';
import 'package:quantus_cold_wallet/components/cold_icon.dart';

/// Why a signing request was refused (Figma Cold Wallet / Unreadable), with
/// the one detail that identifies it (the account, the key, the decoder's
/// message). Shared by every signing screen so a refusal looks the same
/// whatever the chain; Reject leads to the Rejected screen.
class SigningRefusalView extends StatelessWidget {
  final String appBarTitle;
  final String title;
  final String message;
  final Widget detail;

  /// What tells the computer behind a NEAR Signer request why it was refused.
  final NearSignerResponse? answer;

  /// Who asked, and what for, as the Rejected screen words it.
  final Asker asker;
  final String what;

  const SigningRefusalView({
    super.key,
    required this.appBarTitle,
    required this.title,
    required this.message,
    required this.detail,
    this.answer,
    this.asker = Asker.phone,
    this.what = 'transaction',
  });

  /// The refusal when the wallet itself cannot sign, because its key is gone
  /// or it is not set up. Null while it is unlocked. [answer] tells a computer
  /// that the key is gone. A wallet that is not ready shows no answer: the
  /// computer keeps showing its request, which is scanned again.
  static SigningRefusalView? unlessUnlocked(
    WalletStatus status, {
    required Widget detail,
    NearSignerResponse? answer,
    Asker asker = Asker.phone,
    String what = 'transaction',
  }) {
    if (status == WalletStatus.unlocked) return null;
    final lost = status == WalletStatus.keyLost;
    return SigningRefusalView(
      appBarTitle: 'Sign',
      title: lost ? 'Signing key removed' : 'Wallet not ready',
      message: lost
          ? 'This $deviceName no longer holds the signing key. Go back and restore it from your recovery phrase.'
          : 'Return to the wallet and scan the request again.',
      detail: detail,
      answer: lost ? answer : null,
      asker: asker,
      what: what,
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    return OutcomeView(
      appBarTitle: appBarTitle,
      glyph: ColdIcons.warningCircle,
      glyphColor: colors.semanticEmber,
      title: title,
      body: message,
      bottom: QuantusButton.simple(
        label: 'Reject',
        padding: coldButtonPadding,
        onTap: () => Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (_) => RejectedScreen(asker: asker, what: what),
          ),
        ),
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.bgSurface,
            borderRadius: context.radiusV3.mdBorder,
            border: Border.all(color: colors.borderHairline),
          ),
          child: detail,
        ),
        if (answer case final answer?) ...[const SizedBox(height: 20), NearSignerAnswerPanel(answer: answer)],
        const SizedBox(height: 20),
        Text(
          'Nothing was signed.',
          style: context.themeTextV3.bodyEmphasis.copyWith(color: colors.textMuted),
          textAlign: TextAlign.center,
        ),
      ],
    );
  }
}
