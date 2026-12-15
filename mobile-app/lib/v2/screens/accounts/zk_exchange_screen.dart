import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/services/zk_qr_exchange.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// Displays an animated UR request QR (sync or payment) for the cold wallet to
/// scan and launches the reply scanner.
class ZkExchangeScreen extends ConsumerStatefulWidget {
  final ZkMessage request;

  const ZkExchangeScreen({super.key, required this.request});

  static Future<ZkMessage?> open(BuildContext context, ZkMessage request) =>
      Navigator.push<ZkMessage>(context, MaterialPageRoute(builder: (_) => ZkExchangeScreen(request: request)));

  @override
  ConsumerState<ZkExchangeScreen> createState() => _ZkExchangeScreenState();
}

class _ZkExchangeScreenState extends ConsumerState<ZkExchangeScreen> {
  late final List<String> _frames;

  @override
  void initState() {
    super.initState();
    final encoded = widget.request.encode();
    _frames = encodeUrForQr(data: encoded, maxFragmentLength: math.max(300, minUrFragmentLength(encoded.length)));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final isPayment = widget.request.kind == ZkKind.payment;
    final review = isPayment ? ref.watch(zkPaymentReviewProvider(widget.request)) : null;
    final data = review?.value;

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.zkTitle),
      mainContent: ListView(
        children: [
          Text(l10n.zkRequest, style: text.body.copyWith(color: colors.textMuted)),
          if (isPayment && data != null) ...[
            const SizedBox(height: 16),
            Text(l10n.zkBatch(data.batch, data.batches), style: text.headingRow),
            const SizedBox(height: 4),
            Text(
              '${ref.watch(numberFormattingServiceProvider).formatBalance(wormholeTokenFromScaled(data.amount), smartDecimals: AppConstants.decimals)} ${AppConstants.tokenSymbol}',
              style: text.amountRow,
            ),
            const SizedBox(height: 4),
            Text(AddressExtension.ss58AddressFromBytes(data.recipient), style: text.dataAddress),
            const SizedBox(height: 12),
            QuantusBanner(tone: BannerTone.ember, message: l10n.zkWarning),
          ],
          if (review?.hasError == true) ...[
            const SizedBox(height: 16),
            Text(l10n.zkError, style: text.body),
          ] else if (!isPayment || data != null) ...[
            const SizedBox(height: 20),
            Center(child: AnimatedUrQr(parts: _frames, fps: 10)),
            const SizedBox(height: 12),
            Text(widget.request.fingerprint, textAlign: TextAlign.center, style: text.dataAddress),
          ] else
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Center(child: Loader(size: 24)),
            ),
        ],
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: l10n.zkScan,
          onTap: isPayment && data == null
              ? null
              : () async {
                  final reply = await scanZkMessage(context, ref, isPayment ? ZkKind.proof : ZkKind.nullifiers);
                  if (context.mounted && reply != null) Navigator.pop(context, reply);
                },
        ),
      ),
    );
  }
}
