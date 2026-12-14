import 'dart:convert';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/advanced_details.dart';
import 'package:quantus_cold_wallet/components/near_account_choice.dart';
import 'package:quantus_cold_wallet/components/not_all_shown_banner.dart';
import 'package:quantus_cold_wallet/components/review_card.dart';
import 'package:quantus_cold_wallet/components/signature_qr_view.dart';
import 'package:quantus_cold_wallet/components/step_header.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/signing_review_state.dart';
import 'package:quantus_cold_wallet/services/near_display.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/ui/asker.dart';

/// Reviews a NEP-413 message a computer asked this device to sign over NEAR
/// Signer's camera protocol, and on approval shows the signature.
///
/// A message names no key, so the request's derivation path picks the
/// account, or the user does. NEP-413 puts a tag in front of the signed bytes
/// that no transaction starts with, so the signature is never a
/// transaction's. That does not make it harmless: the app the message is for
/// may take it as an order, as NEAR Intents does, so all of it is shown.
class SignNearMessageScreen extends ConsumerStatefulWidget {
  final NearSignerRequest request;

  /// [request]'s payload, decoded by whoever scanned it; undecodable bytes
  /// never reach this screen.
  final NearMessage message;

  const SignNearMessageScreen({super.key, required this.request, required this.message});

  @override
  ConsumerState<SignNearMessageScreen> createState() => _SignNearMessageScreenState();
}

class _SignNearMessageScreenState extends ConsumerState<SignNearMessageScreen> with SigningReviewState {
  String? _chosen;

  NearMessage get message => widget.message;

  @override
  Asker get asker => Asker.computer;

  @override
  String get what => widget.request.kind.noun;

  void _sign(String account) =>
      approve((wallet) => wallet.signNear(account, NearPayloadKind.message, widget.request.payload));

  @override
  Widget signatureView(Uint8List signed) {
    final account = NearAccountChoice.resolve(ref.read(nearPathAccountsProvider(widget.request.path)), _chosen)!;
    final key = ref.read(walletControllerProvider.notifier).publicKeyOf(account);
    return SignatureQrView.nearSigner(widget.request.signatureAnswer(signed, keyLength: key.length), what: 'signature');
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
    final account = NearAccountChoice.resolve(candidates, _chosen);
    final callbackUrl = message.callbackUrl;
    final shownInFull = [message.message, message.recipient, ?callbackUrl].every((v) => _cutNote(v) == null);

    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Sign'),
      mainContent: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const StepHeader(
              step: 2,
              total: 3,
              title: "Check your computer's screen",
              subtitle: 'Before approving here, make sure your computer shows exactly this:',
            ),
            const SizedBox(height: 24),
            const QuantusBanner(
              tone: BannerTone.sand,
              label: 'A message, not a transaction',
              message:
                  'Whoever it is for can take it as coming from you. Some apps treat a signed message as an order, '
                  'for example to move tokens they hold for you. Read all of it.',
            ),
            if (!shownInFull) ...[const SizedBox(height: 16), const NotAllShownBanner()],
            const SizedBox(height: 24),
            ReviewCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('SIGN MESSAGE', style: context.themeTextV3.titleScreen.copyWith(color: colors.accentFlare)),
                  _field('Message', message.message),
                  _field('For', message.recipient),
                  if (callbackUrl != null) _field('Signature is sent to', callbackUrl),
                  NearAccountChoice(
                    label: 'Signed by',
                    candidates: candidates,
                    chosen: _chosen,
                    onChosen: (address) => setState(() => _chosen = address),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const QuantusBanner(
              tone: BannerTone.ember,
              message:
                  "If the message or who it is for is different on your computer from what's shown here, reject it "
                  'on this device.',
            ),
            const SizedBox(height: 24),
            AdvancedDetails(lines: _advancedLines),
            ...signErrorRows,
            const SizedBox(height: 8),
          ],
        ),
      ),
      bottomContent: reviewActions(onApprove: account == null ? null : () => _sign(account)),
    );
  }

  static String? _cutNote(String value) => NearDisplay.cutNote(utf8.encode(value).length);

  Widget _field(String label, String value) => DetailSummaryRow.stacked(
    label: label,
    value: NearDisplay.messageText(value),
    monospace: true,
    note: _cutNote(value),
  );

  List<String> _advancedLines() => [
    'Key path asked for: ${widget.request.path}',
    'Nonce: ${hex.encode(message.nonce)}',
    'Message hash: ${hex.encode(message.hash)}',
    'Hash as NEAR tools print it: ${NearDisplay.base58(message.hash)}',
    'Raw message (${widget.request.payload.length} bytes): ${NearDisplay.hexText(widget.request.payload)}',
  ];
}
