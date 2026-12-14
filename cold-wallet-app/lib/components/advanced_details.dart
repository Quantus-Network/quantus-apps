import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// The ADVANCED row under a review. It opens a sheet of what a signer never
/// checks by eye, listed plainly for the rare reader who wants it. [lines] is
/// called when the sheet opens.
class AdvancedDetails extends StatelessWidget {
  final List<String> Function() lines;

  const AdvancedDetails({super.key, required this.lines});

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => BottomSheetContainer.show<void>(
        context,
        builder: (ctx) => BottomSheetContainer(
          title: 'Advanced',
          child: Text(lines().join('\n'), style: text.dataAddress.copyWith(color: colors.textMuted)),
        ),
      ),
      child: Row(
        children: [
          Text('ADVANCED', style: text.labelData.copyWith(color: colors.textMuted)),
          const SizedBox(width: 6),
          QuantusIcon(QuantusIcons.chevronRight, size: 18, color: colors.textMuted),
        ],
      ),
    );
  }
}
