import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/password_field.dart';
import 'package:quantus_desktop_wallet/ui/components/recovery_phrase_input.dart';
import 'package:quantus_desktop_wallet/ui/components/x11_notice.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_button.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_text.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// Where the person chooses the wallet password that seals the recovery
/// phrase on Linux (finding 67), before a new or imported wallet is saved:
/// why on the left, the password typed twice on the right.
///
/// [actionLabel] goes on the button, which gives the password to [onChosen]
/// once both fields hold the same; no length is required, only a suggestion
/// shown. While [isBusy] nothing can be changed. [error] says why the last
/// try failed.
class ChoosePasswordPage extends ConsumerStatefulWidget {
  const ChoosePasswordPage({
    super.key,
    required this.actionLabel,
    required this.isBusy,
    required this.error,
    required this.onChosen,
    required this.onBack,
  });

  final String actionLabel;
  final bool isBusy;
  final String? error;
  final ValueChanged<String> onChosen;

  /// Leaves the page; null offers no way back.
  final VoidCallback? onBack;

  static const passwordKey = Key('choose-password-field');
  static const repeatKey = Key('choose-password-repeat');

  @override
  ConsumerState<ChoosePasswordPage> createState() => _ChoosePasswordPageState();
}

class _ChoosePasswordPageState extends ConsumerState<ChoosePasswordPage> {
  static const double _textWidth = 360;
  static const double _fieldWidth = 400;
  static const double _gap = 56;

  final _password = TextEditingController();
  final _repeat = TextEditingController();
  final _passwordFocus = FocusNode();
  final _repeatFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    // The button and the mismatch line follow what is typed.
    _password.addListener(_rebuild);
    _repeat.addListener(_rebuild);
    _passwordFocus.requestFocus();
  }

  @override
  void dispose() {
    _password.dispose();
    _repeat.dispose();
    _passwordFocus.dispose();
    _repeatFocus.dispose();
    super.dispose();
  }

  void _rebuild() => setState(() {});

  bool get _canChoose => _password.text.isNotEmpty && _password.text == _repeat.text;

  void _choose() {
    if (widget.isBusy || !_canChoose) return;
    widget.onChosen(_password.text);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final line = text.caption.copyWith(color: colors.textMuted, height: 1.45);
    final differs = _repeat.text.isNotEmpty && _repeat.text != _password.text;
    final onBack = widget.isBusy ? null : widget.onBack;

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): ?onBack},
      child: OnboardingPage(
        contentWidth: _textWidth + _gap + 1 + _gap + _fieldWidth,
        leading: IconButton(
          icon: const Icon(CupertinoIcons.chevron_back, size: 18),
          color: colors.textMuted,
          visualDensity: VisualDensity.compact,
          tooltip: l10n.commonBack,
          onPressed: onBack,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: _textWidth,
              child: OnboardingWords(
                eyebrow: l10n.desktopWalletPasswordEyebrow,
                headline: l10n.desktopWalletPasswordChooseHeadline,
                lede: l10n.desktopWalletPasswordChooseLede,
                tips: [
                  l10n.desktopWalletPasswordTipAsked,
                  l10n.desktopWalletPasswordTipNoRecovery,
                  l10n.desktopWalletPasswordTipForgot,
                ],
              ),
            ),
            const SizedBox(width: _gap),
            Container(width: 1, height: 300, color: colors.borderHairline),
            const SizedBox(width: _gap),
            SizedBox(
              width: _fieldWidth,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const X11Notice(gap: 20),
                  CapsText(l10n.desktopWalletPasswordLabel, style: _label(context, colors.textMuted2)),
                  const SizedBox(height: 10),
                  PasswordField(
                    key: ChoosePasswordPage.passwordKey,
                    controller: _password,
                    focusNode: _passwordFocus,
                    enabled: !widget.isBusy,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _repeatFocus.requestFocus(),
                  ),
                  const SizedBox(height: 8),
                  Text(l10n.desktopWalletPasswordSuggestion, style: line),
                  const SizedBox(height: 18),
                  CapsText(l10n.desktopWalletPasswordRepeatLabel, style: _label(context, colors.textMuted2)),
                  const SizedBox(height: 10),
                  PasswordField(
                    key: ChoosePasswordPage.repeatKey,
                    controller: _repeat,
                    focusNode: _repeatFocus,
                    enabled: !widget.isBusy,
                    onSubmitted: (_) => _choose(),
                  ),
                  if (differs) ...[
                    const SizedBox(height: 8),
                    Text(l10n.desktopWalletPasswordMismatch, style: line.copyWith(color: colors.semanticEmber)),
                  ],
                  if (widget.error case final error?) ...[
                    const SizedBox(height: 12),
                    Text(error, style: text.caption.copyWith(color: colors.semanticEmber)),
                  ],
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerRight,
                    child: OnboardingButton(
                      label: widget.actionLabel,
                      onTap: _choose,
                      isLoading: widget.isBusy,
                      isDisabled: !_canChoose,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The small monospace capitals of the labels and tips, as Import Wallet has
/// them.
TextStyle _label(BuildContext context, Color color) => RecoveryPhraseInput.labelStyle(context, color);
