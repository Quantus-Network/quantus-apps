import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/providers/zk_wallet_providers.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/providers/scanner_labels_provider.dart';

Future<ZkMessage?> scanZk(BuildContext context, WidgetRef ref, ZkKind kind, {String? label}) async {
  final l = ref.read(l10nProvider);
  final message = await Navigator.push<ZkMessage>(
    context,
    MaterialPageRoute(
      builder: (ctx) => AnimatedQrScanner(
        labels: ref.read(scannerLabelsProvider),
        progressLabel: label ?? l.zkTitle,
        caption: Text(label ?? (kind == ZkKind.view ? l.zkImport : l.zkScan), style: ctx.themeTextV3.body),
        onComplete: (bytes) async {
          final msg = ZkMessage.decode(bytes);
          zkCheck(msg.kind == kind, 'Wrong QR type');
          if (ctx.mounted) Navigator.pop(ctx, msg);
        },
        onError: (e) {
          quantusPrint('Rejected ZK QR (${e.runtimeType})');
          if (ctx.mounted) ctx.showErrorToaster(message: l.zkError);
        },
      ),
    ),
  );
  if (message == null || !context.mounted || kind == ZkKind.proof) return message;
  final approved = await showConfirmActionSheet(
    context,
    title: message.fingerprint,
    message: '${l.zkPrivacy}\n\n${knownNetworks[message.genesis]}\n${message.account}',
    confirmLabel: l.zkCompare,
    cancelLabel: l.commonCancel,
  );
  return approved ? message : null;
}

class ZkExchangeScreen extends ConsumerWidget {
  final ZkMessage request;
  const ZkExchangeScreen({super.key, required this.request});

  static Future<ZkMessage?> open(BuildContext context, ZkMessage request) =>
      Navigator.push<ZkMessage>(context, MaterialPageRoute(builder: (_) => ZkExchangeScreen(request: request)));

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = ref.watch(l10nProvider);
    final text = context.themeTextV3;
    final payment = request.kind == ZkKind.payment;
    final review = payment ? ref.watch(zkPaymentProvider(request)) : null;
    final data = review?.value;
    return ScaffoldBase(
      appBar: V2AppBar(title: l.zkTitle),
      mainContent: ListView(
        children: [
          Text(l.zkRequest, style: text.body),
          if (payment && data != null) ...[
            Text(l.zkBatch(data.batch, data.batches), style: text.headingRow),
            Text(
              '${ref.watch(numberFormattingServiceProvider).formatBalance(wormholeTokenFromScaled(data.amount), smartDecimals: AppConstants.decimals)} ${AppConstants.tokenSymbol}',
              style: text.amountRow,
            ),
            Text(AddressExtension.ss58AddressFromBytes(data.recipient), style: text.dataAddress),
            QuantusBanner(tone: BannerTone.ember, message: l.zkWarning),
          ],
          if (review?.hasError == true)
            Text(l.zkError, style: text.body)
          else if (!payment || data != null) ...[
            const SizedBox(height: 16),
            Center(child: AnimatedUrQr(parts: ref.watch(zkFramesProvider(request)), fps: 10)),
            Text(request.fingerprint, textAlign: TextAlign.center, style: text.dataAddress),
          ] else
            const Center(child: Loader(size: 24)),
        ],
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: l.zkScan,
          onTap: payment && data == null
              ? null
              : () async {
                  final reply = await scanZk(context, ref, payment ? ZkKind.proof : ZkKind.nullifiers);
                  if (context.mounted && reply != null) Navigator.pop(context, reply);
                },
        ),
      ),
    );
  }
}
