import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/link_button.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_checkbox.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_slippage_sheet.dart';
import 'package:wallet_core/models/swap_preflight.dart';
import 'package:wallet_core/providers/controllers/swap_review_controller.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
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

  @override
  ConsumerState<ReviewSwapScreen> createState() => _ReviewSwapScreenState();
}

class _ReviewSwapScreenState extends ConsumerState<ReviewSwapScreen> {
  late final _session = swapReviewProvider(widget.quote);
  SwapQuote get _quote => ref.read(_session).quote;
  late final _confirmation = SwapConfirmation(account: widget.account);
  bool _confirming = false;

  bool get _swapOut => _quote.fromToken.isQuantus;

  bool _sendsDeposit(SwapPreflight? preflight) => _swapOut && preflight == null;

  (Account, BigInt) get _feeKey => (widget.account, _quote.amountIn);

  Future<void> _adjust() async {
    if (_confirming || ref.read(_session).updating) return;
    final bps = await showSwapSlippageSheet(context, reviewBps: _quote.slippageBps);
    if (!mounted || bps == null) return;
    await _refresh(bps);
  }

  Future<void> _refresh(int bps) async {
    if (_confirming || ref.read(_session).updating || bps == _quote.slippageBps) return;
    await ref.read(_session.notifier).setTolerance(bps);
  }

  /// Confirms the terms on screen, and says how it went: the swap's progress
  /// takes the review's place, live terms that are worse replace the ones
  /// shown, and what stopped it otherwise is said.
  Future<void> _confirm() async {
    final l10n = ref.read(l10nProvider);
    if (_confirming || ref.read(_session).updating) return;
    final route = ModalRoute.of(context)!;
    setState(() => _confirming = true);
    // Once its swap is confirmed the review is on its way out, with the
    // deposit still held back: it stays as it is while it leaves.
    var leaving = false;
    try {
      final outcome = await _confirmation.confirm(ref, _quote, isActive: () => mounted && route.isActive);
      if (!mounted || !route.isActive) return;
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
          ref.read(_session.notifier).replaceTerms(quote);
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
    final session = ref.watch(_session);
    final quote = session.quote;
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

    final warning = review.highImpactBps != null;
    final adjusted = quote.slippageBps != widget.quote.slippageBps;
    final exactOutput = quote.swapType == SwapType.exactOutput;
    final busy = _confirming || session.updating;
    final percent = slippagePercentLabel(quote.slippageBps);
    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.swapReviewTitle),
      mainContent: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 24),
            SwapAmountsCard(quote: quote, payLabel: l10n.swapYouPay, receiveLabel: l10n.swapYouReceive),
            SwapWarnings(quote: null, slippageBps: quote.slippageBps),
            const SizedBox(height: 32),
            for (final row in review.rows)
              switch (row) {
                SwapRowText(:final label, :final value) => SwapDetailRow(
                  label: label,
                  value: value,
                  monoLabel: true,
                  caution: label == l10n.swapReviewImpact,
                ),
                SwapRowAddress(:final label, :final address) => SwapDetailRow(
                  label: label,
                  value: AddressFormattingService.formatAddress(address),
                  monoLabel: true,
                  monoValue: true,
                ),
              },
            if (sendsDeposit && review.total != null)
              SwapDetailRow(
                label: l10n.swapReviewTotal,
                value: formatSwapAmount(l10n, fmt, review.total!, from, exact: true),
                monoLabel: true,
              ),
            const SizedBox(height: 16),
            if (warning) ...[
              QuantusBanner(
                tone: BannerTone.sand,
                label: l10n.swapReviewHighImpact,
                message: l10n.swapReviewHighImpactBody,
                action: QuantusButton.simple(
                  label: l10n.swapReviewAdjust,
                  variant: ButtonVariant.staged,
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                  textStyle: text.caption.copyWith(color: colors.semanticSand),
                  onTap: busy ? null : _adjust,
                ),
              ),
              const SizedBox(height: 20),
              IgnorePointer(
                ignoring: busy,
                child: SettingsCheckbox(
                  label: l10n.swapReviewAcknowledge,
                  checked: session.acknowledged,
                  onTap: ref.read(_session.notifier).toggleAcknowledgement,
                ),
              ),
              const SizedBox(height: 16),
            ],
            if (adjusted) ...[
              QuantusBanner(
                tone: warning ? BannerTone.glacier : BannerTone.sage,
                leading: Icon(Icons.check, color: warning ? colors.semanticGlacier : colors.semanticSage, size: 20),
                message: exactOutput
                    ? l10n.swapReviewChangedInput(
                        percent,
                        formatSwapAmount(l10n, fmt, quote.amountIn, from, exact: true),
                      )
                    : l10n.swapReviewChanged(percent, formatSwapAmount(l10n, fmt, quote.minAmountOut, quote.toToken)),
                action: LinkButton(
                  label: l10n.swapReviewUndo,
                  onTap: busy ? null : () => _refresh(widget.quote.slippageBps),
                ),
              ),
              if (exactOutput) const SizedBox(height: 16),
            ],
            if ((!warning && !adjusted) || exactOutput)
              Text(review.toleranceNote, style: text.caption.copyWith(color: colors.textMuted)),
            if (session.error case final error?) ...[
              const SizedBox(height: 8),
              Text(
                l10n.swapQuoteError(describeSwapError(l10n, error)),
                style: text.caption.copyWith(color: colors.semanticEmber),
              ),
            ],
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
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QuantusButton.simple(
              label: warning
                  ? l10n.swapReviewAnyway
                  : _swapOut
                  ? l10n.swapReviewConfirm
                  : l10n.swapContinue,
              onTap: _confirm,
              isLoading: busy,
              isDisabled: review.blocked || session.updating || (warning && !session.acknowledged),
            ),
            const SizedBox(height: 4),
            QuantusButton.simple(
              label: l10n.commonCancel,
              variant: ButtonVariant.underline,
              onTap: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }
}
