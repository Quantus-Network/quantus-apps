import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/address_with_checkphrase.dart';
import 'package:quantus_cold_wallet/components/advanced_details.dart';
import 'package:quantus_cold_wallet/components/not_all_shown_banner.dart';
import 'package:quantus_cold_wallet/components/review_card.dart';
import 'package:quantus_cold_wallet/components/signature_qr_view.dart';
import 'package:quantus_cold_wallet/components/signing_refusal_view.dart';
import 'package:quantus_cold_wallet/components/step_header.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/signing_review_state.dart';
import 'package:quantus_cold_wallet/services/near_display.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_cold_wallet/ui/asker.dart';

/// Reviews a NEAR transaction, or the NEP-366 delegate action of a meta
/// transaction, that this device was asked to sign, and on approval shows the
/// signature to whoever asked.
///
/// Both name the key that must sign them rather than a Quantus address, so
/// the screen first finds which account here holds that key. The receiver and
/// every action are listed in full: there can be several, and the dangerous
/// ones (key and account changes, code deployment) are marked so they are
/// not mistaken for a plain send.
class SignNearTransactionScreen extends ConsumerStatefulWidget {
  /// The borsh bytes this device signs.
  final Uint8List payload;

  /// [payload], decoded by whoever scanned it; undecodable bytes never reach
  /// this screen.
  final NearTransaction transaction;

  /// The network the Quantus hot wallet states. A NEAR Signer request states
  /// none.
  final String? network;

  /// The NEAR Signer request this answers, or null for the Quantus hot
  /// wallet's.
  final NearSignerRequest? nearSigner;

  /// A transaction from the Quantus hot wallet.
  SignNearTransactionScreen({super.key, required NearSigningRequest request, required this.transaction})
    : payload = request.transaction,
      network = request.network,
      nearSigner = null;

  /// A transaction or a delegate action from a computer that speaks NEAR
  /// Signer's camera protocol.
  SignNearTransactionScreen.nearSigner(NearSignerRequest request, {super.key, required this.transaction})
    : payload = request.payload,
      network = null,
      nearSigner = request;

  @override
  ConsumerState<SignNearTransactionScreen> createState() => _SignNearTransactionScreenState();
}

class _SignNearTransactionScreenState extends ConsumerState<SignNearTransactionScreen> with SigningReviewState {
  NearTransaction get tx => widget.transaction;

  bool get _delegate => widget.nearSigner?.kind == NearSignerRequestKind.delegateAction;

  @override
  Asker get asker => widget.nearSigner == null ? Asker.phone : Asker.computer;

  @override
  String get what => widget.nearSigner?.kind.noun ?? 'transaction';

  bool get _soleTransfer => tx.actions.length == 1 && tx.actions.single.kind == NearActionKind.transfer;

  String _near(BigInt? yocto) => '${NearDisplay.formatNear(yocto ?? BigInt.zero)} NEAR';

  /// Pure ML-DSA-65 over the hash NEAR verifies for this kind of payload, no
  /// Quantus context. Returns signature ++ public key.
  void _sign(String owner) => approve(
    (wallet) => wallet.signNear(
      owner,
      _delegate ? NearPayloadKind.delegateAction : NearPayloadKind.transaction,
      widget.payload,
    ),
  );

