import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Blurs [MnemonicGrid] until [isRevealed]; callers own the reveal state.
class MnemonicRevealGrid extends StatelessWidget {
  final List<String> words;
  final bool isRevealed;
  final String revealHint;
  final String? hideHint;
  final VoidCallback onToggle;

  const MnemonicRevealGrid({
    super.key,
    required this.words,
    required this.isRevealed,
    required this.revealHint,
    this.hideHint,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return GestureDetector(
      onTap: onToggle,
      behavior: HitTestBehavior.opaque,
      child: Column(
        children: [
          Stack(
            alignment: Alignment.center,
            children: [
              MnemonicGrid(words: words, isRevealed: isRevealed),
              if (!isRevealed)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                  decoration: BoxDecoration(
                    color: colors.bgVoid.useOpacity(0.92),
                    borderRadius: context.radiusV3.mdBorder,
                    border: Border.all(color: colors.borderEmphasis),
                  ),
                  child: Text(revealHint, style: text.headingRow.copyWith(color: colors.textContent)),
                ),
            ],
          ),
          if (hideHint case final hint? when isRevealed) ...[
            const SizedBox(height: 16),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.visibility_off_outlined, size: 18, color: colors.textMuted),
                const SizedBox(width: 8),
                Text(hint, style: text.body.copyWith(color: colors.textMuted)),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
