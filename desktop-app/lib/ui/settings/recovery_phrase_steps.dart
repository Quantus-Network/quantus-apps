import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/approval_providers.dart';
import 'package:quantus_desktop_wallet/providers/background_mode_provider.dart';
import 'package:quantus_desktop_wallet/services/sensitive_clipboard.dart';
import 'package:quantus_desktop_wallet/ui/components/copy_action.dart';
import 'package:quantus_desktop_wallet/ui/components/recovery_phrase_grid.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_scaffold.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_caution.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_sheet.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/models/backup_simulation.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/user_approval.dart';
import 'package:wallet_core/utils/recovery_phrase.dart';

class RecoveryPhraseCaution extends ConsumerStatefulWidget {
  const RecoveryPhraseCaution({
    super.key,
    required this.walletIndex,
    required this.onCancel,
    required this.onApproved,
    this.prompt,
  });

  final int walletIndex;
  final VoidCallback onCancel;
  final ValueChanged<List<String>> onApproved;
  final BackupPrompt? prompt;

  @override
  ConsumerState<RecoveryPhraseCaution> createState() => _RecoveryPhraseCautionState();
}

class _RecoveryPhraseCautionState extends ConsumerState<RecoveryPhraseCaution> {
  bool _isBusy = false;
  String? _error;

  /// The request under way. The window closing moves it on at once: this step
  /// stays mounted until the next frame, and an answer landing before that
  /// frame must not bring the phrase back.
  int _request = 0;

  Future<void> _continue() async {
    if (kDebugMode && widget.prompt?.simulated == true) {
      widget.onApproved(BackupSimulation.words);
      return;
    }
    final request = ++_request;
    bool isStale() => !mounted || request != _request;
    final l10n = ref.read(l10nProvider);
    setState(() {
      _isBusy = true;
      _error = null;
    });

    final refusal = await askForApproval(
      ref.read(userApprovalProvider),
      l10n,
      reason: l10n.settingsRecoveryConfirmAuthReason,
      declined: l10n.settingsRecoveryConfirmAuthRequired,
    );
    if (isStale()) return;
    if (refusal != null) {
      setState(() {
        _isBusy = false;
        _error = refusal;
      });
      return;
    }

    String? phrase;
    try {
      phrase = await ref.read(settingsServiceProvider).getMnemonic(widget.walletIndex);
    } catch (e) {
      quantusPrint('Reading the recovery phrase failed: $e');
    }
    if (isStale()) return;
    if (phrase == null || phrase.trim().isEmpty) {
      quantusPrint('The recovery phrase could not be read');
      setState(() {
        _isBusy = false;
        _error = l10n.desktopRecoveryPhraseUnreadable;
      });
      return;
    }
    widget.onApproved(recoveryPhraseWords(phrase));
  }

  Future<void> _respond(BackupAction action) async {
    final request = ++_request;
    final saved = await backupResponder(ref.read, widget.walletIndex, simulated: widget.prompt!.simulated)(action);
    if (!mounted || request != _request) return;
    if (!saved) {
      setState(() => _error = ref.read(l10nProvider).backupSaveFailed);
    } else if (widget.prompt!.simulated) {
      widget.onCancel();
    } else {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<bool>(windowClosedProvider, (_, isClosed) {
      if (!isClosed || !_isBusy) return;
      _request++;
      quantusPrint('The window closed while the recovery phrase was being asked for: the request is dropped');
    });
    final l10n = ref.watch(l10nProvider);
    final reminder = widget.prompt;

    return SheetScaffold(
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SettingsCaution(
            eyebrow: l10n.desktopRecoveryPhraseEyebrow,
            headline: reminder == null ? l10n.createWalletCautionHeadline : l10n.backupResponsibility,
            lines: [l10n.createWalletCautionBullet1, l10n.createWalletCautionBullet2, l10n.createWalletCautionBullet3],
          ),
        ],
      ),
      footer: SheetFooter(
        wrap: reminder != null,
        error: _error,
        leading: [
          if (reminder?.canAcknowledge == true)
            SheetButton(
              key: SettingsSheet.alreadyBackedUpKey,
              label: l10n.desktopRecoveryAlreadyBackedUp,
              kind: SheetButtonKind.secondary,
              isDisabled: _isBusy,
              onTap: () => _respond(BackupAction.confirm),
            ),
        ],
        buttons: [
          SheetButton(
            key: reminder == null ? SettingsSheet.cancelKey : SettingsSheet.remindLaterKey,
            label: reminder == null ? l10n.commonCancel : l10n.backupRemindLater,
            kind: SheetButtonKind.secondary,
            isDisabled: reminder != null && _isBusy,
            onTap: reminder == null ? widget.onCancel : () => _respond(BackupAction.later),
          ),
          SheetButton(
            key: SettingsSheet.continueKey,
            label: reminder == null ? l10n.commonContinue : l10n.backupShowPhrase,
            isLoading: _isBusy,
            onTap: _continue,
          ),
        ],
      ),
    );
  }
}

