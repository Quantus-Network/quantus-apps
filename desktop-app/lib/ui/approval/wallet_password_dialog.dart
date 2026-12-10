import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/password_prompt_provider.dart';
import 'package:quantus_desktop_wallet/ui/components/dialog_frame.dart';
import 'package:quantus_desktop_wallet/ui/components/password_field.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/x11_notice.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// A check that could not be made, which closes the dialog.
class _CheckFailure {
  const _CheckFailure(this.error, this.stackTrace);

  final Object error;
  final StackTrace stackTrace;
}

/// Shows [request] as a dialog over the window and answers whether a
/// password the person typed passed its check: false if they gave up. A
/// check that could not be made closes the dialog and is thrown.
Future<bool> showWalletPasswordDialog(BuildContext context, PasswordPromptRequest request) async {
  final outcome = await showGeneralDialog<Object>(
    context: context,
    // A stray click must not throw away a typed password: only Cancel and
    // Escape close the dialog.
    barrierDismissible: false,
    barrierColor: context.colorsV3.bgVoid.useOpacity(0.55),
    transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 150),
    pageBuilder: (_, _, _) => Center(child: WalletPasswordDialog(request: request)),
  );
  return switch (outcome) {
    _CheckFailure(:final error, :final stackTrace) => Error.throwWithStackTrace(error, stackTrace),
    true => true,
    _ => false,
  };
}

/// Asks for the wallet password, where the system has no prompt of its own
/// for the app to use (Linux). In an X11 session it says first that other
/// apps can see what is typed. A wrong password can be tried again.
class WalletPasswordDialog extends ConsumerStatefulWidget {
  const WalletPasswordDialog({super.key, required this.request});

  final PasswordPromptRequest request;

  static const fieldKey = Key('wallet-password-field');
  static const confirmKey = Key('wallet-password-confirm');
  static const cancelKey = Key('wallet-password-cancel');

  static const double width = 400;

  @override
  ConsumerState<WalletPasswordDialog> createState() => _WalletPasswordDialogState();
}

class _WalletPasswordDialogState extends ConsumerState<WalletPasswordDialog> {
  final _password = TextEditingController();
  final _field = FocusNode();

  /// Whether a password is being checked. The check cannot be interrupted,
  /// so nothing closes the dialog meanwhile.
  bool _isChecking = false;
  bool _wasRefused = false;

  @override
  void initState() {
    super.initState();
    // Confirm follows whether there is anything to submit.
    _password.addListener(_rebuild);
    _field.requestFocus();
  }

  @override
  void dispose() {
    _password.dispose();
    _field.dispose();
    super.dispose();
  }

  void _rebuild() => setState(() {});

  void _cancel() {
    if (_isChecking) return;
    Navigator.of(context).pop(false);
  }

  Future<void> _submit() async {
    if (_isChecking) return;
    final password = _password.text;
    if (password.isEmpty) {
      // Enter gave the field's focus up; typing goes on.
      _field.requestFocus();
      return;
    }
    setState(() {
      _isChecking = true;
      _wasRefused = false;
    });

    final bool accepted;
    try {
      accepted = await widget.request.check(password);
    } catch (error, stackTrace) {
      if (mounted) Navigator.of(context).pop(_CheckFailure(error, stackTrace));
      return;
    }
    if (!mounted) return;
    if (accepted) {
      Navigator.of(context).pop(true);
      return;
    }

    _password.clear();
    setState(() {
      _isChecking = false;
      _wasRefused = true;
    });
    // Once the field can take the focus again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _field.requestFocus();
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    _cancel();
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final body = context.themeTextV3.body.copyWith(height: 1.5, color: colors.textMuted);

    // A scope of its own, so Escape is heard wherever the focus is in the
    // dialog, and when nothing in it has the focus.
    return FocusScope(
      onKeyEvent: _onKey,
      child: DialogFrame(
        title: l10n.desktopWalletPasswordPromptTitle,
        width: WalletPasswordDialog.width,
        buttons: [
          SheetButton(
            key: WalletPasswordDialog.cancelKey,
            label: l10n.commonCancel,
            kind: SheetButtonKind.secondary,
            isDisabled: _isChecking,
            onTap: _cancel,
          ),
          SheetButton(
            key: WalletPasswordDialog.confirmKey,
            label: l10n.desktopPasswordPromptConfirm,
            isDisabled: _password.text.isEmpty,
            isLoading: _isChecking,
            onTap: _submit,
          ),
        ],
        children: [
          Text(widget.request.reason, style: body),
          const SizedBox(height: 18),
          const X11Notice(gap: 14),
          PasswordField(
            key: WalletPasswordDialog.fieldKey,
            controller: _password,
            focusNode: _field,
            enabled: !_isChecking,
            hint: l10n.desktopWalletPasswordHint,
            onSubmitted: (_) => _submit(),
          ),
          if (_wasRefused) ...[
            const SizedBox(height: 8),
            Text(l10n.desktopWalletPasswordWrong, style: body.copyWith(color: colors.semanticEmber)),
          ],
        ],
      ),
    );
  }
}
