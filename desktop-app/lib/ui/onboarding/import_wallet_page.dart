import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/windows_hello.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/recovery_phrase_input.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_button.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_page.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_text.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/services/wallet_creation_service.dart';

/// Imports the wallet of [mnemonic]. [onScanFailed] is asked whether to scan
/// the chain for its accounts again when that scan fails.
typedef ImportWallet =
    Future<void> Function(String mnemonic, {required Future<bool> Function(Object error) onScanFailed});

/// Restores a wallet from its recovery phrase: what to type on the left, the
/// phrase on the right.
///
/// With [continueWith], as on Linux, where the wallet password is chosen
/// before anything is saved, the button says Continue and hands the phrase
/// to it in place of importing it; what it throws is shown as an import's
/// failure is.
class ImportWalletPage extends ConsumerStatefulWidget {
  const ImportWalletPage({
    super.key,
    required this.importWallet,
    required this.onImported,
    required this.onBack,
    this.continueWith,
    this.initialPhrase,
  });

  final ImportWallet importWallet;
  final VoidCallback onImported;
  final VoidCallback onBack;
  final Future<void> Function(String mnemonic)? continueWith;

  /// What the field holds at first, as when the person comes back to it.
  final String? initialPhrase;

  /// The count of the words typed so far.
  static const wordCountKey = RecoveryPhraseInput.wordCountKey;

  @override
  ConsumerState<ImportWalletPage> createState() => _ImportWalletPageState();
}

class _ImportWalletPageState extends ConsumerState<ImportWalletPage> {
  static const double _textWidth = 360;
  static const double _fieldWidth = 400;
  static const double _gap = 56;

  late final _controller = ObscuringTextEditingController(text: widget.initialPhrase);
  bool _isImporting = false;
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _import() async {
    setState(() {
      _isImporting = true;
      _error = null;
    });

    try {
      if (widget.continueWith case final continueWith?) {
        await continueWith(_controller.text);
        return;
      }
      await widget.importWallet(_controller.text, onScanFailed: _askToScanAgain);
      if (mounted) widget.onImported();
    } on InvalidRecoveryPhraseException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      quantusPrint('Wallet import failed: $e');
      if (mounted) {
        setState(
          () =>
              _error = isWindowsHelloCancelled(e) ? ref.read(l10nProvider).desktopWindowsHelloCancelledNotSaved : '$e',
        );
      }
    } finally {
      if (mounted) setState(() => _isImporting = false);
    }
  }

  Future<bool> _askToScanAgain(Object error) async {
    if (!mounted) return false;
    return askToScanImportAgain(context, ref.read(l10nProvider));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    // There is no going back from an import that is under way.
    final onBack = _isImporting ? null : widget.onBack;

    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.escape): ?onBack},
      child: Focus(
        autofocus: true,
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
                  eyebrow: l10n.importWalletAppBarTitle,
                  headline: l10n.desktopImportHeadline,
                  lede: l10n.importWalletDescription,
                  tips: [l10n.desktopImportTipWordCount, l10n.desktopImportTipSpaces, l10n.desktopImportTipPaste],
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
                    CapsText(l10n.desktopImportPhraseLabel, style: _label(context, colors.textMuted2)),
                    const SizedBox(height: 12),
                    RecoveryPhraseInput(
                      controller: _controller,
                      height: 180,
                      canPaste: !_isImporting,
                      onChanged: () => setState(() {}),
                    ),
                    if (_error case final error?) ...[
                      const SizedBox(height: 12),
                      Text(error, style: text.caption.copyWith(color: colors.semanticEmber)),
                    ],
                    const SizedBox(height: 20),
                    Align(
                      alignment: Alignment.centerRight,
                      child: OnboardingButton(
                        label: widget.continueWith == null ? l10n.welcomeImportWallet : l10n.commonContinue,
                        onTap: _import,
                        isLoading: _isImporting,
                        isDisabled: _controller.text.trim().isEmpty,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The small monospace capitals of the labels and tips.
TextStyle _label(BuildContext context, Color color) => RecoveryPhraseInput.labelStyle(context, color);
