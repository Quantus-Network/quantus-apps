import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/wallet_password_provider.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/password_field.dart';
import 'package:quantus_desktop_wallet/ui/components/recovery_phrase_input.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/x11_notice.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_caution.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// The Settings step that changes the wallet password sealing the recovery
/// phrases on Linux (finding 67): the current password, then the new one
/// typed twice. Every stored phrase is sealed again under the new one
/// ([WalletPasswordSeal.change]).
///
/// [onChanged] is called once it is changed. While it changes, nothing here
/// can be changed or left, and [onBusyChanged] tells the sheet, whose own
/// ways back must do nothing meanwhile.
class WalletPasswordStep extends ConsumerStatefulWidget {
  const WalletPasswordStep({super.key, required this.onCancel, required this.onChanged, required this.onBusyChanged});

  final VoidCallback onCancel;
  final VoidCallback onChanged;
  final ValueChanged<bool> onBusyChanged;

  static const currentKey = Key('wallet-password-current');
  static const newKey = Key('wallet-password-new');
  static const repeatKey = Key('wallet-password-repeat');
  static const cancelKey = Key('wallet-password-cancel');
  static const changeKey = Key('wallet-password-change');

  @override
  ConsumerState<WalletPasswordStep> createState() => _WalletPasswordStepState();
}

class _WalletPasswordStepState extends ConsumerState<WalletPasswordStep> {
  final _current = TextEditingController();
  final _new = TextEditingController();
  final _repeat = TextEditingController();
  final _currentFocus = FocusNode();
  final _newFocus = FocusNode();
  final _repeatFocus = FocusNode();

  bool _isBusy = false;

  /// Whether the current password typed last was not the wallet password.
  bool _isWrong = false;

  /// Why the last change failed, if it did.
  String? _error;

  @override
  void initState() {
    super.initState();
    // The button and the lines under the fields follow what is typed.
    _current.addListener(_onCurrentTyped);
    _new.addListener(_rebuild);
    _repeat.addListener(_rebuild);
    _currentFocus.requestFocus();
  }

  @override
  void dispose() {
    _current.dispose();
    _new.dispose();
    _repeat.dispose();
    _currentFocus.dispose();
    _newFocus.dispose();
    _repeatFocus.dispose();
    super.dispose();
  }

  void _rebuild() => setState(() {});

  void _onCurrentTyped() => setState(() {
    if (_current.text.isNotEmpty) _isWrong = false;
  });

  bool get _canChange => _current.text.isNotEmpty && _new.text.isNotEmpty && _new.text == _repeat.text;

  void _setBusy(bool isBusy) {
    setState(() => _isBusy = isBusy);
    widget.onBusyChanged(isBusy);
  }

  Future<void> _change() async {
    if (_isBusy || !_canChange) return;
    final l10n = ref.read(l10nProvider);
    final settings = ref.read(settingsServiceProvider);
    setState(() {
      _isWrong = false;
      _error = null;
    });
    _setBusy(true);

    final bool changed;
    try {
      changed = await ref.read(walletPasswordSealProvider).change(_current.text, _new.text, settings.resealPhrases);
    } catch (e) {
      quantusPrint('Changing the wallet password failed: $e');
      if (!mounted) return;
      _setBusy(false);
      setState(() => _error = l10n.desktopWalletPasswordChangeFailed('$e'));
      return;
    }
    if (!mounted) return;
    _setBusy(false);
    if (changed) {
      widget.onChanged();
      return;
    }
    _current.clear();
    setState(() => _isWrong = true);
    _currentFocus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final line = context.themeTextV3.caption.copyWith(color: colors.textMuted, height: 1.45);
    final label = RecoveryPhraseInput.labelStyle(context, colors.textMuted2);
    final differs = _repeat.text.isNotEmpty && _repeat.text != _new.text;

    List<Widget> field(
      String title,
      Key key,
      TextEditingController controller,
      FocusNode focusNode, {
      required ValueChanged<String> onSubmitted,
      TextInputAction action = TextInputAction.next,
      List<Widget> below = const [],
    }) => [
      CapsText(title, style: label),
      const SizedBox(height: 8),
      PasswordField(
        key: key,
        controller: controller,
        focusNode: focusNode,
        enabled: !_isBusy,
        textInputAction: action,
        onSubmitted: onSubmitted,
      ),
      for (final item in below) ...[const SizedBox(height: 8), item],
    ];

    // Nothing leaves the step while the phrases are sealed again.
    return PopScope(
      canPop: !_isBusy,
      child: ScrollEdgeFade(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const X11Notice(gap: 18),
              ...field(
                l10n.desktopWalletPasswordCurrentLabel,
                WalletPasswordStep.currentKey,
                _current,
                _currentFocus,
                onSubmitted: (_) => _newFocus.requestFocus(),
                below: [
                  if (_isWrong)
                    Text(l10n.desktopWalletPasswordWrong, style: line.copyWith(color: colors.semanticEmber)),
                ],
              ),
              const SizedBox(height: 18),
              ...field(
                l10n.desktopWalletPasswordNewLabel,
                WalletPasswordStep.newKey,
                _new,
                _newFocus,
                onSubmitted: (_) => _repeatFocus.requestFocus(),
                below: [Text(l10n.desktopWalletPasswordSuggestion, style: line)],
              ),
              const SizedBox(height: 18),
              ...field(
                l10n.desktopWalletPasswordRepeatLabel,
                WalletPasswordStep.repeatKey,
                _repeat,
                _repeatFocus,
                action: TextInputAction.done,
                onSubmitted: (_) => _change(),
                below: [
                  if (differs)
                    Text(l10n.desktopWalletPasswordMismatch, style: line.copyWith(color: colors.semanticEmber)),
                ],
              ),
              const SizedBox(height: 24),
              SettingsStepFooter(
                error: _error,
                buttons: [
                  SheetButton(
                    key: WalletPasswordStep.cancelKey,
                    label: l10n.commonCancel,
                    kind: SheetButtonKind.secondary,
                    isDisabled: _isBusy,
                    onTap: () {
                      if (!_isBusy) widget.onCancel();
                    },
                  ),
                  SheetButton(
                    key: WalletPasswordStep.changeKey,
                    label: l10n.desktopWalletPasswordChangeButton,
                    isDisabled: !_canChange,
                    isLoading: _isBusy,
                    onTap: _change,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
