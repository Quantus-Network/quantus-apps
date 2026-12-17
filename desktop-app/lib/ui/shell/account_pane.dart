import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/account_management_providers.dart';
import 'package:quantus_desktop_wallet/providers/activity_providers.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_inspector.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_panel.dart';
import 'package:quantus_desktop_wallet/ui/activity/in_progress_panel.dart';
import 'package:quantus_desktop_wallet/ui/activity/open_proposals_panel.dart';
import 'package:quantus_desktop_wallet/ui/components/balance_card.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/panel_resize_handle.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/ui/shell/backup_reminder.dart';
import 'package:quantus_desktop_wallet/ui/shell/panel_widths.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/utils/account_actions.dart';

/// The active account's panels: its balance, with where it is paid; what of
/// it is still under way and, for a multisig, its open proposals, each only
/// as tall as it needs up to about five rows; then its activity, down to the
/// window's foot; and, at the right, what is open of it, resizable from the
/// gap beside it. Its actions are in the top bar. Where the window is too
/// short for them all, the column scrolls rather than squeeze them.
///
/// A click in the lists puts the keys there: ↑ and ↓ walk every row that
/// opens, the lists as one, Tab moves the keys into the panel at the right,
/// and Esc closes it. The panel the keys are in has the lighter border.
class AccountPane extends ConsumerStatefulWidget {
  const AccountPane({super.key});

  /// The column of panels, which scrolls where the window is too short.
  static const columnKey = Key('account-pane-column');

  /// The most In progress and Open proposals grow to before they scroll:
  /// their header and about five rows.
  static const double listCap = Panel.headerHeight + 1 + 16 + 5 * _rowHeight;

  /// The least Activity is given: its header, a day's heading and about
  /// five rows.
  static const double activityLeast = Panel.headerHeight + 1 + 32 + 5 * _rowHeight + 8;

  /// A row of the lists, about.
  static const double _rowHeight = 56;

  @override
  ConsumerState<AccountPane> createState() => _AccountPaneState();
}

class _AccountPaneState extends ConsumerState<AccountPane> {
  final _lists = FocusNode(debugLabel: 'activity lists');
  final _inspector = FocusNode(debugLabel: 'activity inspector');

  @override
  void initState() {
    super.initState();
    _lists.addListener(_onFocusChange);
    _inspector.addListener(_onFocusChange);
  }

  @override
  void dispose() {
    _lists.dispose();
    _inspector.dispose();
    super.dispose();
  }

