import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';

/// What the person chose on [showMissingPhraseDialog].
enum MissingPhraseChoice { tryAgain, quit, removeWallet }

/// Says the first wallet's recovery phrase could not be read at start, and
/// asks what to do. Only a button closes it: the wallet is not usable, and
/// removing it must be chosen. Null when the dialog went without an answer,
/// as when the window closes.
Future<MissingPhraseChoice?> showMissingPhraseDialog(BuildContext context, AppLocalizations l10n) {
  return showGeneralDialog<MissingPhraseChoice>(
    context: context,
    barrierDismissible: false,
    barrierColor: context.colorsV3.bgVoid.useOpacity(0.55),
    transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    pageBuilder: (_, _, _) => Center(child: MissingPhraseDialog(l10n: l10n)),
  );
}

/// The dialog of [showMissingPhraseDialog]: Remove Wallet… apart on the left,
/// Quit and Try Again on the right.
class MissingPhraseDialog extends StatelessWidget {
  const MissingPhraseDialog({super.key, required this.l10n});

  final AppLocalizations l10n;

  static const double width = 470;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    void choose(MissingPhraseChoice choice) => Navigator.of(context).pop(choice);

    // Escape and the system's back do nothing: only a choice closes it.
    return PopScope(
      canPop: false,
      child: Actions(
        actions: {DismissIntent: DoNothingAction(consumesKey: true)},
        child: Focus(
          autofocus: true,
          child: DialogFrame(
            title: l10n.walletInitErrorTitle,
            width: width,
            leading: SheetButton(
              label: l10n.desktopWalletInitErrorRemoveWallet,
              kind: SheetButtonKind.destructive,
              onTap: () => choose(MissingPhraseChoice.removeWallet),
            ),
            buttons: [
              SheetButton(
                label: l10n.desktopSystemQuit,
                kind: SheetButtonKind.secondary,
                onTap: () => choose(MissingPhraseChoice.quit),
              ),
              SheetButton(label: l10n.commonTryAgain, onTap: () => choose(MissingPhraseChoice.tryAgain)),
            ],
            children: [
              Text(l10n.walletInitErrorMessage, style: text.body.copyWith(height: 1.5, color: colors.textMuted)),
            ],
          ),
        ),
      ),
    );
  }
}
