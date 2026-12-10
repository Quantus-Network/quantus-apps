import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/models/wallet_presence.dart';
import 'package:quantus_desktop_wallet/providers/account_management_providers.dart';
import 'package:quantus_desktop_wallet/providers/background_mode_provider.dart';
import 'package:quantus_desktop_wallet/providers/balances_hidden.dart';
import 'package:quantus_desktop_wallet/providers/boot_intro_provider.dart';
import 'package:quantus_desktop_wallet/providers/password_prompt_provider.dart';
import 'package:quantus_desktop_wallet/providers/open_wallets_provider.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/providers/wallet_slots_provider.dart';
import 'package:quantus_desktop_wallet/providers/shortcut_bindings_provider.dart';
import 'package:quantus_desktop_wallet/providers/wallet_password_provider.dart';
import 'package:quantus_desktop_wallet/providers/wallet_presence_provider.dart';
import 'package:quantus_desktop_wallet/services/app_updates.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/services/background_mode.dart';
import 'package:quantus_desktop_wallet/ui/accounts/account_menu_entries.dart';
import 'package:quantus_desktop_wallet/ui/approval/wallet_password_dialog.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_dialog.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/panel_resize_handle.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/boot_intro.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_flow.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_pane.dart';
import 'package:quantus_desktop_wallet/ui/shell/app_menu.dart';
import 'package:quantus_desktop_wallet/ui/shell/app_menu_bar.dart';
import 'package:quantus_desktop_wallet/ui/shell/live_data_scope.dart';
import 'package:quantus_desktop_wallet/ui/shell/missing_phrase_dialog.dart';
import 'package:quantus_desktop_wallet/ui/shell/network_reveal.dart';
import 'package:quantus_desktop_wallet/ui/shell/panel_widths.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_footer.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_header.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_desktop_wallet/ui/shell/wallet_locked_page.dart';
import 'package:quantus_desktop_wallet/ui/shell/wallet_password_locked_page.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/telemetry.dart';
import 'package:wallet_core/services/wallet_creation_service.dart';
import 'package:wallet_core/utils/account_utils.dart';
import 'package:wallet_core/utils/provider_reader.dart';

/// The window's frame: the menus, and under them onboarding until the device
/// has a wallet, then the top bar over the panels (the sidebar, and beside it
/// the panes for what the sidebar has selected) over the footer, and the sheet
/// over them when one is open.
class DesktopShell extends ConsumerStatefulWidget {
  const DesktopShell({super.key});

  /// The bar across the top of the window, which sheets hang from.
  static const topBarKey = Key('shell-top-bar');

