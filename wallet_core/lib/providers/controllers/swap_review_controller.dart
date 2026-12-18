import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/swap_providers.dart';

class SwapReviewState {
  const SwapReviewState(this.quote, {this.updating = false, this.acknowledged = false, this.error});

  final SwapQuote quote;
  final bool updating;
  final bool acknowledged;
  final Object? error;
}

/// Keeps a review's tolerance local to this swap. Only a fresh quote can
/// change the amounts and the guarantee shown to the user.
class SwapReviewController extends Notifier<SwapReviewState> {
  SwapReviewController(this.original);

  final SwapQuote original;

  @override
  SwapReviewState build() => SwapReviewState(original);

  void replaceTerms(SwapQuote quote) {
    state = SwapReviewState(quote);
  }

  void toggleAcknowledgement() {
    if (state.updating) return;
    state = SwapReviewState(state.quote, acknowledged: !state.acknowledged);
  }

  Future<void> setTolerance(int bps) async {
    final quote = state.quote;
    if (state.updating || bps == quote.slippageBps) return;
    final service = ref.read(swapServiceProvider);
    state = SwapReviewState(quote, updating: true);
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
      if (ref.mounted) state = SwapReviewState(quote, error: error);
    }
  }
}

final swapReviewProvider = NotifierProvider.autoDispose.family<SwapReviewController, SwapReviewState, SwapQuote>(
  SwapReviewController.new,
);
