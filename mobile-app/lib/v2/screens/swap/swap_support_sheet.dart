import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/generated/version.g.dart';
import 'package:resonance_network_wallet/shared/utils/open_external_url.dart';
import 'package:resonance_network_wallet/v2/components/copy_icon_button.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_summary.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/senoti_client_provider.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/swap/swap_support.dart';

/// Opens the swap support sheet for [swap]: lets the user add an optional note,
/// records a receipt with Senoti, and opens the pre-filled 1Click support form.
Future<void> showSwapSupportSheet(BuildContext context, {required ActiveSwap swap}) {
  return BottomSheetContainer.show<void>(context, builder: (_) => _SwapSupportSheet(swap: swap));
}

class _SwapSupportSheet extends ConsumerStatefulWidget {
  final ActiveSwap swap;

  const _SwapSupportSheet({required this.swap});

  @override
  ConsumerState<_SwapSupportSheet> createState() => _SwapSupportSheetState();
}

class _SwapSupportSheetState extends ConsumerState<_SwapSupportSheet> {
  final _noteController = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    final swapService = ref.read(swapServiceProvider);
    final fmt = ref.read(numberFormattingServiceProvider);
    final senoti = ref.read(senotiClientProvider);
    final note = _noteController.text;
    try {
      final signedQuote = await findSignedQuoteForSwap(swapService, widget.swap);
      if (!mounted) return;
      final report = buildSwapSupportReport(
        swap: widget.swap,
        fmt: fmt,
        app: 'mobile',
        appVersion: '$appVersion+$appBuildNumber',
        now: clock.now(),
        userNote: note,
        signedQuote: signedQuote,
      );
      await submitSwapSupportReceipt(senoti: senoti, swap: widget.swap, report: report);
      if (!mounted) return;
      await openUrl(report.formUri.toString(), mode: LaunchMode.inAppBrowserView);
      if (mounted && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final fmt = ref.watch(numberFormattingServiceProvider);
    final order = widget.swap.order;
    final quote = order.quote;
    final pair =
        '${formatSwapAmount(l10n, fmt, quote.amountIn, quote.fromToken, exact: true)} → '
        '${formatSwapAmount(l10n, fmt, quote.amountOut, quote.toToken)}';

    return BottomSheetContainer(
      title: l10n.swapSupportSheetTitle,
      trailing: QuantusIconButton.ghost(
        icon: Icons.close,
        onTap: () => Navigator.pop(context),
        size: IconButtonSize.small,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.swapSupportSheetIntro, style: text.body.copyWith(color: colors.textMuted)),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: colors.bgSurface,
              borderRadius: context.radiusV3.mdBorder,
              border: Border.all(color: colors.borderHairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  l10n.swapSupportIncludedHeading.toUpperCase(),
                  style: text.labelMonogram.copyWith(color: colors.textMuted),
                ),
                const SizedBox(height: 8),
                SwapDetailRow(label: l10n.swapTitle, value: pair),
                SwapDetailRow(label: l10n.swapSupportStatusLabel, value: order.status.wire, monoValue: true),
                SwapDetailRow(
                  label: l10n.swapSupportCorrelationIdLabel,
                  value: AddressFormattingService.formatAddress(quote.correlationId),
                  monoValue: true,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      Text(l10n.swapSupportSwapIdLabel, style: text.body.copyWith(color: colors.textMuted)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          AddressFormattingService.formatAddress(order.depositAddress),
                          textAlign: TextAlign.right,
                          style: text.dataAddress.copyWith(color: colors.textContent),
                        ),
                      ),
                      const SizedBox(width: 8),
                      CopyIconButton(
                        text: order.depositAddress,
                        copiedMessage: l10n.swapDepositAddressCopied,
                        size: 28,
                        round: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 4),
                Text(l10n.swapSupportCopyDepositHint, style: text.caption.copyWith(color: colors.textMuted2)),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Text(l10n.swapSupportNoteLabel, style: text.headingRow.copyWith(color: colors.textContent)),
          const SizedBox(height: 8),
          QuantusTextField(
            controller: _noteController,
            hint: l10n.swapSupportNoteHint,
            enabled: !_submitting,
            maxLines: 3,
            textCapitalization: TextCapitalization.sentences,
          ),
          const SizedBox(height: 20),
          QuantusButton.simple(label: l10n.swapSupportContinue, onTap: _submit, isLoading: _submitting),
          const SizedBox(height: 8),
          Text(
            l10n.commonSupportScamWarning,
            textAlign: TextAlign.center,
            style: text.caption.copyWith(color: colors.textMuted2),
          ),
        ],
      ),
    );
  }
}