  @override
  ConsumerState<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends ConsumerState<DesktopShell> {
  static const _introFade = Duration(milliseconds: 500);
  static const _sheetSlide = Duration(milliseconds: 220);

  /// Whether the boot intro is covering Welcome.
  bool _isIntroPlaying = false;

  /// The top bar, which sheets hang from.
  final _topBar = GlobalKey();

  /// Where the top bar ends, in the coordinates sheets are drawn in.
  /// Measured rather than assumed: on Windows and Linux the menu bar sits in
  /// the window above it.
  double _sheetTop() {
    final bar = _topBar.currentContext?.findRenderObject() as RenderBox?;
    if (bar == null) throw StateError('A sheet was opened with no top bar to hang from.');
    final overlay = Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject()! as RenderBox;
    return bar.localToGlobal(Offset(0, bar.size.height), ancestor: overlay).dy;
  }

  /// The first account of a wallet the Import Wallet sheet just imported,
  /// to be shown once the sheet has closed.
  Account? _imported;

  /// The account the Connect Cold Wallet sheet just saved, to be shown once
  /// the sheet has closed.
  Account? _connectedColdWallet;

  /// Imports a wallet into the next free slot, on the shell's ref: the
  /// wallet's encrypted account is restored after the sheet has gone. The
  /// slot is read once no wallet is being removed ([walletSlotsProvider]),
  /// and the encrypted account is stored in a later turn of its own.
  Future<void> _importWallet(String mnemonic, {required Future<bool> Function(Object error) onScanFailed}) =>
      ref.read(walletSlotsProvider).run(() async {
        final accounts = await ref.read(settingsServiceProvider).getAccounts();
        if (!mounted) return;
        _imported = await importSoftwareWallet(
          ref,
          mnemonic: mnemonic,
          walletIndex: nextWalletIndex(accounts),
          onScanFailed: onScanFailed,
          inWalletQueue: ref.read(walletSlotsProvider).run,
        );
      });

  /// Creates another wallet, on the shell's ref: the wallet's Encrypted
  /// account is added after the menu that asked has gone.
  void _createWallet() => unawaited(ref.read(accountManagerProvider).createWallet(() => createSoftwareWallet(ref)));

  void _present(ShellSheet? sheet) {
    if (sheet == null) return;
    final top = _sheetTop();
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: context.colorsV3.bgVoid.useOpacity(0.6),
      transitionDuration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : _sheetSlide,
      pageBuilder: (_, animation, _) => _SheetPlacement(
        animation: animation,
        top: top,
        child: ShellSheetView(
          sheet: sheet,
          importWallet: _importWallet,
          onColdWalletConnected: (account) => _connectedColdWallet = account,
        ),
      ),
      // The sheet slides itself; the barrier fades on its own.
      transitionBuilder: (_, _, _, child) => child,
    ).whenComplete(() {
      if (!mounted) return;
      ref.read(shellSheetProvider.notifier).closed();
      final imported = _imported;
      _imported = null;
      if (imported != null) unawaited(ref.read(accountManagerProvider).finishImport(imported));
      final connected = _connectedColdWallet;
      _connectedColdWallet = null;
      if (connected != null) unawaited(ref.read(accountManagerProvider).finishConnectColdWallet(connected));
    });
  }

  /// Asks for the wallet password in a dialog over the window, and over the
  /// sheet that asked.
  Future<void> _askForPassword(PasswordPromptRequest request) async {
    final prompt = ref.read(passwordPromptProvider.notifier);
    final bool approved;
    try {
      approved = await showWalletPasswordDialog(context, request);
    } catch (error, stackTrace) {
      prompt.fail(error, stackTrace);
      return;
    }
    prompt.finish(approved: approved);
  }

  void _onWalletPresence(AsyncValue<WalletPresence>? previous, AsyncValue<WalletPresence> next) {
    // A check that failed: the one at start, or one asked for again after the
    // recovery phrase could not be read. Its text is shown, never sent.
    if (next case AsyncError(:final error)) {
      ref
          .read(telemetryProvider)
          .sendError(
            previous?.value == null ? 'Checking for a wallet at start failed' : 'Checking for a wallet again failed',
            error: error,
          );
    }
    switch (next.value) {
      // Found by a check. A failed Try Again keeps this value too, but found
      // nothing new, and its dialog asks again by itself.
      case WalletPresence.phraseMissing when next is AsyncData:
        ref.read(telemetryProvider).sendEvent('user_lost_mnemonic');
        unawaited(_reportMissingPhrase());
      // Found by the check at start, or by checking again after the phrase
      // could not be read or Windows Hello was cancelled. A wallet that
      // onboarding just added is complete already.
      case WalletPresence.present
          when previous?.value == null ||
              previous?.value == WalletPresence.phraseMissing ||
              previous?.value == WalletPresence.locked:
        unawaited(_finishWalletSetup());
      // Likewise found at start: the intro comes before the first Welcome
      // only, not before one reached by wiping a wallet.
      case WalletPresence.none when previous?.value == null:
        _playIntroOnce();
      default:
    }
  }

  /// Plays the boot intro if this device has never shown it. With the
  /// system's reduced motion on it is left for a later start.
  void _playIntroOnce() {
    if (ref.read(bootIntroSeenProvider) || MediaQuery.disableAnimationsOf(context)) return;
    setState(() => _isIntroPlaying = true);
    // Recorded as it starts, so quitting half way does not bring it back.
    unawaited(ref.read(bootIntroSeenProvider.notifier).markSeen());
  }

