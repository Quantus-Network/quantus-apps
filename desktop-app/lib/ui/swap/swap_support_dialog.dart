import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/generated/version.g.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/ui/activity/inspector_parts.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/copy_action.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/summary_row.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/senoti_client_provider.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/swap/swap_support.dart';

/// Opens a centred dialog for [swap]: shows the swap details that will be
/// shared, lets the user add an optional note, sends a receipt to Senoti, and
/// opens the pre-filled 1Click support form in the browser.
Future<void> showSwapSupportDialog(BuildContext context, {required ActiveSwap swap}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: context.colorsV3.bgVoid.useOpacity(0.55),
    transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    pageBuilder: (_, _, _) => Center(
      child: SingleChildScrollView(
        clipBehavior: Clip.none,
        child: SwapSupportDialog(swap: swap),
      ),
    ),
  );
}

class SwapSupportDialog extends ConsumerStatefulWidget {
  const SwapSupportDialog({super.key, required this.swap});

  final ActiveSwap swap;

  static const double width = 480;
  static const submitKey = Key('swap-support-submit');

  @override
  ConsumerState<SwapSupportDialog> createState() => _SwapSupportDialogState();
}

class _SwapSupportDialogState extends ConsumerState<SwapSupportDialog> {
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
    final openExternalUrl = ref.read(openExternalUrlProvider);
    final note = _noteController.text;
    try {
      final signedQuote = await findSignedQuoteForSwap(swapService, widget.swap);
      if (!mounted) return;
      final report = buildSwapSupportReport(
        swap: widget.swap,
        fmt: fmt,
        app: 'desktop',
        appVersion: appVersion,
        now: clock.now(),
        userNote: note,
        signedQuote: signedQuote,
      );
      await submitSwapSupportReceipt(senoti: senoti, swap: widget.swap, report: report);
      if (!mounted) return;
      await openExternalUrl(report.formUri);
      if (mounted) Navigator.of(context).pop();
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
    final mono = text.dataAddress.copyWith(height: 1.3, letterSpacing: 0.3, color: colors.textContent);

    return DialogFrame(
      title: l10n.swapSupportSheetTitle,
      width: SwapSupportDialog.width,
      onClose: () => Navigator.of(context).pop(),
      closeLabel: l10n.commonClose,
      buttons: [
        SheetButton(
          label: l10n.commonCancel,
          kind: SheetButtonKind.secondary,
          onTap: () => Navigator.of(context).pop(),
        ),
        SheetButton(
          key: SwapSupportDialog.submitKey,
          label: l10n.swapSupportContinue,
          isLoading: _submitting,
          onTap: () => unawaited(_submit()),
        ),
      ],
      children: [
        Text(l10n.swapSupportSheetIntro, style: text.body.copyWith(height: 1.5, color: colors.textMuted)),
        const SizedBox(height: 14),
        const MenuDivider(),
        const SizedBox(height: 4),
        FigureRow(label: l10n.swapTitle, value: pair),
        FigureRow(label: l10n.swapSupportStatusLabel, value: order.status.wire, isQuiet: true),
        FigureRow(label: l10n.swapSupportCorrelationIdLabel, value: quote.correlationId, isQuiet: true),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: CapsText(
                l10n.swapSupportSwapIdLabel,
                style: inspectorCapsStyle(context).copyWith(letterSpacing: 1.4),
              ),
            ),
            CopyAction(text: order.depositAddress, copyLabel: l10n.receiveCopy, copiedLabel: l10n.desktopCopied),
          ],
        ),
        const SizedBox(height: 4),
        Text(order.depositAddress, style: mono),
        const SizedBox(height: 6),
        Text(l10n.swapSupportCopyDepositHint, style: text.caption.copyWith(color: colors.textMuted2)),
        const SizedBox(height: 14),
        Text(l10n.swapSupportNoteLabel, style: text.bodyEmphasis.copyWith(color: colors.textContent)),
        const SizedBox(height: 8),
        QuantusTextField(
          controller: _noteController,
          hint: l10n.swapSupportNoteHint,
          enabled: !_submitting,
          maxLines: 3,
          textStyle: text.body,
          fillColor: colors.bgVoid,
          borderRadius: context.radiusV3.smBorder,
        ),
        const SizedBox(height: 12),
        Text(l10n.commonSupportScamWarning, style: text.caption.copyWith(color: colors.textMuted)),
      ],
    );
  }
}
