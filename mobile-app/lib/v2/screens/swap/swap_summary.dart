import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/v2/components/link_button.dart';
import 'package:resonance_network_wallet/v2/components/token_icon.dart';
import 'package:wallet_core/providers/swap_providers.dart';

class SwapTokenLabel extends StatelessWidget {
  const SwapTokenLabel({super.key, required this.token});

  final SwapToken token;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        TokenIcon(token: token),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                token.symbol,
                style: text.bodyEmphasis.copyWith(color: colors.textContent),
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                token.networkName,
                style: text.caption.copyWith(color: colors.textMuted),
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Pay/receive summary of a swap, shared by the review, progress and failed screens.
class SwapAmountsCard extends ConsumerWidget {
  static const _arrowAsset = 'assets/v2/swap_arrow_down.svg';

  final SwapQuote quote;
  final String payLabel;
  final String receiveLabel;
  final BigInt? amountOut;
  final bool receiveDimmed;

  const SwapAmountsCard({
    super.key,
    required this.quote,
    required this.payLabel,
    required this.receiveLabel,
    this.amountOut,
    this.receiveDimmed = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colorsV3;
    return Container(
      decoration: BoxDecoration(color: colors.bgSurface, borderRadius: context.radiusV3.pillBorder),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Column(
            children: [
              _row(context, ref, quote.fromToken, quote.amountIn, payLabel, dimmed: false, exact: true),
              Container(height: 4, color: colors.bgVoid),
              _row(context, ref, quote.toToken, amountOut ?? quote.amountOut, receiveLabel, dimmed: receiveDimmed),
            ],
          ),
          Container(
            width: 32,
            height: 32,
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: colors.bgVoid, shape: BoxShape.circle),
            child: SvgPicture.asset(_arrowAsset, colorFilter: ColorFilter.mode(colors.textContent, BlendMode.srcIn)),
          ),
        ],
      ),
    );
  }

  Widget _row(
    BuildContext context,
    WidgetRef ref,
    SwapToken token,
    BigInt amount,
    String label, {
    required bool dimmed,
    bool exact = false,
  }) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          TokenIcon(token: token),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label.toUpperCase(), style: text.labelMonogram.copyWith(color: colors.textMuted)),
                const SizedBox(height: 8),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(
                    formatSwapAmount(
                      ref.watch(l10nProvider),
                      ref.watch(numberFormattingServiceProvider),
                      amount,
                      token,
                      exact: exact,
                    ),
                    style: text.amountHero.copyWith(color: dimmed ? colors.textMuted2 : colors.textContent),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Says the deposit's chain fee could not be fetched; [onRetry] asks again.
class SwapFeeFailedRow extends ConsumerWidget {
  final VoidCallback onRetry;

  const SwapFeeFailedRow({super.key, required this.onRetry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    return Row(
      children: [
        Expanded(
          child: Text(
            l10n.swapReviewFeeFailed,
            style: context.themeTextV3.caption.copyWith(color: context.colorsV3.semanticEmber),
          ),
        ),
        LinkButton(label: l10n.commonRetry, onTap: onRetry),
      ],
    );
  }
}

/// What a swap with a tolerance of [slippageBps] is warned about, one banner
/// each, [quote] being its quote once there is one; nothing when it has no
/// warning.
class SwapWarnings extends ConsumerWidget {
  final SwapQuote? quote;
  final int slippageBps;

  const SwapWarnings({super.key, required this.quote, required this.slippageBps});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      children: [
        for (final warning in swapWarningsOf(ref.watch(l10nProvider), quote: quote, slippageBps: slippageBps))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: QuantusBanner(tone: warning.isSevere ? BannerTone.ember : BannerTone.sand, message: warning.message),
          ),
      ],
    );
  }
}

/// Label/value line of a swap summary; [monoLabel] gives the uppercase mono
/// label of the review screen.
class SwapDetailRow extends StatelessWidget {
  final String label;
  final String value;
  final bool monoLabel;
  final bool monoValue;
  final bool caution;

  const SwapDetailRow({
    super.key,
    required this.label,
    required this.value,
    this.monoLabel = false,
    this.monoValue = false,
    this.caution = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    return DetailSummaryRow(
      label: monoLabel ? label.toUpperCase() : label,
      value: value,
      labelFlex: 1,
      valueFlex: 1,
      labelStyle: (monoLabel ? text.dataAddress : text.caption).copyWith(
        color: caution ? colors.semanticSand : colors.textMuted,
      ),
      valueStyle: (monoValue ? text.dataAddress : text.labelChip).copyWith(
        color: caution ? colors.semanticSand : colors.textContent,
      ),
    );
  }
}
