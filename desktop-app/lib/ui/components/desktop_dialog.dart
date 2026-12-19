import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Asks a question, or gives a notice, in a [DesktopDialog] centred over the
/// window.
///
/// True when the action is chosen; false when Cancel is, or the dialog goes
/// without an answer. Without [cancelLabel] it is a notice: the action, as
/// Close, is its only button. Unless [barrierDismissible], only a button
/// closes it: Escape and a click outside do nothing.
Future<bool> showDesktopDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String actionLabel,
  String? cancelLabel,
  bool isDestructive = false,
  bool barrierDismissible = false,
}) async {
  final chosen = await showGeneralDialog<bool>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: barrierDismissible ? MaterialLocalizations.of(context).modalBarrierDismissLabel : null,
    barrierColor: context.colorsV3.bgVoid.useOpacity(0.55),
    transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    // Scrolls rather than overflows when taller than the window (large text
    // in a small window). Unclipped, so the frame keeps its shadow.
    pageBuilder: (_, _, _) => Center(
      child: SingleChildScrollView(
        clipBehavior: Clip.none,
        child: DesktopDialog(
          title: title,
          body: body,
          actionLabel: actionLabel,
          cancelLabel: cancelLabel,
          isDestructive: isDestructive,
        ),
      ),
    ),
  );
  return chosen ?? false;
}

/// The dialog of [showDesktopDialog], on the shared [DialogFrame]: Cancel,
/// then the action, at the bottom right. The action is the primary button, or
/// the destructive one when [isDestructive]; a notice's only button is a
/// secondary one, as nothing is being chosen.
class DesktopDialog extends StatelessWidget {
  const DesktopDialog({
    super.key,
    required this.title,
    required this.body,
    required this.actionLabel,
    this.cancelLabel,
    this.isDestructive = false,
  });

  final String title;
  final String body;
  final String actionLabel;
  final String? cancelLabel;
  final bool isDestructive;

  static const double width = 400;

  @override
  Widget build(BuildContext context) {
    final cancelLabel = this.cancelLabel;
    void answer(bool chosen) => Navigator.of(context).pop(chosen);

    return DialogFrame(
      title: title,
      width: width,
      buttons: [
        if (cancelLabel != null)
          SheetButton(label: cancelLabel, kind: SheetButtonKind.secondary, onTap: () => answer(false)),
        SheetButton(
          label: actionLabel,
          kind: isDestructive
              ? SheetButtonKind.destructive
              : cancelLabel == null
              ? SheetButtonKind.secondary
              : SheetButtonKind.primary,
          onTap: () => answer(true),
        ),
      ],
      children: [Text(body, style: context.themeTextV3.body.copyWith(height: 1.5, color: context.colorsV3.textMuted))],
    );
  }
}
