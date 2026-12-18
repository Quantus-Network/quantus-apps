import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/models/fiat_currency.dart';
import 'package:wallet_core/providers/swap_providers.dart';

/// One line of a swap's terms: a [label] and what stands beside it. What the
/// lines hold is said here; each app draws them its own way.
@immutable
sealed class SwapRow {
  const SwapRow(this.label);

  final String label;
}

/// A figure or other short text.
class SwapRowText extends SwapRow {
  const SwapRowText(super.label, this.value);

  final String value;

  @override
  bool operator ==(Object other) => other is SwapRowText && other.label == label && other.value == value;

  @override
  int get hashCode => Object.hash(label, value);

  @override
  String toString() => 'SwapRowText($label, $value)';
}

/// An [address], whole: on another chain, or the account's own in preflight.
/// An app shortens it or not as it does its addresses.
class SwapRowAddress extends SwapRow {
  const SwapRowAddress(super.label, this.address);

  final String address;

  @override
  bool operator ==(Object other) => other is SwapRowAddress && other.label == label && other.address == address;

  @override
  int get hashCode => Object.hash(label, address);

  @override
  String toString() => 'SwapRowAddress($label, $address)';
}

String formatSwapUsd(NumberFormattingService fmt, double usd) {
  final belowCent = usd > 0 && usd < 0.01;
  final amount = FiatCurrency.usd.format(fmt.formatHundredths(belowCent ? 1 : (usd * 100).round()));
  return belowCent ? '<$amount' : amount;
}

String _toleranceNote(AppLocalizations l10n, NumberFormattingService fmt, SwapQuote quote) {
  final percent = slippagePercentLabel(quote.slippageBps);
  if (quote.swapType == SwapType.exactOutput) {
    final buffer = formatSwapAmount(l10n, fmt, quote.amountIn - quote.minAmountIn, quote.fromToken, exact: true);
    return l10n.swapReviewUnusedRefunded(buffer, percent);
  }
  final difference = quote.amountOut - quote.minAmountOut;
  final allowance = quote.amountOutUsd > 0 && quote.amountOut > BigInt.zero
      ? formatSwapUsd(fmt, quote.amountOutUsd * (difference / quote.amountOut))
      : formatSwapAmount(l10n, fmt, difference, quote.toToken, exact: true);
  return l10n.swapReviewTolerance(allowance, percent);
}

List<SwapRowText> swapQuoteFeeRowsOf(AppLocalizations l10n, NumberFormattingService fmt, SwapQuote quote) => [
  if (quote.feeBps > 0)
    SwapRowText(l10n.swapReviewSwapFee, formatSwapAmount(l10n, fmt, quote.feeAmount, quote.fromToken)),
  if (quote.withdrawFee > BigInt.zero)
    SwapRowText(l10n.swapReviewWithdrawalFee, formatSwapAmount(l10n, fmt, quote.withdrawFee, quote.toToken)),
];

/// A quote's terms as its review lists them, and whether it can be confirmed.
@immutable
class SwapReview {
  const SwapReview({
    required this.rows,
    required this.toleranceNote,
    required this.highImpactBps,
    required this.total,
    required this.feeFailed,
    required this.insufficient,
    required this.blocked,
  });

  final List<SwapRow> rows;

  final String toleranceNote;
  final int? highImpactBps;

  bool needsWarning(int toleranceBps, int recommendedBps) => highImpactBps != null && toleranceBps < recommendedBps;
  final BigInt? total;

  /// Whether the deposit's chain fee could not be had, and is to be asked for
  /// again.
  final bool feeFailed;

  /// Whether the account cannot cover the payment with its chain fee.
  final bool insufficient;

  /// Whether the swap cannot be confirmed as things stand.
  final bool blocked;
}

/// The review of [quote]. Where the app sends the deposit itself, as for a
/// swap out of QTC, [fee] is its chain fee as far as it is known and
/// [spendable] what the account can spend, once known; both are null where
/// the deposit is made by hand. Nothing can be confirmed where swaps are not
/// [available], or while the app's own deposit cannot be told to be covered.
SwapReview swapReviewOf(
  AppLocalizations l10n,
  NumberFormattingService fmt,
  SwapQuote quote, {
  required bool available,
  required AsyncValue<BigInt>? fee,
  required BigInt? spendable,
}) {
  final from = quote.fromToken;
  final to = quote.toToken;
  final swapOut = from.isQuantus;
  final quantus = swapOut ? from : to;
  final foreign = swapOut ? to : from;
  final sendsDeposit = fee != null;
  final feeValue = fee?.value;
  final highImpact = swapHighImpactOf(quote);
  final total = !sendsDeposit
      ? quote.amountIn
      : feeValue == null
      ? null
      : quote.amountIn + feeValue;
  final insufficient = feeValue != null && spendable != null && quote.amountIn > swapMaxIn(spendable, feeValue);
  String amount(BigInt value, SwapToken token) => formatSwapAmount(l10n, fmt, value, token);

  return SwapReview(
    rows: [
      SwapRowText(
        l10n.swapRate,
        l10n.swapRateLabel(
          quantus.symbol,
          fmt.formatAmount(swapQuoteRate(quote), decimals: foreign.decimals),
          foreign.symbol,
        ),
      ),
      ...swapQuoteFeeRowsOf(l10n, fmt, quote),
      if (swapOut)
        SwapRowAddress(l10n.swapReviewRecipient, quote.recipient)
      else
        SwapRowAddress(l10n.swapRefundTo, quote.refundAddress),
      if (fee != null)
        SwapRowText(
          l10n.swapReviewDepositFee,
          fee.hasError ? l10n.swapReviewFeeUnavailable : (feeValue == null ? '…' : amount(feeValue, from)),
        ),
      if (highImpact != null) SwapRowText(l10n.swapReviewImpact, l10n.commonPercent(slippagePercentLabel(highImpact))),
      SwapRowText(l10n.swapSlippageTitle, l10n.commonPercent(slippagePercentLabel(quote.slippageBps))),
      SwapRowText(l10n.swapReviewGuaranteedMinimum, amount(quote.minAmountOut, to)),
      if (quote.refundFee > BigInt.zero) SwapRowText(l10n.swapReviewRefundFee, amount(quote.refundFee, from)),
    ],
    highImpactBps: highImpact,
    toleranceNote: _toleranceNote(l10n, fmt, quote),
    total: total,
    feeFailed: fee != null && fee.hasError,
    insufficient: insufficient,
    blocked: !available || sendsDeposit && (feeValue == null || spendable == null || insufficient),
  );
}
