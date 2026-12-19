import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Every sheet's frame inside its margins: the [header] with a hairline under
/// it, the sheet's [body], then a [footer] with its buttons under another
/// hairline. Only the body scrolls, between the two hairlines, fading where
/// there is more of it; the header and the buttons stay in place. A sheet
/// with no buttons has no footer, and no hairline at its foot.
///
/// A step drawn under its parent's header leaves out [header]: the parent
/// gives the step its room as its body, with [bodyScrolls] off, and the step
/// puts its own body and footer in a scaffold of its own.
class SheetScaffold extends StatelessWidget {
  const SheetScaffold({super.key, this.header, required this.body, this.footer, this.bodyScrolls = true});

  final Widget? header;
  final Widget body;
  final SheetFooter? footer;

  /// Whether the scaffold scrolls the body. Off for a body that shares out
  /// its room itself, such as one holding a list that scrolls on its own.
  final bool bodyScrolls;

  static const headerRuleKey = Key('sheet-header-rule');
  static const footerRuleKey = Key('sheet-footer-rule');

  /// From the header's foot to its hairline.
  static const double headerRuleGap = 20;

  /// From the header's hairline to the body.
  static const double bodyGap = 28;

  /// From the body to the footer's hairline, and from that to the buttons.
  static const double footerGap = 24;

  @override
  Widget build(BuildContext context) {
    final header = this.header;
    final footer = this.footer;
    final rule = context.colorsV3.borderHairline;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) ...[
          header,
          const SizedBox(height: headerRuleGap),
          ColoredBox(key: headerRuleKey, color: rule, child: const SizedBox(height: 1)),
          const SizedBox(height: bodyGap),
        ],
        Flexible(
          child: bodyScrolls ? ScrollEdgeFade(child: SingleChildScrollView(child: body)) : body,
        ),
        if (footer != null) ...[
          const SizedBox(height: footerGap),
          ColoredBox(key: footerRuleKey, color: rule, child: const SizedBox(height: 1)),
          const SizedBox(height: footerGap),
          footer,
        ],
      ],
    );
  }
}

/// A sheet's foot, under the hairline [SheetScaffold] draws: the sheet's own
/// controls ([leading]) at the start, then a [note] of what the buttons
/// depend on, or the [error] that stopped them, then the [buttons] at the
/// bottom right, the default one last.
class SheetFooter extends StatelessWidget {
  const SheetFooter({
    super.key,
    this.leading = const [],
    this.note,
    this.error,
    this.wrap = false,
    required this.buttons,
  }) : assert(note == null || error == null, 'A footer says one thing beside its buttons');

  final List<Widget> leading;
  final Widget? note;

  /// What went wrong, said in the note's place.
  final String? error;
  final bool wrap;
  final List<Widget> buttons;

  /// The space between the buttons, and between the controls at the start.
  static const double gap = 10;

  @override
  Widget build(BuildContext context) {
    final error = this.error;
    final note = error == null
        ? this.note
        : Text(error, style: context.themeTextV3.body.copyWith(color: context.colorsV3.semanticEmber));

    if (wrap) {
      return SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: gap,
          runSpacing: gap,
          children: [...leading, ?note, ...buttons],
        ),
      );
    }
    return Row(
      children: [
        for (final (index, control) in leading.indexed) ...[if (index > 0) const SizedBox(width: gap), control],
        Expanded(
          child: note == null
              ? const SizedBox.shrink()
              : Padding(
                  padding: EdgeInsets.only(left: leading.isEmpty ? 0 : 12, right: 16),
                  child: note,
                ),
        ),
        for (final (index, button) in buttons.indexed) ...[if (index > 0) const SizedBox(width: gap), button],
      ],
    );
  }
}
