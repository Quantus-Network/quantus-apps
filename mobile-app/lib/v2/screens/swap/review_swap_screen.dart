import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:wallet_core/models/swap_preflight.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_progress_screen.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/swap/swap_confirmation.dart';
import 'package:wallet_core/swap/swap_review.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_summary.dart';

/// Shows a dry quote's terms. Confirming takes a live quote; when it
/// guarantees less or asks more than the one shown, the live terms replace
/// the shown ones and need a second confirmation. A swap out of QTC then sends the
/// deposit from [account]; in preflight the stand-in's deposit is made by hand
/// from the deposit screen, as the app cannot sign on its chain.
class ReviewSwapScreen extends ConsumerStatefulWidget {
  final Account account;
  final SwapQuote quote;

  const ReviewSwapScreen({super.key, required this.account, required this.quote});

  static Future<void> show(BuildContext context, {required Account account, required SwapQuote quote}) =>
      BottomSheetContainer.show<void>(
        context,
        builder: (_) => ReviewSwapScreen(account: account, quote: quote),
      );

  @override
  ConsumerState<ReviewSwapScreen> createState() => _ReviewSwapScreenState();
}

class _ReviewSwapScreenState extends ConsumerState<ReviewSwapScreen> {
  late SwapQuote _quote = widget.quote;
  late final _confirmation = SwapConfirmation(account: widget.account);
  bool _confirming = false;

  bool get _swapOut => _quote.fromToken.isQuantus;

  bool _sendsDeposit(SwapPreflight? preflight) => _swapOut && preflight == null;

  (Account, BigInt) get _feeKey => (widget.account, _quote.amountIn);