  /// Says the wallet cannot be used, and asks until the person chooses: Try
  /// Again reads the keychain again, Quit quits, and the wallet is wiped only
  /// when its removal is confirmed. The phrase may still be there, hidden by a
  /// locked keychain or a changed app.
  Future<void> _reportMissingPhrase() async {
    final l10n = ref.read(l10nProvider);
    final presence = ref.read(walletPresenceProvider.notifier);
    while (true) {
      if (!mounted) return;
      final choice = await showMissingPhraseDialog(context, l10n);
      switch (choice) {
        case MissingPhraseChoice.tryAgain:
          // Asks again while the phrase is missing or the check failed, since
          // the failure's text alone offers no way on. Anything else is shown
          // by what the check found.
          final found = await presence.checkAgain();
          if (found != null && found != WalletPresence.phraseMissing) return;
        case MissingPhraseChoice.quit:
          ref.read(backgroundModeProvider).quitNow();
          return;
        case MissingPhraseChoice.removeWallet:
          if (!mounted) return;
          final confirmed = await showDesktopDialog(
            context,
            title: l10n.walletInitErrorRemoveTitle,
            body: l10n.walletInitErrorRemoveBody,
            actionLabel: l10n.walletInitErrorRemoveConfirm,
            cancelLabel: l10n.commonCancel,
            isDestructive: true,
            barrierDismissible: false,
          );
          if (!confirmed) continue;
          if (mounted) await presence.wipeWallet();
          return;
        case null:
          return;
      }
    }
  }

  /// Whether [password] is the wallet password; if so the wallet opens, as a
  /// start with its phrase in reach does.
  Future<bool> _unlockWithPassword(String password) async {
    if (!await ref.read(walletPasswordSealProvider).unlock(password)) return false;
    await ref.read(walletPresenceProvider.notifier).checkAgain();
    return true;
  }

  /// Forgot the password?: the wallet is wiped only once its removal is
  /// confirmed, then Welcome offers to import it again.
  Future<void> _offerToRemoveLockedWallet() async {
    final l10n = ref.read(l10nProvider);
    final confirmed = await showDesktopDialog(
      context,
      title: l10n.desktopWalletPasswordRemoveTitle,
      body: l10n.desktopWalletPasswordRemoveBody,
      actionLabel: l10n.walletInitErrorRemoveWallet,
      cancelLabel: l10n.commonCancel,
      isDestructive: true,
      barrierDismissible: false,
    );
    if (confirmed && mounted) await ref.read(walletPresenceProvider.notifier).wipeWallet();
  }

  /// Says an account could not be made the active account, and why.
  Future<void> _reportSwitchFailure(AccountSwitchFailure failure) async {
    final l10n = ref.read(l10nProvider);
    await showDesktopDialog(
      context,
      title: l10n.desktopAccountSwitchFailedTitle,
      body: l10n.desktopAccountSwitchFailedMessage(failure.account.account.name, '${failure.error}'),
      actionLabel: l10n.commonClose,
      barrierDismissible: true,
    );
    if (mounted) ref.read(accountSwitchFailureProvider.notifier).clear();
  }

  /// Asks what to do about the work under way, the person having asked to
  /// quit. Only the two answers close the question.
  Future<void> _askAboutQuitting() async {
    final l10n = ref.read(l10nProvider);
    final finishFirst = await showDesktopDialog(
      context,
      title: l10n.desktopQuitPendingTitle,
      body: l10n.desktopQuitPendingBody,
      actionLabel: l10n.desktopQuitFinishFirst,
      cancelLabel: l10n.desktopQuitNow,
      barrierDismissible: false,
    );
    if (!mounted) return;
    final background = ref.read(backgroundModeProvider);
    if (finishFirst) {
      await background.finishThenQuit();
    } else {
      background.quitNow();
    }
  }

