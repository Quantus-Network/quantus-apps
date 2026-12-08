import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/ui/accounts/account_info_sheet.dart';
import 'package:quantus_desktop_wallet/ui/activity/proposal_action_sheet.dart';
import 'package:quantus_desktop_wallet/ui/help/about_sheet.dart';
import 'package:quantus_desktop_wallet/ui/help/help_support_sheet.dart';
import 'package:quantus_desktop_wallet/ui/accounts/connect_cold_wallet_sheet.dart';
import 'package:quantus_desktop_wallet/ui/accounts/create_multisig_sheet.dart';
import 'package:quantus_desktop_wallet/ui/accounts/disconnect_wallet_sheet.dart';
import 'package:quantus_desktop_wallet/ui/accounts/import_wallet_sheet.dart';
import 'package:quantus_desktop_wallet/ui/accounts/manage_multisigs_sheet.dart';
import 'package:quantus_desktop_wallet/ui/components/account_label.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/import_wallet_page.dart' show ImportWallet;
import 'package:quantus_desktop_wallet/ui/receive/receive_sheet.dart';
import 'package:quantus_desktop_wallet/ui/send/send_sheet.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_sheet.dart';
import 'package:quantus_desktop_wallet/ui/swap/swap_sheet.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// A sheet over the window, hanging from under the header as a macOS sheet
/// hangs from the title bar. Inside its margins each sheet draws itself on
/// the shared sheet scaffold: its title row with a way out, its content, and
/// its buttons. A sheet that acts on the active account names it in the
/// title row.
class ShellSheetView extends ConsumerWidget {
  const ShellSheetView({super.key, required this.sheet, this.importWallet, this.onColdWalletConnected});

  final ShellSheet sheet;

  /// What the Import Wallet sheet imports with: the shell's, as the wallet's
  /// encrypted account is restored after the sheet has gone.
  final ImportWallet? importWallet;

  /// Told the account the Connect Cold Wallet sheet saved: the shell shows it
  /// once the sheet has gone, as nothing moves under a sheet.
  final ValueChanged<Account>? onColdWalletConnected;

  /// How wide a sheet grows, when the pane leaves room.
  static const double maxWidth = 700;

  /// The margin between the sheet's sides and its content.
  static const double padding = 34;

  /// The margin between the sheet's top and foot and its content.
  static const double verticalPadding = 28;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colorsV3;
    final radius = Radius.circular(context.radiusV3.sm);

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.vertical(bottom: radius),
        boxShadow: [BoxShadow(color: colors.bgVoid.useOpacity(0.6), blurRadius: 40, offset: const Offset(0, 16))],
      ),
      child: Material(
        color: colors.bgSurface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(bottom: radius),
          side: BorderSide(color: colors.borderEmphasis),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: padding, vertical: verticalPadding),
          child: switch (sheet) {
            ShellSheet.settings => const SettingsSheet(),
            ShellSheet.accountInfo => const AccountInfoSheet(),
            ShellSheet.send || ShellSheet.propose => const SendSheet(),
            ShellSheet.swap => const SwapSheet(),
            ShellSheet.importWallet => ImportWalletSheet(importWallet: importWallet!),
            ShellSheet.connectColdWallet => ConnectColdWalletSheet(onConnected: onColdWalletConnected!),
            ShellSheet.createMultisig => const CreateMultisigSheet(),
            ShellSheet.manageMultisigs => const ManageMultisigsSheet(),
            ShellSheet.proposalAction => const ProposalActionSheet(),
            ShellSheet.receive => const ReceiveSheet(),
            ShellSheet.disconnectWallet => const DisconnectWalletSheet(),
            ShellSheet.helpSupport => const HelpSupportSheet(),
            ShellSheet.about => const AboutSheet(),
          },
        ),
      ),
    );
  }
}

/// A sheet's title row, on the content's edges: the title, from the
/// content's left edge, and the close cross, ending on its right edge. A
/// sheet that acts on an account names it at the right, before the cross.
///
/// A step opened from another level of the sheet shows the way it came as a
/// path, "Settings › Recovery Phrase", in place of a title: the [parent]
/// level's name dim, the step's bright. The parent's name is the way back.
class ShellSheetHeader extends ConsumerWidget {
  const ShellSheetHeader({super.key, required this.title, this.account, this.parent});

  final String title;
  final BaseAccount? account;

  /// The level this step was opened from: its title, and going back to it.
  final ({String title, VoidCallback onBack})? parent;

  static const backKey = Key('shell-sheet-back');
  static const closeGlyphKey = Key('shell-sheet-close-glyph');

  /// The space between the account and the close cross.
  static const double accountGap = 22;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final account = this.account;
    final parent = this.parent;
    final titleStyle = text.titleScreen.copyWith(fontWeight: FontWeight.w600, color: colors.textContent);