/// The recovery phrase's words once approved, masked until Show reveals them;
/// Hide masks them again. Copy puts them on the clipboard for a short time,
/// kept out of clipboard history.
class RecoveryPhraseWords extends ConsumerStatefulWidget {
  const RecoveryPhraseWords({
    super.key,
    required this.walletIndex,
    required this.words,
    required this.onDone,
    this.simulated = false,
  });

  /// The wallet whose words these are, recorded as seen once they are.
  final int walletIndex;
  final List<String> words;
  final bool simulated;
  final VoidCallback onDone;

  @override
  ConsumerState<RecoveryPhraseWords> createState() => _RecoveryPhraseWordsState();
}

class _RecoveryPhraseWordsState extends ConsumerState<RecoveryPhraseWords> {
  bool _isRevealed = false;
  String? _error;

  Future<void> _toggleRevealed() async {
    setState(() => _isRevealed = !_isRevealed);
    if (_isRevealed) await _recordBackup(_respond);
  }

  BackupResponder get _respond => backupResponder(ref.read, widget.walletIndex, simulated: widget.simulated);

  Future<void> _recordBackup(BackupResponder respond) async {
    final saved = await respond(BackupAction.confirm);
    if (mounted) setState(() => _error = saved ? null : ref.read(l10nProvider).backupSaveFailed);
  }

  Future<void> _copy(String text) async {
    final respond = _respond;
    if (!(kDebugMode && widget.simulated)) await ref.read(sensitiveClipboardProvider).copy(text);
    await _recordBackup(respond);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;

    return SheetScaffold(
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.backupPrivacy, style: context.themeTextV3.body.copyWith(color: colors.textContent)),
          const SizedBox(height: 12),
          Text(l10n.recoveryPhraseBodyInstructions, style: context.themeTextV3.body.copyWith(color: colors.textMuted)),
          const SizedBox(height: 20),
          RecoveryPhraseGrid(key: SettingsSheet.phraseGridKey, words: widget.words, isRevealed: _isRevealed),
        ],
      ),
      footer: SheetFooter(
        error: _error,
        leading: [
          ToolbarActionRow(
            edge: ToolbarActionEdge.leading,
            spacing: 6,
            children: [
              ToolbarAction.symbol(
                key: SettingsSheet.hideKey,
                symbol: _isRevealed ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
                label: _isRevealed ? l10n.desktopRecoveryPhraseHide : l10n.desktopRecoveryPhraseShow,
                onPressed: _toggleRevealed,
              ),
              CopyAction(
                actionKey: SettingsSheet.copyKey,
                text: widget.words.join(' '),
                copyLabel: l10n.receiveCopy,
                copiedLabel: l10n.desktopCopied,
                copy: _copy,
                onFailed: (e) {
                  quantusPrint('Copying the recovery phrase failed: $e');
                  // The sheet may have closed while the copy was made.
                  if (mounted) setState(() => _error = l10n.desktopRecoveryPhraseCopyFailed);
                },
              ),
            ],
          ),
        ],
        buttons: [SheetButton(key: SettingsSheet.doneKey, label: l10n.commonDone, onTap: widget.onDone)],
      ),
    );
  }
}
