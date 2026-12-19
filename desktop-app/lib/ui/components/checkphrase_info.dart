import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// The info icon beside a checkphrase: it opens a short explainer of what a
/// checkphrase is ([body], as said where it is shown), with [phrase] in it,
/// and [advice] on what to do with the words there. Shown once the phrase is
/// known.
class CheckphraseInfoButton extends ConsumerWidget {
  const CheckphraseInfoButton({super.key, required this.phrase, required this.body, required this.advice});

  final String phrase;
  final String body;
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
        onPressed: () => showCheckphraseInfo(context, l10n: l10n, phrase: phrase, body: body, advice: advice),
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
  required String body,
  required String advice,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: context.colorsV3.bgVoid.useOpacity(0.55),
    transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    pageBuilder: (_, _, _) => Center(
      child: CheckphraseInfoDialog(l10n: l10n, phrase: phrase, body: body, advice: advice),
    ),
  );
}

/// The explainer of [showCheckphraseInfo], on the shared [DialogFrame]: its
/// title with the close cross at the right, the body, the phrase, the advice,
/// and Got it at the bottom right.
class CheckphraseInfoDialog extends StatelessWidget {
  const CheckphraseInfoDialog({
    super.key,
    required this.l10n,
    required this.phrase,
    required this.body,
    required this.advice,
  });

  final AppLocalizations l10n;
  final String phrase;
  final String body;
  final String advice;

  static const double width = 470;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final bodyStyle = text.body.copyWith(height: 1.5, color: colors.textMuted);
    void close() => Navigator.of(context).pop();

    return Focus(
      autofocus: true,
      child: DialogFrame(
        title: l10n.desktopCheckphraseInfoTitle,
        width: width,
        onClose: close,
        closeLabel: l10n.commonClose,
        buttons: [SheetButton(label: l10n.desktopCheckphraseInfoDone, kind: SheetButtonKind.secondary, onTap: close)],
        children: [
          Text(body, style: bodyStyle),
          const SizedBox(height: 12),
          Text(phrase, style: text.dataAddressLarge.copyWith(height: 1.4, color: colors.semanticLilac)),
          const SizedBox(height: 12),
          Text(advice, style: bodyStyle),
        ],
      ),
    );
  }
}
