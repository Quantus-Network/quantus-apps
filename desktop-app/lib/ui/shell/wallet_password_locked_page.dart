import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/components/password_field.dart';
import 'package:quantus_desktop_wallet/ui/components/x11_notice.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_button.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/wave_page.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// What the window shows at start on Linux while the wallet password has not
/// been typed: the wallet is there, but its recovery phrase stays sealed
/// (finding 67).
///
/// [onUnlock] answers whether the password typed is the wallet password, and
/// opens the wallet when it is; a wrong one can be tried again. [onQuit]
/// quits. [onForgot] offers to remove the wallet, whose password cannot be
/// recovered.
class WalletPasswordLockedPage extends ConsumerStatefulWidget {
  const WalletPasswordLockedPage({super.key, required this.onUnlock, required this.onQuit, required this.onForgot});

  final Future<bool> Function(String password) onUnlock;
  final VoidCallback onQuit;
  final VoidCallback onForgot;

  static const fieldKey = Key('wallet-password-unlock-field');

  @override
  ConsumerState<WalletPasswordLockedPage> createState() => _WalletPasswordLockedPageState();
}

class _WalletPasswordLockedPageState extends ConsumerState<WalletPasswordLockedPage> {
  final _password = TextEditingController();
  final _field = FocusNode();
  bool _isUnlocking = false;
  bool _wasWrong = false;

  @override
  void initState() {
    super.initState();
    // Unlock follows whether there is anything to try.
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

  Future<void> _unlock() async {
    final password = _password.text;
    if (_isUnlocking || password.isEmpty) return;
    setState(() {
      _isUnlocking = true;
      _wasWrong = false;
    });
    final bool opened;
    try {
      opened = await widget.onUnlock(password);
    } finally {
      if (mounted) setState(() => _isUnlocking = false);
    }
    if (opened || !mounted) return;
    _password.clear();
    setState(() => _wasWrong = true);
    // Once the field can take the focus again.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _field.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final line = context.themeTextV3.caption.copyWith(height: 1.45);

    return WavePage(
      eyebrow: l10n.desktopWalletLockedEyebrow,
      title: l10n.desktopWalletLockedTitle,
      body: l10n.desktopWalletPasswordUnlockBody,
      actions: [
        SizedBox(
          width: 412,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const X11Notice(gap: 16),
              PasswordField(
                key: WalletPasswordLockedPage.fieldKey,
                controller: _password,
                focusNode: _field,
                enabled: !_isUnlocking,
                hint: l10n.desktopWalletPasswordHint,
                onSubmitted: (_) => _unlock(),
              ),
              if (_wasWrong) ...[
                const SizedBox(height: 8),
                Text(
                  l10n.desktopWalletPasswordWrong,
                  textAlign: TextAlign.center,
                  style: line.copyWith(color: colors.semanticEmber),
                ),
              ],
              const SizedBox(height: 24),
              Row(
                spacing: 12,
                children: [
                  OnboardingButton(
                    label: l10n.desktopSystemQuit,
                    onTap: widget.onQuit,
                    isSecondary: true,
                    isDisabled: _isUnlocking,
                  ),
                  OnboardingButton(
                    label: l10n.desktopWalletLockedUnlock,
                    onTap: _unlock,
                    isLoading: _isUnlocking,
                    isDisabled: _password.text.isEmpty,
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Center(
                child: _Link(label: l10n.desktopWalletPasswordForgot, onTap: _isUnlocking ? null : widget.onForgot),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Underlined muted text that does [onTap]: lighter under the pointer, ringed
/// when the keyboard's focus is on it, and dimmed while [onTap] is null.
class _Link extends StatefulWidget {
  const _Link({required this.label, required this.onTap});

  final String label;
  final VoidCallback? onTap;

  @override
  State<_Link> createState() => _LinkState();
}

class _LinkState extends State<_Link> {
  bool _isHovered = false;
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final onTap = widget.onTap;
    final color = onTap == null ? colors.textMuted2 : (_isHovered ? colors.textContent : colors.textMuted);

    return Semantics(
      button: true,
      enabled: onTap != null,
      label: widget.label,
      onTap: onTap,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: onTap != null,
        mouseCursor: SystemMouseCursors.basic,
        onShowHoverHighlight: (isHovered) => setState(() => _isHovered = isHovered),
        onShowFocusHighlight: (isFocused) => setState(() => _isFocused = isFocused),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => onTap?.call())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(4),
              border: _isFocused ? Border.all(color: colors.accentFlare.useOpacity(0.7), width: 2) : null,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
              child: Text(
                widget.label,
                style: context.themeTextV3.caption.copyWith(
                  height: 1.45,
                  color: color,
                  decoration: TextDecoration.underline,
                  decorationColor: color,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