  @override
  Widget signatureView(Uint8List signed) => switch (widget.nearSigner) {
    null => super.signatureView(signed),
    final request => SignatureQrView.nearSigner(
      request.signatureAnswer(signed, keyLength: tx.publicKeyBytes.length),
      what: 'signature',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final muted = context.themeTextV3.body.copyWith(color: context.colorsV3.textMuted);
    if (!tx.signsWithMlDsa65) {
      return _errorView(
        NearSignerStatus.keyMismatch,
        title: 'Not a Quantus key',
        message:
            'This $what names a key of type ${_keyKind(tx.publicKey)}. This wallet holds only ML-DSA-65 '
            'keys, so it cannot sign it.',
        detail: Text(tx.publicKey, style: muted, textAlign: TextAlign.center),
      );
    }
    final unavailable = SigningRefusalView.unlessUnlocked(
      ref.watch(walletControllerProvider.select((s) => s.status)),
      detail: Text(tx.publicKey, style: muted, textAlign: TextAlign.center),
      answer: widget.nearSigner?.refusal(NearSignerStatus.noKey),
      asker: asker,
      what: what,
    );
    if (unavailable != null) return unavailable;
    final owner = ref.watch(nearKeyOwnerProvider(hex.encode(tx.publicKeyBytes)));
    if (owner == null) {
      return _errorView(
        NearSignerStatus.keyMismatch,
        title: 'Key not in this wallet',
        message: 'No ML-DSA-65 account in this cold wallet holds the key this $what names.',
        detail: DetailSummaryRow.stacked(label: 'Requested key', value: tx.publicKey, monospace: true),
      );
    }
    return _reviewView(context, owner);
  }

  static String _keyKind(String publicKey) {
    final colon = publicKey.indexOf(':');
    return colon < 0 ? 'different' : publicKey.substring(0, colon);
  }

  /// [status] is what a NEAR Signer computer is told; the hot wallet's
  /// protocol has no answer for a refusal.
  Widget _errorView(
    NearSignerStatus status, {
    required String title,
    required String message,
    required Widget detail,
  }) => SigningRefusalView(
    appBarTitle: 'Sign',
    title: title,
    message: message,
    detail: detail,
    answer: widget.nearSigner?.refusal(status),
    asker: asker,
    what: what,
  );

  Widget _reviewView(BuildContext context, String owner) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final accountChange = NearDisplay.accountChangeTitle(tx);
    final dangerous = accountChange != null;
    final network = widget.network;
    final mismatch = network == null ? null : NearDisplay.networkMismatch(tx, network);

    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Sign'),
      mainContent: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            StepHeader(
              step: 2,
              total: 3,
              title: "Check your ${asker.name}'s screen",
              subtitle: 'Before approving here, make sure your ${asker.name} shows exactly this:',
            ),
            const SizedBox(height: 24),
            _networkChip(context),
            if (mismatch != null) ...[
              const SizedBox(height: 16),
              QuantusBanner(tone: BannerTone.ember, label: 'Check the network', message: mismatch),
            ],
            if (_delegate) ...[
              const SizedBox(height: 16),
              QuantusBanner(
                tone: BannerTone.glacier,
                label: 'Meta transaction',
                message:
                    'A relayer sends these actions for ${tx.signerId} and pays the fee. Whoever holds your '
                    'signature can send them, once, until block ${tx.maxBlockHeight}.',
              ),
            ],
            if (!NearDisplay.showsAllOf(tx)) ...[const SizedBox(height: 16), const NotAllShownBanner()],
            if (accountChange != null) ...[
              const SizedBox(height: 16),
              QuantusBanner(
                tone: BannerTone.ember,
                label: accountChange,
                message:
                    'An account, its keys or its code are being changed, not just funds moved. Only sign this if '
                    'you asked for exactly these actions.',
              ),
            ],
            const SizedBox(height: 24),
            ReviewCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    NearDisplay.headline(tx),
                    style: text.titleScreen.copyWith(color: dangerous ? colors.semanticEmber : colors.accentFlare),
                  ),
                  if (_soleTransfer) ...[
                    _amountHero(context, tx.actions.single.amount ?? BigInt.zero),
                    DetailSummaryRow.stacked(label: 'To', value: tx.receiverId, monospace: true),
                    DetailSummaryRow.stacked(label: 'From', value: tx.signerId, monospace: true),
                  ] else ...[
                    DetailSummaryRow.stacked(label: 'Receiver', value: tx.receiverId, monospace: true),
                    DetailSummaryRow.stacked(label: 'Signed by', value: tx.signerId, monospace: true),
                    for (final (i, action) in tx.actions.indexed) ..._actionBody(context, action, i),
                  ],
                  if (_delegate) DetailSummaryRow.stacked(label: 'Valid until block', value: '${tx.maxBlockHeight}'),
                  AddressWithCheckphrase(label: 'Signing key held by', address: owner),
                ],
              ),
            ),
            const SizedBox(height: 16),
            QuantusBanner(
              tone: BannerTone.ember,
              message:
                  "If the amount or address on your ${asker.name} is different from what's shown here, reject it on this "
                  'device.',
            ),
            const SizedBox(height: 24),
            AdvancedDetails(lines: _advancedLines),
            ...signErrorRows,
            const SizedBox(height: 8),
          ],
        ),
      ),
      bottomContent: reviewActions(onApprove: () => _sign(owner)),
    );
  }

  /// The network label with its provenance. It is never shown bare: a
  /// signer must not read it as something this device established.
  Widget _networkChip(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final network = widget.network;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.bgSurface2,
        borderRadius: context.radiusV3.mdBorder,
        border: Border.all(color: colors.textMuted.useOpacity(0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                network == null ? 'NEAR' : 'NEAR · ${network.toUpperCase()}',
                style: text.labelMonogram.copyWith(color: colors.textContent, letterSpacing: 1.2),
              ),
              const SizedBox(width: 8),
              Text(
                network == null ? 'NETWORK NOT STATED' : 'UNVERIFIED',
                style: text.labelMonogram.copyWith(color: colors.semanticEmber, letterSpacing: 1.2),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(NearDisplay.networkDisclaimer(network), style: text.caption.copyWith(color: colors.textMuted)),
        ],
      ),
    );
  }

  Widget _amountHero(BuildContext context, BigInt yocto) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: RichText(
          text: TextSpan(
            children: [
              TextSpan(
                text: NearDisplay.formatNear(yocto),
                style: text.amountHero.copyWith(color: colors.textContent),
              ),
              TextSpan(
                text: ' NEAR',
                style: text.amountInline.copyWith(color: colors.textMuted),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Every parameter of one action, under a heading that names it. Nothing is
  /// summarised away: a function-call key's method list or a stake's validator
  /// key is exactly what a signer has to check.
  List<Widget> _actionBody(BuildContext context, NearAction action, int index) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final danger = NearDisplay.isDangerous(action);
    final heading = Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Text(
        '${index + 1}. ${NearDisplay.actionTitle(action)}',
        style: text.headingRow.copyWith(color: danger ? colors.semanticEmber : colors.semanticLilac),
      ),
    );

    final rows = switch (action.kind) {
      NearActionKind.transfer => [DetailSummaryRow.stacked(label: 'Amount', value: _near(action.amount))],
      NearActionKind.functionCall => [
        DetailSummaryRow.stacked(label: 'Method', value: NearDisplay.safeText(action.target ?? ''), monospace: true),
        DetailSummaryRow.stacked(label: 'Attached deposit', value: _near(action.amount)),
        DetailSummaryRow.stacked(label: 'Gas', value: NearDisplay.formatGas(action.gas ?? BigInt.zero)),
        DetailSummaryRow.stacked(
          label: 'Arguments',
          value: NearDisplay.argsText(action.args ?? Uint8List(0)),
          monospace: true,
          note: NearDisplay.cutNote(action.args?.length ?? 0),
        ),
      ],
      NearActionKind.createAccount => [
        DetailSummaryRow.stacked(label: 'New account', value: tx.receiverId, monospace: true),
      ],
      NearActionKind.deployContract => [
        DetailSummaryRow.stacked(label: 'Deploys to', value: tx.receiverId, monospace: true),
        DetailSummaryRow.stacked(label: 'Code size', value: '${action.codeLen ?? 0} bytes'),
        DetailSummaryRow.stacked(
          label: 'Code SHA-256',
          value: hex.encode(action.codeHash ?? Uint8List(0)),
          monospace: true,
          note: 'Compare with the hash of the contract you meant to deploy; the code itself cannot be shown here.',
        ),
      ],
      NearActionKind.stake => [
        DetailSummaryRow.stacked(label: 'Amount', value: _near(action.amount)),
        DetailSummaryRow.stacked(label: 'Validator key', value: action.publicKey ?? '', monospace: true),
      ],
      NearActionKind.addKey => [
        DetailSummaryRow.stacked(label: 'Key', value: action.publicKey ?? '', monospace: true),
        if (action.fullAccess)
          DetailSummaryRow.stacked(
            label: 'Access',
            value: 'Full access',
            valueColor: colors.semanticEmber,
            note: 'This key can do anything the account can, including removing your key.',
          )
        else ...[
          DetailSummaryRow.stacked(label: 'May call', value: action.target ?? '', monospace: true),
          DetailSummaryRow.stacked(
            label: 'Methods',
            value: action.methodNames.isEmpty ? 'Any method' : action.methodNames.map(NearDisplay.safeText).join(', '),
            monospace: action.methodNames.isNotEmpty,
          ),
          DetailSummaryRow.stacked(
            label: 'Gas allowance',
            value: action.amount == null ? 'Unlimited' : _near(action.amount),
          ),
        ],
      ],
      NearActionKind.deleteKey => [
        DetailSummaryRow.stacked(label: 'Key', value: action.publicKey ?? '', monospace: true),
      ],
      NearActionKind.deleteAccount => [
        DetailSummaryRow.stacked(label: 'Deletes', value: tx.receiverId, monospace: true),
        DetailSummaryRow.stacked(label: 'Balance goes to', value: action.target ?? '', monospace: true),
      ],
      // The decoder refuses a state init for any account but the receiver, and
      // one by which an account would give itself a key other than the signing one.
      NearActionKind.universalStateInit => [
        DetailSummaryRow.stacked(label: 'New account', value: action.target ?? '', monospace: true),
        if (tx.signerId == tx.receiverId)
          DetailSummaryRow.stacked(
            label: 'Its only key',
            value: action.publicKey ?? '',
            monospace: true,
            note: 'This is the key that signs this request.',
          )
        else
          DetailSummaryRow.stacked(
            label: 'Its only key',
            value: action.publicKey ?? '',
            monospace: true,
            valueColor: colors.semanticEmber,
            note: 'Whoever holds this key controls the account. Check it is the key you expect.',
          ),
        DetailSummaryRow.stacked(label: 'Attached deposit', value: _near(action.amount)),
      ],
    };
    return [heading, ...rows];
  }

  List<String> _advancedLines() => [
    if (widget.network case final network?) 'Network: $network',
    if (widget.nearSigner case final request?) 'Key path asked for: ${request.path}',
    'Nonce: ${tx.nonce}',
    if (!_delegate) 'Block hash: ${tx.blockHash}',
    'Public key: ${tx.publicKey}',
    '${_delegate ? 'Delegate action' : 'Transaction'} hash: ${hex.encode(tx.hash)}',
    'Hash as NEAR tools print it: ${NearDisplay.base58(tx.hash)}',
    'Raw $what (${widget.payload.length} bytes): ${NearDisplay.hexText(widget.payload)}',
  ];
}