  /// Finishes what an earlier run left undone: an import's account scan that
  /// was skipped or interrupted, and a software wallet's encrypted account,
  /// stored once no wallet is being added or removed ([walletSlotsProvider])
  /// so that a wallet removed meanwhile does not get it back. There too, the
  /// encrypted accounts take the language's name, which they follow.
  Future<void> _finishWalletSetup() async {
    try {
      final scanned = await ref.read(walletCreationServiceProvider).resumePendingAccountScans();
      if (!mounted) return;
      final encryptedChanged = await ref.read(walletSlotsProvider).run(() async {
        if (!mounted) return false;
        final renamed = await renameEncryptedAccounts(ref);
        final added = mounted && await ensureEncryptedAccounts(ref);
        return renamed || added;
      });
      if (mounted && (scanned || encryptedChanged)) invalidateAccountProviders(ref);
    } catch (e) {
      quantusPrint('Finishing the wallet setup at start failed: $e');
      if (mounted) ref.read(telemetryProvider).sendError('Finishing the wallet setup at start failed', error: e);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ShellSheet?>(shellSheetProvider, (_, sheet) => _present(sheet));
    ref.listen<PasswordPromptRequest?>(passwordPromptProvider, (_, request) {
      if (request != null) unawaited(_askForPassword(request));
    });
    ref.listen<bool>(quitQuestionProvider, (_, isAsking) {
      if (isAsking) unawaited(_askAboutQuitting());
    });
    ref.listen<AsyncValue<WalletPresence>>(walletPresenceProvider, _onWalletPresence);
    ref.listen<AccountSwitchFailure?>(accountSwitchFailureProvider, (_, failure) {
      if (failure != null) unawaited(_reportSwitchFailure(failure));
    });

    final useNativeMenuBar = defaultTargetPlatform == TargetPlatform.macOS;
    final isSidebarVisible = ref.watch(sidebarVisibleProvider);
    final presence = ref.watch(walletPresenceProvider);

    return Scaffold(
      body: AppMenuBar(
        useNativeMenuBar: useNativeMenuBar,
        menus: _menus(ref.watch, useNativeMenuBar: useNativeMenuBar, answersKeys: false),
        resolveMenus: () => _menus(ref.read, useNativeMenuBar: useNativeMenuBar, answersKeys: true),
        child: switch (presence) {
          AsyncError(:final error) => _StartFailure(error: error),
          AsyncValue(value: WalletPresence.present) => LiveDataScope(
            child: NetworkReveal(child: _wallet(isSidebarVisible)),
          ),
          AsyncValue(value: WalletPresence.locked) when defaultTargetPlatform == TargetPlatform.linux =>
            WalletPasswordLockedPage(
              onUnlock: _unlockWithPassword,
              onQuit: () => ref.read(backgroundModeProvider).quitNow(),
              onForgot: _offerToRemoveLockedWallet,
            ),
          AsyncValue(value: WalletPresence.locked) => WalletLockedPage(
            onUnlock: () => ref.read(walletPresenceProvider.notifier).checkAgain(),
            onQuit: () => ref.read(backgroundModeProvider).quitNow(),
          ),
          AsyncValue(value: WalletPresence.none) => AnimatedSwitcher(
            duration: _introFade,
            child: _isIntroPlaying
                ? BootIntro(onFinished: () => setState(() => _isIntroPlaying = false))
                : OnboardingFlow(
                    // Both run on the shell's ref, not the flow's: an import
                    // restores the wallet's encrypted account after the flow
                    // has left the window.
                    createWallet: () => createSoftwareWallet(ref),
                    // Onboarding runs only on a device with no wallet, so the
                    // wallet it imports is the first.
                    importWallet: (mnemonic, {required onScanFailed}) => importSoftwareWallet(
                      ref,
                      mnemonic: mnemonic,
                      walletIndex: 0,
                      onScanFailed: onScanFailed,
                      inWalletQueue: ref.read(walletSlotsProvider).run,
                    ),
                    checkPhrase: (mnemonic) async => (await checkRecoveryPhraseToImport(ref, mnemonic)).phrase,
                    onFinished: () => ref.read(walletPresenceProvider.notifier).walletAdded(),
                  ),
          ),
          // Still checking, or about to wipe a wallet whose phrase is gone.
          _ => const Center(child: Loader()),
        },
      ),
    );
  }

  /// The app's menus for what [read] finds: watched, as they are drawn; read
  /// at a key press, as they are at that moment. With [answersKeys], New
  /// Account's shortcut follows a switch still being saved; an item chosen
  /// from the drawn menus keeps the wallet it names.
  List<PlatformMenu> _menus(ProviderReader read, {required bool useNativeMenuBar, required bool answersKeys}) {
    // The Account and View menus act on the wallet, so they wait for one.
    final hasWallet = read(walletPresenceProvider).value == WalletPresence.present;
    final hasSheet = read(shellSheetProvider) != null;
    // A sheet is for the account it opened on, so nothing moves under it.
    final canNavigate = hasWallet && !hasSheet;
    final sidebar = ref.read(sidebarNavigatorProvider);
    final manager = ref.read(accountManagerProvider);
    final newAccountWallets = hasWallet ? read(softwareWalletsProvider) : const <SoftwareWallet>[];
    final activeWallet = read(activeWalletIndexProvider);
    final offersColdWallets = read(remoteConfigProvider).enableKeystoneHardwareWallet;
    // On a Cold Wallet account, ⌘N opens Connect Cold Wallet, as on the phone.
    final active = read(activeAccountProvider).value?.account;
    final coldWalletHasShortcut =
        hasWallet && offersColdWallets && active is Account && active.accountType == AccountType.keystone;

    return buildAppMenus(
      l10n: read(l10nProvider),
      useNativeMenuBar: useNativeMenuBar,
      accountActions: read(menuAccountActionsProvider),
      accountItems: hasWallet ? _accountItems(read) : const [],
      newAccountWallets: newAccountWallets,
      // While a switch is being saved, ⌘N is meant for the account it ends
      // on, which may be in a software wallet even if the active one is not.
      newAccountShortcutWallet: newAccountWallets.any((wallet) => wallet.walletIndex == activeWallet)
          ? activeWallet
          : read(shellNavigationProvider) && !coldWalletHasShortcut
          ? newAccountWallets.firstOrNull?.walletIndex
          : null,
      onNewAccount: (walletIndex) => unawaited(manager.createAccount(walletIndex)),
      onNewAccountByKey: answersKeys ? () => unawaited(manager.createInActiveWallet()) : null,
      onNewWallet: hasWallet ? _createWallet : null,
      offersColdWallets: offersColdWallets,
      coldWalletHasShortcut: coldWalletHasShortcut,
      offersMultisigs: read(remoteConfigProvider).enableMultisig,
      canCreateMultisig: hasWallet && read(multisigCreatorProvider) != null,
      accounts: hasWallet ? read(sidebarAccountsProvider) : const [],
      shortcuts: read(isRecordingShortcutProvider) ? null : read(shortcutBindingsProvider).bindings,
      isSidebarVisible: read(sidebarVisibleProvider),
      canOpenSheet: canNavigate,
      onOpenSheet: (sheet) => ref.read(shellSheetProvider.notifier).open(sheet),
      onShowAccount: canNavigate ? (account) => unawaited(sidebar.showAccount(account)) : null,
      onMoveInSidebar: canNavigate ? (rows) => unawaited(sidebar.move(rows)) : null,
      onToggleSidebar: hasWallet ? () => ref.read(sidebarVisibleProvider.notifier).toggle() : null,
      isBalanceHidden: read(isBalanceHiddenProvider),
      onToggleBalances: hasWallet ? () => unawaited(toggleBalancesHidden(ref)) : null,
      onRefresh: hasWallet ? () => unawaited(refreshWallet(ref)) : null,
      onCloseWindow: () => unawaited(ref.read(backgroundModeProvider).closeWindow()),
      onOpenLink: (url) => unawaited(ref.read(openExternalUrlProvider)(url)),
      onCheckForUpdates: read(hasAppUpdatesProvider).value == true
          ? () => unawaited(ref.read(appUpdatesProvider).checkForUpdates())
          : null,
    );
  }

  /// The active account's own items for the Account menu, once the
  /// accounts are known; an entrusted account has none. Each acts on the
  /// account active when its turn comes, as Receive and Send do: one pressed
  /// while an account switch is being saved is meant for the account switched
  /// to ([AccountManager.runOnActive]).
  List<AccountMenuEntry?> _accountItems(ProviderReader read) {
    final active = read(activeAccountProvider).value?.account;
    final accounts = read(accountsProvider).value;
    if (active == null || accounts == null || (active is! Account && active is! MultisigAccount)) return const [];
    final manager = ref.read(accountManagerProvider);
    return [
      for (final entry in accountMenuEntries(read(l10nProvider), active, accounts, manager))
        if (entry == null)
          null
        else
          AccountMenuEntry(
            entry.label,
            action: entry.action,
            command: entry.command,
            isDestructive: entry.isDestructive,
            onSelected: () => unawaited(manager.runOnActive(entry.action)),
          ),
    ];
  }

  Widget _wallet(bool isSidebarVisible) {
    // As shown: it gives way to what is open beside it in a narrow window.
    final sidebarWidth = shownSidebarWidthOf(context, ref);
    final sidebar = ref.read(sidebarWidthProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KeyedSubtree(
          key: _topBar,
          child: const ShellTopBar(key: DesktopShell.topBarKey),
        ),
        const MenuDivider(),
        Expanded(
          child: Stack(
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isSidebarVisible) ...[
                    SizedBox(
                      width: sidebarWidth,
                      child: Sidebar(onNewWallet: _createWallet),
                    ),
                    VerticalDivider(width: sidebarEdge, thickness: sidebarEdge, color: context.colorsV3.borderHairline),
                  ],
                  const Expanded(
                    child: Padding(padding: Panel.paneInsets, child: AccountPane()),
                  ),
                ],
              ),
              // Over the sidebar's edge, reaching a little to either side of
              // the hairline so it can be caught.
              if (isSidebarVisible)
                Positioned(
                  left: sidebarWidth + sidebarEdge / 2 - _sidebarHandleWidth / 2,
                  width: _sidebarHandleWidth,
                  top: 0,
                  bottom: 0,
                  child: PanelResizeHandle(
                    width: sidebarWidth,
                    thickness: _sidebarHandleWidth,
                    onResize: sidebar.resizeTo,
                    onResizeEnd: () => unawaited(sidebar.save()),
                  ),
                ),
            ],
          ),
        ),
        const MenuDivider(),
        const ShellFooter(),
      ],
    );
  }

  /// How wide the sidebar's edge can be caught to resize it.
  static const double _sidebarHandleWidth = 9;
}

