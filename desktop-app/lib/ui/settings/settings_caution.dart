import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// What a Settings step says before it does something that cannot be taken
/// back: a small warning line in capitals, a headline, and numbered lines.
class SettingsCaution extends StatelessWidget {
  const SettingsCaution({super.key, required this.eyebrow, required this.headline, required this.lines});

  final String eyebrow;
  final String headline;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final tint = colors.accentFlare;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Icon(CupertinoIcons.exclamationmark_triangle, size: 13, color: tint),
            const SizedBox(width: 8),
            CapsText(eyebrow, style: text.dataAddress.copyWith(height: 1, letterSpacing: 2.4, color: tint)),
          ],
        ),
        const SizedBox(height: 14),
        Text(
          headline,
          style: text.titleHero.copyWith(fontSize: 26, height: 1.05, letterSpacing: -0.65, color: colors.textWhite),
        ),
        const SizedBox(height: 22),
        for (final (index, line) in lines.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 34,
                  child: Text(
                    (index + 1).toString().padLeft(2, '0'),
                    style: text.dataAddress.copyWith(height: 1.5, color: tint),
                  ),
                ),
                Expanded(
                  child: Text(line, style: text.body.copyWith(height: 1.5, color: colors.textContent)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
