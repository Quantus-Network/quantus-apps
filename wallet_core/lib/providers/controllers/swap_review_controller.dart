import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/swap_providers.dart';

class SwapReviewState {
  const SwapReviewState(
    this.quote, {
    required this.recommendedBps,
    this.updating = false,
    this.acknowledged = false,
    this.error,
  });

  final SwapQuote quote;
  final int recommendedBps;
  final bool updating;
  final bool acknowledged;
  final Object? error;
}

/// Both quotes fix the same amount. Measure deterioration in the other
/// amount without the refundable buffer, never against the USD price gap.
int recommendedSwapSlippage(SwapQuote previous, SwapQuote current) {
  final exactOutput = current.swapType == SwapType.exactOutput;
  final before = exactOutput ? previous.minAmountIn : previous.amountOut;
  final after = exactOutput ? current.minAmountIn : current.amountOut;
  final loss = exactOutput ? after - before : before - after;
  final reference = exactOutput ? after : before;
  final preset = swapSlippageOptionsBps.last;
  if (loss <= BigInt.zero || reference <= BigInt.zero) return preset;
  final movement = (loss * BigInt.from(10000) + reference - BigInt.one) ~/ reference;
  return movement.toInt().clamp(preset, 500);
}

/// Keeps a review's tolerance local to this swap. Only a fresh quote can
/// change the amounts and the guarantee shown to the user.
class SwapReviewController extends Notifier<SwapReviewState> {
  SwapReviewController(this.original);

  final SwapQuote original;

  @override
  SwapReviewState build() => SwapReviewState(original, recommendedBps: swapSlippageOptionsBps.last);

  void replaceTerms(SwapQuote quote) {
    state = SwapReviewState(quote, recommendedBps: recommendedSwapSlippage(state.quote, quote));
  }

  void toggleAcknowledgement() {
    if (state.updating) return;
    state = SwapReviewState(state.quote, recommendedBps: state.recommendedBps, acknowledged: !state.acknowledged);
  }

  Future<void> setTolerance(int bps) async {
    final previous = state;
    final quote = previous.quote;
    if (previous.updating || bps == quote.slippageBps) return;
    final service = ref.read(swapServiceProvider);
    state = SwapReviewState(quote, updating: true, recommendedBps: previous.recommendedBps);
    try {
      final updated = await service.getQuote(
        from: quote.fromToken,
        to: quote.toToken,
        swapType: quote.swapType,
        amount: quote.swapType == SwapType.exactOutput ? quote.amountOut : quote.amountIn,
        refundAddress: quote.refundAddress,
        recipient: quote.recipient,
        slippageBps: bps,
      );
      if (!ref.mounted) return;
      if (!identical(service, ref.read(swapServiceProvider))) {
        throw StateError('Swap service changed during review');
      }
      replaceTerms(updated);
    } catch (error) {
      quantusPrint('Swap tolerance update failed: $error');
      if (ref.mounted) state = SwapReviewState(quote, recommendedBps: previous.recommendedBps, error: error);
    }
  }
}

final swapReviewProvider = NotifierProvider.autoDispose.family<SwapReviewController, SwapReviewState, SwapQuote>(
  SwapReviewController.new,
);