  void _onFocusChange() => setState(() {});

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);

    return ref
        .watch(activeAccountProvider)
        .when(
          loading: () => const Center(child: Loader()),
          error: (_, _) => _message(context, l10n.accountsSheetFailedLoadActiveAccount),
          data: (active) => active == null ? _message(context, l10n.homeNoActiveAccount) : _content(active),
        );
  }

  Widget _message(BuildContext context, String message) {
    return Center(
      child: Text(message, style: context.themeTextV3.body.copyWith(color: context.colorsV3.textMuted)),
    );
  }

  /// Every row that opens, in the order the lists show them.
  List<OpenedActivity> _openable() {
    final account = ref.read(activeAccountProvider).value?.account;
    final swapRows = [
      if (account != null)
        for (final swap in ref.read(accountSwapsProvider(account.accountId))) OpenedSwap(swap.id),
    ];
    final view = ref.read(activityViewProvider).value;
    if (view == null) return swapRows;
    OpenedActivity of(TransactionEvent tx) => switch (tx) {
      MultisigProposalEvent(:final proposal) => OpenedProposal(proposal),
      _ => OpenedTransaction(tx),
    };
    final proposals = ref.read(openProposalsViewProvider)?.value;
    return [
      ...swapRows,
      for (final tx in view.inProgress) of(tx),
      for (final pending in proposals?.proposing ?? const <PendingMultisigProposalEvent>[]) OpenedTransaction(pending),
      for (final proposal in proposals?.open ?? const <MultisigProposal>[]) OpenedProposal(proposal),
      for (final tx in view.settled) of(tx),
    ];
  }

  /// Opens the row [by] rows from the open one, or the first when none is.
  void _step(int by) {
    final rows = _openable();
    if (rows.isEmpty) return;
    final current = ref.read(openedActivityViewProvider)?.id;
    final at = rows.indexWhere((row) => row.id == current);
    final next = at < 0 ? 0 : (at + by).clamp(0, rows.length - 1);
    ref.read(openedActivityProvider.notifier).open(rows[next]);
  }

  bool get _isOpen => ref.read(openedActivityViewProvider) != null;

  KeyEventResult _onListsKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    switch (event.logicalKey) {
      case LogicalKeyboardKey.arrowDown:
        _step(1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.arrowUp:
        _step(-1);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.escape when _isOpen && event is KeyDownEvent:
        ref.read(openedActivityProvider.notifier).close();
        return KeyEventResult.handled;
      case LogicalKeyboardKey.tab when _isOpen && !HardwareKeyboard.instance.isShiftPressed:
        _inspector.requestFocus();
        return KeyEventResult.handled;
      default:
        return KeyEventResult.ignored;
    }
  }

  KeyEventResult _onInspectorKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.escape) return KeyEventResult.ignored;
    ref.read(openedActivityProvider.notifier).close();
    _lists.requestFocus();
    return KeyEventResult.handled;
  }

  /// [panel] in the column, [Panel.gap] under what is above it.
  static Widget _spaced(Widget panel) => SliverPadding(
    padding: const EdgeInsets.only(top: Panel.gap),
    sliver: SliverToBoxAdapter(child: panel),
  );

  Widget _content(DisplayAccount active) {
    // What was open and is no longer in the lists stays closed. A proposal
    // opened while it was being proposed is, once the network has created
    // it, opened as that proposal: what then becomes of it is answered for as
    // for any proposal, even while the lists do not have it.
    ref.listen(openedActivityViewProvider, (_, opened) {
      if (opened != null && (opened is! OpenedProposal || ref.read(openedActivityProvider) is OpenedProposal)) return;
      // After the frame: the providers that found it gone, or found it
      // created, are still being rebuilt in this one.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final now = ref.read(openedActivityViewProvider);
        final notifier = ref.read(openedActivityProvider.notifier);
        if (now == null) {
          notifier.close();
        } else if (now is OpenedProposal && ref.read(openedActivityProvider) is! OpenedProposal) {
          notifier.open(now);
        }
      });
    });
    final account = active.account;
    final backupPrompt = ref.watch(backupReminderProvider);
    final view = ref.watch(activityViewProvider).value;
    final inProgress = view?.inProgress ?? const <TransactionEvent>[];
    final multisig = account is MultisigAccount ? account : null;
    final swaps = ref.watch(accountSwapsProvider(account.accountId));
    final showsInProgress = inProgress.isNotEmpty || swaps.isNotEmpty;
    final opened = ref.watch(openedActivityViewProvider);
    final inspectorWidth = ref.watch(inspectorWidthProvider);
    final inspector = ref.read(inspectorWidthProvider.notifier);

    // The keys are in the lists, in the panel that holds the open row (in
    // Activity while none is open), or in the panel at the right.
    final listsHaveKeys = _lists.hasFocus;
    final openId = opened?.id;
    final proposals = ref.watch(openProposalsViewProvider)?.value;
    final holder = openId == null
        ? ActivityPanel
        : swaps.any((swap) => swap.id == openId) || inProgress.any((tx) => tx.id == openId)
        ? InProgressPanel
        : [
            ...?proposals?.proposing.map((pending) => pending.id),
            ...?proposals?.open.map((proposal) => proposal.entityId),
          ].contains(openId)
        ? OpenProposalsPanel
        : ActivityPanel;
    bool holds(Type panel) => listsHaveKeys && holder == panel;

    // The regions take the keys without a node of their own for a screen
    // reader, which would merge what they hold.
    final lists = Focus(
      focusNode: _lists,
      includeSemantics: false,
      onKeyEvent: _onListsKey,
      child: Listener(
        onPointerDown: (_) => _lists.requestFocus(),
        // In a short window the column scrolls rather than squeeze its
        // panels: each keeps a height it can be read at.
        child: ScrollEdgeFade(
          child: CustomScrollView(
            key: AccountPane.columnKey,
            slivers: [
              SliverToBoxAdapter(
                child: BalanceCard(
                  account: account,
                  receives: accountActions(
                    active,
                    swapAvailable: false,
                  ).any((action) => action.kind == AccountActionKind.receive),
                ),
              ),
              if (backupPrompt != null)
                _spaced(
                  BackupReminder(
                    prompt: backupPrompt,
                    onTap: () => ref
                        .read(accountManagerProvider)
                        .openRecoveryPhrase(backupPrompt.walletIndex, prompt: backupPrompt),
                  ),
                ),
              if (showsInProgress)
                _spaced(
                  InProgressPanel(
                    transactions: inProgress,
                    swaps: swaps,
                    maxHeight: AccountPane.listCap,
                    isFocused: holds(InProgressPanel),
                    rowsHaveKeys: listsHaveKeys,
                  ),
                ),
              if (multisig != null)
                _spaced(
                  OpenProposalsPanel(
                    multisig: multisig,
                    maxHeight: AccountPane.listCap,
                    isFocused: holds(OpenProposalsPanel),
                    rowsHaveKeys: listsHaveKeys,
                  ),
                ),
              // Activity takes the rest of the window, and never less than
              // [AccountPane.activityLeast].
              SliverLayoutBuilder(
                builder: (context, constraints) => SliverPadding(
                  padding: const EdgeInsets.only(top: Panel.gap),
                  sliver: SliverToBoxAdapter(
                    child: SizedBox(
                      height: math.max(
                        constraints.viewportMainAxisExtent - constraints.precedingScrollExtent - Panel.gap,
                        AccountPane.activityLeast,
                      ),
                      child: ActivityPanel(isFocused: holds(ActivityPanel), rowsHaveKeys: listsHaveKeys),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        // As shown: it gives way to the lists in a narrow window, once the
        // sidebar has.
        final shown = shownInspectorWidth(paneWidth: constraints.maxWidth, made: inspectorWidth);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: lists),
            if (opened != null) ...[
              PanelResizeHandle(
                width: shown,
                resizes: ResizedPanel.right,
                onResize: inspector.resizeTo,
                onResizeEnd: () => unawaited(inspector.save()),
              ),
              SizedBox(
                width: shown,
                child: Focus(
                  focusNode: _inspector,
                  includeSemantics: false,
                  onKeyEvent: _onInspectorKey,
                  child: Listener(
                    onPointerDown: (_) => _inspector.requestFocus(),
                    child: ActivityInspector(isFocused: _inspector.hasFocus),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