    final path = Row(
      // The path's parts share a baseline.
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        if (parent != null) ...[
          _ParentLink(
            key: backKey,
            title: parent.title,
            hint: MaterialLocalizations.of(context).backButtonTooltip,
            style: titleStyle.copyWith(fontWeight: FontWeight.w400),
            onBack: parent.onBack,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Icon(CupertinoIcons.chevron_forward, size: 13, color: colors.textMuted2.useOpacity(0.5)),
          ),
        ],
        Flexible(
          child: Text(title, overflow: TextOverflow.ellipsis, style: titleStyle),
        ),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          // The path takes what the account and the cross leave.
          Expanded(child: path),
          if (account != null) ...[
            const SizedBox(width: 14),
            // At most half the row: a long name is cut short, not the title.
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth / 2),
              child: AccountLabel(
                account: account,
                style: text.body.copyWith(color: colors.textMuted),
              ),
            ),
            // To the cross's glyph, not its click area.
            const SizedBox(width: accountGap - (_CloseButton._size - _CloseButton._glyph)),
          ] else
            const SizedBox(width: 12),
          // Asked, not told: a sheet in the middle of something that cannot be
          // interrupted stays open.
          _CloseButton(tooltip: l10n.commonClose, onPressed: () => Navigator.of(context).maybePop()),
        ],
      ),
    );
  }
}

/// The parent level's title in a path, small and dim, brightening under the
/// cursor;
/// pressing it goes back. A screen reader hears it as a Back button named
/// for where it goes.
class _ParentLink extends StatefulWidget {
  const _ParentLink({super.key, required this.title, required this.hint, required this.style, required this.onBack});

  final String title;
  final String hint;
  final TextStyle style;
  final VoidCallback onBack;

  @override
  State<_ParentLink> createState() => _ParentLinkState();
}

class _ParentLinkState extends State<_ParentLink> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;

    return Semantics(
      button: true,
      label: widget.title,
      hint: widget.hint,
      onTap: widget.onBack,
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.basic,
        onShowHoverHighlight: (isHovered) => setState(() => _isHovered = isHovered),
        onShowFocusHighlight: (isFocused) => setState(() => _isFocused = isFocused),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onBack())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onBack,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              border: _isFocused ? Border.all(color: colors.accentFlare.useOpacity(0.7), width: 2) : null,
            ),
            child: Text(
              widget.title,
              style: widget.style.copyWith(color: _isHovered ? colors.textMuted : colors.textMuted2),
            ),
          ),
        ),
      ),
    );
  }
}

/// The close cross. Its glyph ends on the content's right edge; its hover
/// backing reaches past the edge into the sheet's margin, where clicks miss,
/// since the content's bounds end at the edge.
class _CloseButton extends StatefulWidget {
  const _CloseButton({required this.tooltip, required this.onPressed});

  final String tooltip;
  final VoidCallback onPressed;

  static const double _size = 28;
  static const double _glyph = 15;

  @override
  State<_CloseButton> createState() => _CloseButtonState();
}

class _CloseButtonState extends State<_CloseButton> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    // How far the glyph sits in from its click area's edge.
    const inset = (_CloseButton._size - _CloseButton._glyph) / 2;

    return Transform.translate(
      offset: const Offset(inset, 0),
      child: Tooltip(
        message: widget.tooltip,
        child: Semantics(
          button: true,
          label: widget.tooltip,
          onTap: widget.onPressed,
          excludeSemantics: true,
          child: FocusableActionDetector(
            mouseCursor: SystemMouseCursors.basic,
            onShowHoverHighlight: (isHovered) => setState(() => _isHovered = isHovered),
            onShowFocusHighlight: (isFocused) => setState(() => _isFocused = isFocused),
            actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: widget.onPressed,
              child: Container(
                width: _CloseButton._size,
                height: _CloseButton._size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.textContent.useOpacity(_isHovered ? 0.06 : 0),
                  borderRadius: BorderRadius.circular(6),
                  border: _isFocused ? Border.all(color: colors.accentFlare.useOpacity(0.7), width: 2) : null,
                ),
                child: Icon(
                  CupertinoIcons.xmark,
                  key: ShellSheetHeader.closeGlyphKey,
                  size: _CloseButton._glyph,
                  color: colors.textMuted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Takes a step-by-step sheet back a level from the keyboard: Command-[ on
/// macOS, as Finder and System Settings do, and Alt-Left on Windows and
/// Linux. With no [onBack], at the top level, the keys do nothing.
class SheetBackShortcut extends StatelessWidget {
  const SheetBackShortcut({super.key, required this.onBack, required this.child});

  final VoidCallback? onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final activator = defaultTargetPlatform == TargetPlatform.macOS
        ? const SingleActivator(LogicalKeyboardKey.bracketLeft, meta: true)
        : const SingleActivator(LogicalKeyboardKey.arrowLeft, alt: true);

    return CallbackShortcuts(
      bindings: {activator: ?onBack},
      // Holds the focus when nothing in the sheet has it, so the keys reach
      // the bindings above.
      child: Focus(autofocus: true, skipTraversal: true, child: child),
    );
  }
}
