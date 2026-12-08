import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// The info icon beside a checkphrase: it opens a short explainer of what a
/// checkphrase is, with [phrase] in it, and [advice] on what to do with the
/// words where it is shown. Shown once the phrase is known.
class CheckphraseInfoButton extends ConsumerWidget {
  const CheckphraseInfoButton({super.key, required this.phrase, required this.advice});

  final String phrase;
  final String advice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);

    // The action names itself to a screen reader; the tooltip is for the
    // pointer only.
    return Tooltip(
      message: l10n.desktopCheckphraseInfoTitle,
      excludeFromSemantics: true,
      child: ToolbarAction.symbol(
        symbol: CupertinoIcons.info_circle,
        label: l10n.desktopCheckphraseInfoTitle,
        iconOnly: true,
        onPressed: () => showCheckphraseInfo(context, l10n: l10n, phrase: phrase, advice: advice),
      ),
    );
  }
}

/// Shows the explainer of [CheckphraseInfoButton] over the window. Got it,
/// the close cross, Esc and a click outside it each close it.
Future<void> showCheckphraseInfo(
  BuildContext context, {
  required AppLocalizations l10n,
  required String phrase,
  required String advice,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: context.colorsV3.bgVoid.useOpacity(0.55),
    transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    pageBuilder: (_, _, _) => Center(
      child: CheckphraseInfoDialog(l10n: l10n, phrase: phrase, advice: advice),
    ),
  );
}

/// The explainer of [showCheckphraseInfo]: its title with the close cross at
/// the right, what a checkphrase is, the phrase, the advice, and Got it at
/// the bottom right.
class CheckphraseInfoDialog extends StatelessWidget {
  const CheckphraseInfoDialog({super.key, required this.l10n, required this.phrase, required this.advice});

  final AppLocalizations l10n;
  final String phrase;
  final String advice;

  static const double width = 470;

  /// The room around the explainer's content, inside its border.
  static const double padding = 28;

  static const closeKey = Key('checkphrase-info-close');
  static const frameKey = Key('checkphrase-info-frame');

  /// How far the close cross's glyph sits in from its action's edge.
  static const double _closeInset = 6;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final bodyStyle = text.body.copyWith(height: 1.5, color: colors.textMuted);
    void close() => Navigator.of(context).pop();

    return Focus(
      autofocus: true,
      child: Material(
        type: MaterialType.transparency,
        child: Container(
          key: frameKey,
          width: width,
          // Less the border, which the container keeps inside it. The header
          // row is as tall as the close cross's action, which puts the title
          // where the Figma has it.
          padding: const EdgeInsets.fromLTRB(padding - 1, padding - 5, padding - 1, padding - 1),
          decoration: BoxDecoration(
            color: colors.bgSurface,
            borderRadius: context.radiusV3.smBorder,
            border: Border.all(color: colors.borderEmphasis),
            boxShadow: [BoxShadow(color: colors.bgVoid.useOpacity(0.7), blurRadius: 48, offset: const Offset(0, 18))],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.desktopCheckphraseInfoTitle,
                      style: text.titleScreen.copyWith(height: 1.4, color: colors.textContent),
                    ),
                  ),
                  // The glyph, not its action, lines up with the content's edge.
                  Transform.translate(
                    offset: const Offset(_closeInset, 0),
                    child: ToolbarAction.symbol(
                      key: closeKey,
                      symbol: CupertinoIcons.xmark,
                      label: l10n.commonClose,
                      iconOnly: true,
                      onPressed: close,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(l10n.desktopCheckphraseInfoBody, style: bodyStyle),
              const SizedBox(height: 12),
              Text(phrase, style: text.dataAddressLarge.copyWith(height: 1.4, color: colors.semanticLilac)),
              const SizedBox(height: 12),
              Text(advice, style: bodyStyle),
              const SizedBox(height: 20),
              // A row, so the button is as wide as its label.
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  SheetButton(label: l10n.desktopCheckphraseInfoDone, kind: SheetButtonKind.secondary, onTap: close),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
