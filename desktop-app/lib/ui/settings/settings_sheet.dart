import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/account_management_providers.dart';
import 'package:quantus_desktop_wallet/providers/approval_providers.dart';
import 'package:quantus_desktop_wallet/providers/background_mode_provider.dart';
import 'package:quantus_desktop_wallet/providers/network_providers.dart';
import 'package:quantus_desktop_wallet/ui/components/settings_group.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_scaffold.dart';
import 'package:quantus_desktop_wallet/ui/settings/keyboard_shortcuts_step.dart';
import 'package:quantus_desktop_wallet/ui/settings/language_pop_up.dart';
import 'package:quantus_desktop_wallet/ui/settings/network_step.dart';
import 'package:quantus_desktop_wallet/ui/settings/notifications_row.dart';
import 'package:quantus_desktop_wallet/ui/settings/recovery_phrase_steps.dart';
import 'package:quantus_desktop_wallet/ui/settings/reset_wallet_step.dart';
import 'package:quantus_desktop_wallet/ui/settings/wallet_password_step.dart';
import 'package:quantus_desktop_wallet/ui/shell/backup_reminder.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/ui/components/backup_debug_panel.dart';
import 'package:wallet_core/services/user_approval.dart';

/// The steps of the Settings sheet. Each but the list has a way back.
enum _Step { list, phraseWallets, phraseCaution, phraseWords, walletPassword, reset, shortcuts, network, nudgeTesting }

/// The Settings sheet: the list of settings, and the steps its rows open in
/// the same sheet (the recovery phrase, the wallet password on Linux,
/// resetting the wallet, the keyboard shortcuts, and the network).
///
/// Both wallet rows hand the wallet over, so they need the system's approval
/// ([UserApproval]); where it cannot be asked for, they are unavailable and
/// say why.
class SettingsSheet extends ConsumerStatefulWidget {
  const SettingsSheet({super.key});

  static const recoveryPhraseRowKey = Key('settings-recovery-phrase');
  static const resetRowKey = Key('settings-reset-wallet');
  static const walletPasswordRowKey = Key('settings-wallet-password');
  static const languageKey = Key('settings-language');
  static const keyboardShortcutsRowKey = Key('settings-keyboard-shortcuts');
  static const networkRowKey = Key('settings-network');
  static const continueKey = Key('settings-continue');
  static const cancelKey = Key('settings-cancel');
  static const remindLaterKey = Key('settings-remind-later');
  static const alreadyBackedUpKey = Key('settings-already-backed-up');
  static const hideKey = Key('settings-phrase-hide');
  static const copyKey = Key('settings-phrase-copy');
  static const doneKey = Key('settings-phrase-done');
  static const phraseGridKey = Key('settings-phrase-grid');
  static const backupCheckboxKey = Key('settings-backed-up');
  static const resetButtonKey = Key('settings-reset-button');

  static Key phraseWalletKey(int walletIndex) => ValueKey('settings-phrase-wallet-$walletIndex');

  @override
  ConsumerState<SettingsSheet> createState() => _SettingsSheetState();
}

class _SettingsSheetState extends ConsumerState<SettingsSheet> {
  _Step _step = _Step.list;

  /// The wallet whose recovery phrase is being shown.
  int? _phraseWallet;

  /// The recovery phrase's words, held only while they are on screen.
  List<String>? _words;

  BackupPrompt? _reminder;

  /// Whether the step on show is at work and must not be left.
  bool _isStepBusy = false;

  /// Whether the wallet password was just changed: the list says so.
  bool _isPasswordChanged = false;

  @override
  void initState() {
    super.initState();
    // Opened for one wallet's recovery phrase: start on its caution, and
    // clear the request once this frame is done (not while building).
    final target = ref.read(recoveryPhraseTargetProvider);
    if (target != null) {
      _phraseWallet = target.walletIndex;
      _reminder = target.prompt;
      _step = _Step.phraseCaution;
      WidgetsBinding.instance.addPostFrameCallback((_) => ref.read(recoveryPhraseTargetProvider.notifier).clear());
    }
  }

  void _go(_Step step) => setState(() {
    _step = step;
    if (step == _Step.list || step == _Step.nudgeTesting) _reminder = null;
    if (step != _Step.phraseWords) _words = null;
    if (step != _Step.list) _isPasswordChanged = false;
  });

  void _openPhraseOf(int walletIndex, {BackupPrompt? prompt}) => setState(() {
    _reminder = prompt;
    _phraseWallet = walletIndex;
    _step = _Step.phraseCaution;
  });

  /// Back one level: from a wallet's caution to the list of wallets when
  /// there is more than one, otherwise to the list of settings.
  void _back() {
    if (_reminder?.simulated == true) {
      _go(_Step.nudgeTesting);
      return;
    }
    _go(
      _step == _Step.phraseCaution && ref.read(softwareWalletsProvider).length > 1 ? _Step.phraseWallets : _Step.list,
    );
  }