/// Where a sheet goes: hanging from the bottom of the top bar, [top] down
/// the window, centred on the panels beside the sidebar, sliding down from
/// under the bar as [animation] runs.
class _SheetPlacement extends ConsumerWidget {
  const _SheetPlacement({required this.animation, required this.top, required this.child});

  final Animation<double> animation;
  final double top;
  final Widget child;

  /// Space kept between a sheet and the panels' sides.
  static const double _sideMargin = 20;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final panelsLeft =
        (ref.watch(sidebarVisibleProvider) ? shownSidebarWidthOf(context, ref) + sidebarEdge : 0) +
        Panel.paneInsets.left;

    return Padding(
      padding: EdgeInsets.only(left: panelsLeft, right: Panel.paneInsets.right, top: top),
      // Clipped at the bar, so the sheet comes out from under it.
      child: ClipRect(
        child: Align(
          alignment: Alignment.topCenter,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: _sideMargin),
            child: ConstrainedBox(
              // As wide as a sheet grows, or as the pane allows.
              constraints: const BoxConstraints.tightFor(width: ShellSheetView.maxWidth),
              child: SlideTransition(
                position: Tween(begin: const Offset(0, -1), end: Offset.zero).animate(
                  CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic),
                ),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shown when the check for a wallet itself failed: the app cannot tell what
/// is on the device, so it says why and offers nothing else.
class _StartFailure extends StatelessWidget {
  const _StartFailure({required this.error});

  final Object error;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          '$error',
          textAlign: TextAlign.center,
          style: context.themeTextV3.body.copyWith(color: context.colorsV3.semanticEmber),
        ),
      ),
    );
  }
}
