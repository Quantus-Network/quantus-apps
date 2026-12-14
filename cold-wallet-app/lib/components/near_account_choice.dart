import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/signer_row.dart';
import 'package:quantus_cold_wallet/components/signing_refusal_view.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/ui/asker.dart';

/// Why this wallet has no account to answer [request] with, or null when it
/// has one: it is not ready, its key is gone, or it holds no ML-DSA-65 account.
Widget? nearAccountRefusal(WalletStatus status, List<String> candidates, NearSignerRequest request) {
  final detail = DetailSummaryRow.stacked(label: 'Key path asked for', value: request.path, monospace: true);
  final answer = request.refusal(NearSignerStatus.noKey);
  final what = request.kind.noun;
  final unavailable = SigningRefusalView.unlessUnlocked(
    status,
    detail: detail,
    answer: answer,
    asker: Asker.computer,
    what: what,
  );
  if (unavailable != null || candidates.isNotEmpty) return unavailable;
  return SigningRefusalView(
    appBarTitle: 'Sign',
    title: 'No NEAR key here',
    message: 'NEAR accepts only ML-DSA-65 keys, and this wallet has no ML-DSA-65 account. Add one, then ask again.',
    detail: detail,
    answer: answer,
    asker: Asker.computer,
    what: what,
  );
}

/// The ML-DSA-65 account that answers a NEAR request which names a key path
/// and no key. One candidate is simply shown. Among several the user chooses,
/// and nothing is chosen for them.
class NearAccountChoice extends StatelessWidget {
  /// What the chosen account does, as [SignerRow] labels it.
  final String label;
  final List<String> candidates;
  final String? chosen;
  final ValueChanged<String> onChosen;

  const NearAccountChoice({
    super.key,
    required this.label,
    required this.candidates,
    required this.chosen,
    required this.onChosen,
  });

  /// The account that answers: the only candidate, else the user's choice.
  static String? resolve(List<String> candidates, String? chosen) =>
      candidates.length == 1 ? candidates.single : chosen;

  @override
  Widget build(BuildContext context) {
    if (candidates.length == 1) return SignerRow(label: label, address: candidates.single);
    final colors = context.colorsV3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text(
            'Several accounts here can answer. Choose one.',
            style: context.themeTextV3.body.copyWith(color: colors.textMuted),
          ),
        ),
        for (final address in candidates)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChosen(address),
            child: Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                borderRadius: context.radiusV3.mdBorder,
                border: Border.all(color: address == chosen ? colors.accentFlare : colors.borderHairline),
              ),
              child: SignerRow(label: address == chosen ? label : 'Tap to choose', address: address),
            ),
          ),
      ],
    );
  }
}
