import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/near_account_choice.dart';
import 'package:quantus_cold_wallet/components/review_card.dart';
import 'package:quantus_cold_wallet/components/signature_qr_view.dart';
import 'package:quantus_cold_wallet/components/step_header.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/services/near_decoder.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';

/// Answers a computer that asked, over NEAR Signer's camera protocol, for the
/// public key at a derivation path: shows whose key it gets and, once the
/// user agrees, the key as codes. Nothing is signed and no prompt is needed:
/// the wallet already holds its public keys in the open while unlocked.
class ShareNearKeyScreen extends ConsumerStatefulWidget {
  final NearSignerRequest request;
  final NearDecoder near;

  const ShareNearKeyScreen({super.key, required this.request, this.near = const NearDecoder()});

  @override
  ConsumerState<ShareNearKeyScreen> createState() => _ShareNearKeyScreenState();
}

class _ShareNearKeyScreenState extends ConsumerState<ShareNearKeyScreen> {
  String? _chosen;

  void _share(String account) {
    final key = ref.read(walletControllerProvider.notifier).publicKeyOf(account);
    // Built once: the answer keys its frames by its own identity.
    final view = SignatureQrView.nearSigner(widget.request.answer(key), what: 'public key');
    Navigator.push(context, MaterialPageRoute(builder: (_) => view));
  }

  @override
  Widget build(BuildContext context) {
    final candidates = ref.watch(nearPathAccountsProvider(widget.request.path));
    final refusal = nearAccountRefusal(
      ref.watch(walletControllerProvider.select((s) => s.status)),
      candidates,
      widget.request,
    );
    if (refusal != null) return refusal;

    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final account = NearAccountChoice.resolve(candidates, _chosen);

    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Public Key'),
      mainContent: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const StepHeader(
              step: 2,
              total: 3,
              title: 'Share a public key',
              subtitle:
                  'Your computer asked for a NEAR public key. With it, it can add this wallet to a NEAR account and '
                  'check its signatures. A public key cannot sign or spend.',
            ),
            const SizedBox(height: 24),
            ReviewCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('SHARE PUBLIC KEY', style: text.titleScreen.copyWith(color: colors.accentFlare)),
                  DetailSummaryRow.stacked(label: 'Key path asked for', value: widget.request.path, monospace: true),
                  NearAccountChoice(
                    label: 'Key of',
                    candidates: candidates,
                    chosen: _chosen,
                    onChosen: (address) => setState(() => _chosen = address),
                  ),
                  if (account != null)
                    DetailSummaryRow.stacked(
                      label: 'NEAR account of this key',
                      value: widget.near.accountOf(ref.read(walletControllerProvider.notifier).publicKeyOf(account)),
                      monospace: true,
                      note:
                          'A new account made from this key alone gets this name. If your computer shows a 0u… account for the key, it must be this one.',
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            QuantusButton.simple(
              label: 'Share Public Key',
              padding: coldButtonPadding,
              onTap: account == null ? null : () => _share(account),
            ),
            const SizedBox(height: 8),
            QuantusButton.simple(
              label: 'Cancel',
              variant: ButtonVariant.underline,
              padding: const EdgeInsets.symmetric(vertical: 12),
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }
}
