import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/recovery_phrase_input.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// The large headline of an onboarding page after Welcome.
class OnboardingHeadline extends StatelessWidget {
  const OnboardingHeadline(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: context.themeTextV3.titleHero.copyWith(
        fontSize: 44,
        height: 1.05,
        letterSpacing: -1.1,
        color: context.colorsV3.textWhite,
      ),
    );
  }
}

/// The muted sentence under an [OnboardingHeadline].
class OnboardingLede extends StatelessWidget {
  const OnboardingLede(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: context.themeTextV3.bodyLarge.copyWith(
        height: 1.45,
        letterSpacing: 0.2,
        color: context.colorsV3.textContent.useOpacity(0.6),
      ),
    );
  }
}

/// The left side of a split onboarding page after Welcome: a small line in
/// capitals, the [OnboardingHeadline], the [OnboardingLede] and the [tips],
/// each after an arrow.
class OnboardingWords extends StatelessWidget {
  const OnboardingWords({
    super.key,
    required this.eyebrow,
    required this.headline,
    required this.lede,
    required this.tips,
  });

  final String eyebrow;
  final String headline;
  final String lede;
  final List<String> tips;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    TextStyle label(Color color) => RecoveryPhraseInput.labelStyle(context, color);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        CapsText(
          eyebrow,
          style: context.themeTextV3.dataAddress.copyWith(color: colors.accentFlare, letterSpacing: 2.4, height: 1),
        ),
        const SizedBox(height: 18),
        OnboardingHeadline(headline),
        const SizedBox(height: 14),
        OnboardingLede(lede),
        const SizedBox(height: 28),
        for (final tip in tips)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                ExcludeSemantics(child: Text('→', style: label(colors.accentFlare))),
                const SizedBox(width: 10),
                Expanded(child: CapsText(tip, style: label(colors.textMuted))),
              ],
            ),
          ),
      ],
    );
  }
}
