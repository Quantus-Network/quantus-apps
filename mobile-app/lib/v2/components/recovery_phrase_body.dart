import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:resonance_network_wallet/shared/constants/e2e_keys.dart';
import 'package:resonance_network_wallet/shared/extensions/clipboard_extensions.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';

class RecoveryPhraseBody extends ConsumerStatefulWidget {
  final String appBarTitle;
  final List<String> words;
  final String primaryButtonLabel;
  final VoidCallback onPrimary;
  final bool isGridLoading;
  final bool isPrimaryButtonDisabled;
  final bool isPrimaryButtonLoading;
  final bool simulated;

  /// Called on reveal or after a successful copy.
  final VoidCallback? onPhraseExposed;

  const RecoveryPhraseBody({
    super.key,
    required this.appBarTitle,
    required this.words,
    required this.primaryButtonLabel,
    required this.onPrimary,
    this.isGridLoading = false,
    this.isPrimaryButtonDisabled = false,
    this.isPrimaryButtonLoading = false,
    this.simulated = false,
    this.onPhraseExposed,
  });

  @override
  ConsumerState<RecoveryPhraseBody> createState() => _RecoveryPhraseBodyState();
}

class _RecoveryPhraseBodyState extends ConsumerState<RecoveryPhraseBody> {
  bool _isRevealed = false;

  void _toggleRevealed() {
    setState(() => _isRevealed = !_isRevealed);
    if (_isRevealed) widget.onPhraseExposed?.call();
  }

  Future<void> _copyToClipboard() async {
    final l10n = ref.read(l10nProvider);
    final notify = widget.onPhraseExposed;
    if (widget.simulated) {
      notify?.call();
      await context.showCopyToaster(message: l10n.recoveryPhraseBodyCopiedMessage);
      return;
    }
    try {
      await context.copySensitiveTextWithToaster(
        widget.words.join(' '),
        message: l10n.recoveryPhraseBodyCopiedMessage,
        onCopied: notify,
      );
    } catch (error) {
      quantusPrint('Copying the recovery phrase failed: ${error.runtimeType}');
      if (mounted) context.showErrorToaster(message: l10n.desktopRecoveryPhraseCopyFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return ScaffoldBase(
      appBar: V2AppBar(title: widget.appBarTitle),
      mainContent: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.backupPrivacy, style: text.body.copyWith(color: colors.textContent)),
          const SizedBox(height: 12),
          Text(l10n.recoveryPhraseBodyInstructions, style: text.body.copyWith(color: colors.textMuted)),
          const SizedBox(height: 24),
          Expanded(
            child: widget.isGridLoading
                ? const Center(child: Loader(size: 24))
                : SingleChildScrollView(
                    child: MnemonicRevealGrid(
                      key: const Key(E2EKeys.recoveryPhraseRevealArea),
                      words: widget.words,
                      isRevealed: _isRevealed,
                      revealHint: l10n.recoveryPhraseBodyTapToReveal,
                      hideHint: l10n.recoveryPhraseBodyTapToHide,
                      onToggle: _toggleRevealed,
                      hideHintKey: const Key(E2EKeys.recoveryPhraseRevealed),
                    ),
                  ),
          ),
        ],
      ),
      bottomContent: _bottomBar(l10n),
    );
  }

  Widget _bottomBar(AppLocalizations l10n) {
    return ScaffoldBaseBottomContent(
      child: Row(
        children: [
          Expanded(
            child: QuantusButton.simple(
              label: l10n.recoveryPhraseBodyCopy,
              onTap: _copyToClipboard,
              variant: ButtonVariant.staged,
            ),
          ),
          const SizedBox(width: 24),
          Expanded(
            child: QuantusButton.simple(
              label: widget.primaryButtonLabel,
              isDisabled: widget.isPrimaryButtonDisabled,
              isLoading: widget.isPrimaryButtonLoading,
              onTap: widget.onPrimary,
              variant: ButtonVariant.primary,
            ),
          ),
        ],
      ),
    );
  }
}