  /// Confirms the terms on screen, and says how it went: the swap's progress
  /// takes the review's place, live terms that are worse replace the ones
  /// shown, and what stopped it otherwise is said.
  Future<void> _confirm() async {
    final l10n = ref.read(l10nProvider);
    setState(() => _confirming = true);
    // Once its swap is confirmed the review is on its way out, with the
    // deposit still held back: it stays as it is while it leaves.
    var leaving = false;
    try {
      final route = ModalRoute.of(context)!;
      bool active() => mounted && route.isActive;
      final outcome = await _confirmation.confirm(ref, _quote, isActive: active);
      if (!active()) return;
      switch (outcome) {
        case SwapConfirmed(:final swap):
          leaving = true;
          Navigator.pushAndRemoveUntil(
            context,
            SwapProgressScreen.route(swap.id, account: widget.account),
            (route) => route.isFirst,
          );
        case SwapTooManyFollowed():
          context.showErrorToaster(message: l10n.swapTooManyFollowed(ActiveSwapsNotifier.maxFollowed));
        case SwapConfirmDropped():
          break;
        case SwapTermsChanged(:final quote):
          setState(() => _quote = quote);
          context.showWarningToaster(message: l10n.swapReviewPriceMoved);
        case SwapListingChanged():
          context.showErrorToaster(message: l10n.swapReviewListingChanged);
        case SwapNotAllowed():
          context.showErrorToaster(message: l10n.swapDisabledTitle);
        case SwapQuoteRefused(:final message):
          context.showErrorToaster(message: l10n.swapQuoteError(message));
        case SwapApprovalRequired():
          context.showErrorToaster(message: l10n.sendReviewAuthRequired);
        case SwapDepositFailed():
          context.showErrorToaster(message: l10n.sendReviewSubmitFailed);
      }
    } finally {
      if (mounted && !leaving) setState(() => _confirming = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(swapServiceProvider, (_, _) => _confirmation.serviceRebuilt());
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final fmt = ref.watch(numberFormattingServiceProvider);
    final quote = _quote;
    final from = quote.fromToken;
    final sendsDeposit = _sendsDeposit(ref.watch(swapPreflightProvider));
    final fee = sendsDeposit ? ref.watch(swapDepositFeeProvider(_feeKey)) : null;
    // The wallet holds this swap's deposit back from the account before it
    // is broadcast: the account is not judged short for the swap because of
    // it, while it goes out or once it has.
    final spendable = sendsDeposit
        ? _confirmation.spendableBesidesDeposit(
            ref.watch(effectiveBalanceProviderFamily(widget.account.accountId)).value,
          )
        : null;
    final available = ref.watch(remoteConfigProvider.select((c) => c.swapAvailable));
    final review = swapReviewOf(l10n, fmt, quote, available: available, fee: fee, spendable: spendable);

    return BottomSheetContainer(
      title: l10n.swapReviewTitle,
      centerTitle: true,
      footer: Padding(
        padding: const EdgeInsets.only(top: 16),
        child: QuantusButton.simple(
          label: _swapOut ? l10n.swapReviewConfirm : l10n.swapContinue,
          onTap: _confirm,
          isLoading: _confirming,
          isDisabled: review.blocked,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _QuoteCard(quote),
          SwapWarnings(quote: quote, slippageBps: quote.slippageBps),
          const SizedBox(height: 16),
          for (final row in review.rows)
            switch (row) {
              SwapRowText(:final label, :final value) => SwapDetailRow(label: label, value: value),
              SwapRowAddress(:final label, :final address) => SwapDetailRow(
                label: label,
                value: AddressFormattingService.formatAddress(address),
                monoValue: true,
              ),
            },
          if (review.total case final total?) ...[
            Divider(color: colors.borderHairline),
            DetailSummaryRow(
              label: l10n.swapReviewTotal,
              labelStyle: text.bodyEmphasis.copyWith(color: colors.textContent),
              value: formatSwapAmount(l10n, fmt, total, from, exact: true),
              valueStyle: text.bodyEmphasis.copyWith(color: colors.textContent),
              padding: const EdgeInsets.only(top: 8),
            ),
            if (review.totalUsd case final usd?)
              Text(
                usd,
                textAlign: TextAlign.end,
                style: text.caption.copyWith(color: colors.textMuted),
              ),
          ],
          const SizedBox(height: 20),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.info_outline, size: 16, color: colors.textMuted),
              const SizedBox(width: 8),
              Expanded(
                child: Text(review.toleranceNote, style: text.caption.copyWith(color: colors.textMuted)),
              ),
            ],
          ),
          if (review.feeFailed) ...[
            const SizedBox(height: 16),
            SwapFeeFailedRow(onRetry: () => ref.invalidate(swapDepositFeeProvider(_feeKey))),
          ],
          if (review.insufficient) ...[
            const SizedBox(height: 16),
            Text(l10n.swapReviewInsufficient(from.symbol), style: text.caption.copyWith(color: colors.semanticEmber)),
          ],
          if (!available) ...[
            const SizedBox(height: 16),
            Text(l10n.swapDisabledTitle, style: text.caption.copyWith(color: colors.semanticEmber)),
          ],
        ],
      ),
    );
  }
}

class _QuoteCard extends ConsumerWidget {
  const _QuoteCard(this.quote);

  final SwapQuote quote;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final fmt = ref.watch(numberFormattingServiceProvider);

    Widget side(SwapToken token, BigInt amount, double usd, {required bool end}) {
      return Expanded(
        child: Column(
          crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
          children: [
            SwapTokenLabel(token: token, end: end),
            const SizedBox(height: 16),
            Divider(height: 1, color: colors.borderHairline),
            const SizedBox(height: 16),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                end
                    ? fmt.formatAmount(amount, decimals: token.decimals)
                    : fmt.formatExactAmount(amount, decimals: token.decimals),
                style: text.amountRow.copyWith(color: colors.textContent),
              ),
            ),
            if (usd > 0) Text(formatSwapUsd(fmt, usd), style: text.caption.copyWith(color: colors.textMuted)),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: colors.bgSurface2, borderRadius: context.radiusV3.mdBorder),
      child: Row(
        children: [
          side(quote.fromToken, quote.amountIn, quote.amountInUsd, end: false),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Icon(Icons.arrow_forward, color: colors.textContent, size: 20),
          ),
          side(quote.toToken, quote.amountOut, quote.amountOutUsd, end: true),
        ],
      ),
    );
  }
}