  @override
  Widget build(BuildContext context) {
    // A window that comes back must not show the phrase without asking again.
    ref.listen<bool>(windowClosedProvider, (_, isClosed) {
      if (isClosed && (_step == _Step.phraseCaution || _step == _Step.phraseWords)) _go(_Step.list);
    });
    final l10n = ref.watch(l10nProvider);
    final words = _words;
    final reminder = _reminder;
    final simulation = kDebugMode && (_step == _Step.nudgeTesting || reminder?.simulated == true)
        ? ref.watch(backupHarnessProvider)
        : null;
    final wallet = reminder == null ? null : ref.watch(backupLabelProvider(reminder));

    final (title, body) = switch (_step) {
      _Step.list => (
        l10n.settingsTitle,
        _SettingsList(onOpen: _go, onOpenPhrase: _openPhraseOf, isPasswordChanged: _isPasswordChanged),
      ),
      _Step.phraseWallets => (l10n.settingsRecoveryPhraseTitle, _PhraseWallets(onOpen: _openPhraseOf)),
      _Step.phraseCaution => (
        wallet ?? l10n.settingsRecoveryPhraseTitle,
        RecoveryPhraseCaution(
          walletIndex: _phraseWallet!,
          onCancel: _back,
          prompt: reminder,
          onApproved: (words) => setState(() {
            _words = words;
            _step = _Step.phraseWords;
          }),
        ),
      ),
      _Step.phraseWords when words != null => (
        wallet ?? l10n.settingsRecoveryPhraseTitle,
        RecoveryPhraseWords(
          walletIndex: _phraseWallet!,
          words: words,
          simulated: reminder?.simulated == true,
          onDone: reminder?.simulated == true ? _back : () => Navigator.of(context).pop(),
        ),
      ),
      _Step.phraseWords => throw StateError('The recovery phrase step has no words.'),
      _Step.walletPassword => (
        l10n.desktopWalletPasswordChangeTitle,
        WalletPasswordStep(
          onCancel: () => _go(_Step.list),
          onChanged: () {
            _go(_Step.list);
            setState(() => _isPasswordChanged = true);
          },
          onBusyChanged: (isBusy) {
            if (mounted) setState(() => _isStepBusy = isBusy);
          },
        ),
      ),
      _Step.reset => (l10n.settingsResetTitle, ResetWalletStep(onCancel: () => _go(_Step.list))),
      _Step.shortcuts => (l10n.settingsKeyboardShortcuts, const KeyboardShortcutsStep()),
      _Step.nudgeTesting => (
        BackupDebugPanel.title,
        BackupDebugPanel(
          simulation: simulation,
          preview: (prompt) => BackupReminder(
            prompt: prompt,
            onTap: () => _openPhraseOf(prompt.walletIndex, prompt: prompt),
          ),
        ),
      ),
      _Step.network => (l10n.desktopNetworkTitle, NetworkStep(onCancel: () => _go(_Step.list))),
    };

    final isList = _step == _Step.list;
    // A busy step is not left by any way back.
    final canGoBack = !isList && !_isStepBusy;

    return SheetBackShortcut(
      onBack: canGoBack ? _back : null,
      child: SheetScaffold(
        // The path names Settings, and goes back to its list.
        header: ShellSheetHeader(
          title: title,
          parent: isList
              ? null
              : (
                  title: l10n.settingsTitle,
                  onBack: () {
                    if (canGoBack) _go(_Step.list);
                  },
                ),
        ),
        body: body,
        // The lists scroll here; a step with buttons scrolls its own body
        // above them.
        bodyScrolls: isList || _step == _Step.phraseWallets || _step == _Step.nudgeTesting,
      ),
    );
  }
}

/// The list: the wallet's rows, then the preferences.
class _SettingsList extends ConsumerStatefulWidget {
  const _SettingsList({required this.onOpen, required this.onOpenPhrase, required this.isPasswordChanged});

  final ValueChanged<_Step> onOpen;

  /// Whether the wallet password was just changed: said under the Wallet
  /// group.
  final bool isPasswordChanged;

  /// Opens the recovery phrase of the wallet at the given index.
  final ValueChanged<int> onOpenPhrase;

  @override
  ConsumerState<_SettingsList> createState() => _SettingsListState();
}

