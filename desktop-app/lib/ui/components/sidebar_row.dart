import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// One selectable line of the sidebar: a title, with an optional line beneath
/// it and optional widgets before and after.
///
/// An account's row has its title in full strength, and in the heavier weight
/// while it is selected. A row that is not an account ([isSecondary]) is
/// quieter until it is selected. The selected row is lifted on a soft ground
/// with a hairline round it. With no [onTap] it is only shown: no click,
/// hover or keyboard focus reaches it.
class SidebarRow extends StatelessWidget {
  const SidebarRow({
    super.key,
    required this.title,
    required this.onTap,
    this.isSelected = false,
    this.isSecondary = false,
    this.subtitle,
    this.leading,
    this.trailing,
    this.titleEditor,
  });

  final String title;
  final VoidCallback? onTap;
  final bool isSelected;
  final bool isSecondary;
  final Widget? subtitle;
  final Widget? leading;
  final Widget? trailing;

  /// Shown in the title's place while the title is being typed over.
  final Widget? titleEditor;

  /// The space between the row's sides and what it holds.
  static const double padding = 8;

  /// How far the editor reaches above and below the title's line.
  static const double _editorOutset = 3;

  /// The title, or its editor over the line the title takes, so the row
  /// keeps its height and the rows below stay where they are.
  Widget _titleOrEditor(TextStyle titleStyle) {
    final title = Text(this.title, style: titleStyle, maxLines: 1, overflow: TextOverflow.ellipsis);
    final editor = titleEditor;
    if (editor == null) return title;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        SizedBox(
          width: double.infinity,
          child: Visibility.maintain(visible: false, child: title),
        ),
        Positioned(left: 0, right: 0, top: -_editorOutset, bottom: -_editorOutset, child: editor),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final borderRadius = context.radiusV3.smBorder;
    final titleStyle = isSecondary
        ? text.body.copyWith(color: isSelected ? colors.textContent : colors.textMuted)
        : (isSelected ? text.bodyEmphasis : text.body).copyWith(color: colors.textContent);

    return Semantics(
      button: onTap != null,
      selected: isSelected,
      child: Material(
        color: isSelected ? colors.bgSurface : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: isSelected ? BorderSide(color: colors.borderHairline) : BorderSide.none,
        ),
        child: InkWell(
          // The editor has the focus inside the row, so the row has it too.
          // An editor taken away while it has the focus never tells the row
          // it has lost it, and the row would stay drawn focused (finding
          // 75): the row starts afresh whenever the editor comes or goes.
          key: ValueKey(titleEditor != null),
          onTap: onTap,
          borderRadius: borderRadius,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: padding, vertical: padding),
            child: Row(
              spacing: 11,
              children: [
                ?leading,
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 3,
                    children: [_titleOrEditor(titleStyle), ?subtitle],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
