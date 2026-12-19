import 'package:material_ui/material_ui.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/utils/hidden_amount.dart';

export 'package:wallet_core/utils/hidden_amount.dart' show hiddenAmountText;

class AmountDisplayWithConversion extends StatelessWidget {
  final CurrencyDisplayState amountDisplay;
  final CrossAxisAlignment alignment;
  final bool colorizeAmount;
  final Color? amountColor;
  final bool useTokenLogo;

  /// Masks the amounts with [hiddenAmountText]. Owned by the screen that
  /// offers the hide toggle — never read from a global setting here.
  final bool isHidden;

  const AmountDisplayWithConversion({
    super.key,
    required this.amountDisplay,
    this.alignment = CrossAxisAlignment.center,
    this.colorizeAmount = false,
    this.amountColor,
    this.useTokenLogo = false,
    this.isHidden = false,
  });

  @override
  Widget build(BuildContext context) {
    final text = context.themeTextV3;
    final colors = context.colorsV3;

    final primaryAmountColor = amountColor ?? (colorizeAmount ? colors.semanticSage : colors.textContent);
    const tokenLogoPrimarySize = 30.0;

    final primaryAmount = isHidden ? hiddenAmountText : amountDisplay.primaryAmount;
    final secondaryAmount = amountDisplay.secondaryAmount;

    final MainAxisAlignment mainAxisAlignment = switch (alignment) {
      CrossAxisAlignment.center => MainAxisAlignment.center,
      _ => MainAxisAlignment.start,
    };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: alignment,
      children: [
        Row(
          mainAxisAlignment: mainAxisAlignment,
          children: [
            if (useTokenLogo) ...[
              SvgPicture.asset(
                'assets/v2/uppercase_q.svg',
                width: tokenLogoPrimarySize,
                height: tokenLogoPrimarySize,
                colorFilter: ColorFilter.mode(colors.textContent, BlendMode.srcIn),
              ),
              const SizedBox(width: 4),
            ],
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: primaryAmount,
                    style: text.displayBalance.copyWith(color: primaryAmountColor),
                  ),
                  if (!useTokenLogo) ...[
                    const TextSpan(text: ' '),
                    TextSpan(
                      text: AppConstants.tokenSymbol,
                      style: text.amountHero.copyWith(color: primaryAmountColor),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
        if (secondaryAmount != null) ...[
          SizedBox(height: useTokenLogo ? 18 : 8),
          Text(
            '≈ ${isHidden ? hiddenAmountText : secondaryAmount}',
            style: useTokenLogo
                ? text.bodyLarge.copyWith(color: colors.textWhite.useOpacity(0.2))
                : text.body.copyWith(color: colors.textMuted),
          ),
        ],
      ],
    );
  }
}