class _SettingsListState extends ConsumerState<_SettingsList> {
  /// Why the language could not be changed, if it could not.
  String? _languageError;

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final availability = ref.watch(approvalAvailabilityProvider);
    final canApprove = availability.value == ApprovalAvailability.available;
    // Said in place of each wallet row's own line when it cannot be used.
    final note = switch (availability) {
      AsyncData(:final value) => approvalUnavailableNote(l10n, value),
      AsyncError(:final error) => l10n.desktopApprovalFailed('$error'),
      _ => null,
    };
    final languageError = _languageError;
    final wallets = ref.watch(softwareWalletsProvider);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SettingsGroup(
          label: l10n.settingsWalletTitle,
          rows: [
            SettingsRow.action(
              key: SettingsSheet.recoveryPhraseRowKey,
              title: l10n.settingsWalletRecoveryPhrase,
              subtitle:
                  note ??
                  (wallets.length > 1
                      ? l10n.desktopRecoveryPhraseWalletsSubtitle(wallets.length)
                      : l10n.settingsWalletRecoveryPhraseSubtitle),
              // One wallet goes straight to its caution; more to a list of them.
              onPressed: !canApprove
                  ? null
                  : wallets.length > 1
                  ? () => widget.onOpen(_Step.phraseWallets)
                  : () => widget.onOpenPhrase(wallets.single.walletIndex),
            ),
            // Only Linux seals the recovery phrase with a wallet password.
            if (defaultTargetPlatform == TargetPlatform.linux)
              SettingsRow.action(
                key: SettingsSheet.walletPasswordRowKey,
                title: l10n.desktopWalletPasswordChangeTitle,
                subtitle: l10n.desktopWalletPasswordChangeSubtitle,
                onPressed: () => widget.onOpen(_Step.walletPassword),
              ),
            SettingsRow.action(
              key: SettingsSheet.resetRowKey,
              title: l10n.settingsWalletReset,
              subtitle: note ?? l10n.settingsWalletResetSubtitle,
              isDestructive: true,
              onPressed: canApprove ? () => widget.onOpen(_Step.reset) : null,
            ),
          ],
        ),
        if (widget.isPasswordChanged) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(CupertinoIcons.checkmark_alt, size: 14, color: context.colorsV3.semanticSage),
              const SizedBox(width: 8),
              Text(
                l10n.desktopWalletPasswordChanged,
                style: context.themeTextV3.body.copyWith(color: context.colorsV3.semanticSage),
              ),
            ],
          ),
        ],
        const SizedBox(height: 22),
        SettingsGroup(
          label: l10n.settingsPreferencesTitle,
          rows: [
            SettingsRow.control(
              title: l10n.settingsPreferencesLanguage,
              subtitle: l10n.settingsPreferencesLanguageSubtitle,
              trailing: LanguagePopUp(
                key: SettingsSheet.languageKey,
                onFailed: (e) {
                  quantusPrint('Saving the chosen language failed: $e');
                  // The list may be gone by now: the sheet closed, or a step opened.
                  if (mounted) setState(() => _languageError = l10n.settingsLanguageError('$e'));
                },
              ),
            ),
            const NotificationsRow(),
            SettingsRow.action(
              key: SettingsSheet.keyboardShortcutsRowKey,
              title: l10n.settingsKeyboardShortcuts,
              subtitle: l10n.settingsKeyboardShortcutsSubtitle,
              onPressed: () => widget.onOpen(_Step.shortcuts),
            ),
            if (kDebugMode)
              SettingsRow.action(
                title: BackupDebugPanel.title,
                subtitle: BackupDebugPanel.subtitle,
                onPressed: () => widget.onOpen(_Step.nudgeTesting),
              ),
          ],
        ),
        if (languageError != null) ...[
          const SizedBox(height: 12),
          Text(languageError, style: context.themeTextV3.body.copyWith(color: context.colorsV3.semanticEmber)),
        ],
        // Hidden on mainnet until revealed: it is for those who run a chain.
        if (ref.watch(networkSettingShownProvider)) ...[
          const SizedBox(height: 22),
          SettingsGroup(
            label: l10n.desktopNetworkGroup,
            rows: [
              SettingsRow.action(
                key: SettingsSheet.networkRowKey,
                title: l10n.desktopNetworkTitle,
                subtitle: networkKindName(l10n, ref.watch(networkInUseProvider).kind),
                onPressed: () => widget.onOpen(_Step.network),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The software wallets, one row each, named with their accounts: the
/// recovery phrase of each can be shown. Many wallets scroll in the sheet.
class _PhraseWallets extends ConsumerWidget {
  const _PhraseWallets({required this.onOpen});

  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    return SettingsGroup(
      label: l10n.desktopRecoveryPhraseChooseWallet,
      rows: [
        for (final wallet in ref.watch(softwareWalletsProvider))
          SettingsRow.action(
            key: SettingsSheet.phraseWalletKey(wallet.walletIndex),
            title: wallet.name,
            subtitle: wallet.accounts.join(', '),
            onPressed: () => onOpen(wallet.walletIndex),
          ),
      ],
    );
  }
}
