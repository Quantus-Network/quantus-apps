import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/activity_providers.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_panel.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_row_view.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_skeleton.dart';
import 'package:quantus_desktop_wallet/ui/activity/in_progress_panel.dart';
import 'package:quantus_desktop_wallet/ui/components/balance_card.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/ui/receive/receive_sheet.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_pane.dart';
import 'package:quantus_desktop_wallet/ui/shell/backup_reminder.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_desktop_wallet/utils/ascii_field.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/active_account_transactions_provider.dart';
import 'package:wallet_core/providers/filtered_all_transactions_provider.dart';
import 'package:wallet_core/providers/multisig_providers.dart';
import 'package:wallet_core/providers/pending_multisig_approvals_provider.dart';
import 'package:wallet_core/providers/pending_multisig_proposals_provider.dart';
import 'package:wallet_core/providers/pending_transactions_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/global_history_polling_service.dart';

import '../../fakes.dart';
import '../components/expect_scrolling_fades.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));
final _now = DateTime.now();

TransferEvent _transfer(String id, {required String from, required String to, required Duration ago, DateTime? now}) =>
    TransferEvent(
      id: id,
      from: from,
      to: to,
      amount: oneToken * BigInt.from(5),
      timestamp: (now ?? _now).subtract(ago),
      fee: FakeSendChain.usualFee,
      extrinsicHash: '0x$id',
      blockNumber: 1,
      blockHash: '0xblock',
    );

TransferEvent _sent(String id, Duration ago, {DateTime? now}) =>
    _transfer(id, from: 'qzMain', to: 'qzBob', ago: ago, now: now);
TransferEvent _received(String id, Duration ago, {DateTime? now}) =>
    _transfer(id, from: 'qzBob', to: 'qzMain', ago: ago, now: now);

ReversibleTransferEvent _scheduled(String id, Duration fromNow) => ReversibleTransferEvent(
  id: id,
  from: 'qzMain',
  to: 'qzBob',
  amount: oneToken,
  timestamp: _now,
  txId: '0x$id',
  status: ReversibleTransferStatus.SCHEDULED,
  scheduledAt: _now.add(fromNow),
  blockNumber: 1,
  blockHash: '0xblock',
);

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));

/// Opens Main's wallet on the history the [chain] holds, with Main active
/// unless [active] says otherwise.
Future<void> _open(
  WidgetTester tester, {
  FakeSendChain? chain,
  FakeHistoryPollingManager? polling,
  DisplayAccount active = const RegularAccount(mainAccount),
  List<MultisigAccount> multisigs = const [],
  List<Override> extra = const [],
  bool settle = true,
  bool realPolling = false,
  bool phraseSeen = true,
}) => pumpShell(
  tester,
  polling: polling,
  settle: settle,
  realPolling: realPolling,
  overrides: [
    ...shellOverrides(
      accounts: const [mainAccount, savingsAccount, encryptedAccount],
      // Unless asked otherwise, the phrase has been seen: no backup reminder
      // sits over the lists.
      settings: FakeSettingsService(activeAccount: active, multisigs: multisigs)
        ..viewedPhrases.addAll([if (phraseSeen) 0]),
      balances: oneTokenEach,
      encryptedBalances: {0: oneToken},
      chain: chain,
    ),
    ...extra,
  ],
);

/// The rows of a panel, by their transactions' ids, top to bottom.
List<String> _rowsIn(WidgetTester tester, Type panel) => [
  for (final row in tester.widgetList<ActivityRowView>(
    find.descendant(of: find.byType(panel), matching: find.byType(ActivityRowView)),
  ))
    row.id,
];

void main() {
  testOnMac('settled activity is listed under its days, in capitals, newest first', (tester) async {
    // Just after midnight, where something minutes old can be yesterday's. In
    // June, so no time zone changes its clocks on either day.
    final now = DateTime(2026, 6, 10, 0, 3);
    await withClock(Clock.fixed(now), () async {
      final chain = FakeSendChain()
        ..historyPages = [
          [
            _received('today', const Duration(minutes: 2), now: now),
            _sent('yesterday', const Duration(days: 1), now: now),
            _received('older', const Duration(days: 9), now: now),
          ],
        ];
      await _open(tester, chain: chain);

      expect(_rowsIn(tester, ActivityPanel), ['today', 'yesterday', 'older']);
      final headings = [_l10n.activityDateToday, _l10n.activityDateYesterday];
      for (final heading in headings) {
        expect(find.descendant(of: find.byType(ActivityPanel), matching: find.text(heading.toUpperCase())), findsOne);
      }
      expect(
        tester.getTopLeft(find.text('TODAY')).dy,
        lessThan(tester.getTopLeft(find.byType(ActivityRowView).first).dy),
      );
    });
  });

  testOnMac('what is under way is in the In progress panel, in the phone\'s order, and not in Activity', (
    tester,
  ) async {
    final scheduled = ReversibleTransferEvent(
      id: 'scheduled',
      from: 'qzMain',
      to: 'qzBob',
      amount: oneToken,
      timestamp: _now,
      txId: '0xtxid',
      status: ReversibleTransferStatus.SCHEDULED,
      scheduledAt: _now.add(const Duration(hours: 23)),
      blockNumber: 1,
      blockHash: '0xblock',
    );
    final chain = FakeSendChain()
      ..scheduledTransfers = [scheduled]
      ..historyPages = [
        [_received('settled', const Duration(hours: 2))],
      ];
    await _open(tester, chain: chain);
    _container(tester)
        .read(pendingTransactionsProvider.notifier)
        .add(
          PendingTransactionEvent(
            tempId: 'sending',
            from: 'qzMain',
            to: 'qzBob',
            amount: oneToken,
            timestamp: _now,
            fee: null,
          ),
        );
    final proposing = PendingMultisigProposalEvent.create(
      msig: teamMultisig,
      proposerId: 'qzMain',
      recipient: 'qzBob',
      amount: oneToken,
      expiryBlock: 1300000,
      fee: BigInt.one,
      deposit: BigInt.one,
      palletFee: BigInt.one,
    );
    _container(tester).read(pendingMultisigProposalsProvider.notifier).add(proposing);
    await tester.pumpAndSettle();

    expect(_rowsIn(tester, InProgressPanel), [proposing.id, 'sending', 'scheduled']);
    expect(_rowsIn(tester, ActivityPanel), ['settled']);
    expect(
      find.descendant(of: find.byType(InProgressPanel), matching: find.text(_l10n.desktopActivityInProgress)),
      findsOne,
    );
  });

  testOnMac("an approval on its way is in its approver's In progress, Approving…, and not in the multisig's", (
    tester,
  ) async {
    await _open(tester, multisigs: [teamMultisig]);
    final approving = PendingMultisigApprovalEvent.create(
      multisigAddress: teamMultisig.accountId,
      proposalId: 1,
      approverId: 'qzMain',
      recipient: 'qzBob',
      amount: oneToken,
      fee: FakeSendChain.usualFee,
    );
    _container(tester).read(pendingMultisigApprovalsProvider.notifier).add(approving);
    await tester.pumpAndSettle();

    expect(_rowsIn(tester, InProgressPanel), [approving.id]);
    expect(find.descendant(of: find.byType(InProgressPanel), matching: find.text(_l10n.activityTxApproving)), findsOne);

    await _container(
      tester,
    ).read(activeAccountProvider.notifier).setActiveAccount(MultisigDisplayAccount(teamMultisig));
    await tester.pumpAndSettle();

    expect(find.byType(InProgressPanel), findsNothing);
  });

  testOnMac('with nothing under way there is no In progress panel', (tester) async {
    await _open(
      tester,
      chain: FakeSendChain()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ],
    );

    expect(find.byType(InProgressPanel), findsNothing);
    expect(tester.getRect(find.byType(ActivityPanel)).top, tester.getRect(find.byType(BalanceCard)).bottom + Panel.gap);
  });

  testOnMac('a long In progress list stops at about five rows and scrolls', (tester) async {
    final chain = FakeSendChain()
      ..scheduledTransfers = [
        for (var i = 0; i < 12; i++)
          ReversibleTransferEvent(
            id: 'scheduled-$i',
            from: 'qzMain',
            to: 'qzBob',
            amount: oneToken,
            timestamp: _now,
            txId: '0xtxid$i',
            status: ReversibleTransferStatus.SCHEDULED,
            scheduledAt: _now.add(Duration(hours: i + 1)),
            blockNumber: 1,
            blockHash: '0xblock',
          ),
      ];
    await _open(tester, chain: chain);

    expect(tester.getRect(find.byType(InProgressPanel)).height, AccountPane.listCap);
    expect(find.descendant(of: find.byType(InProgressPanel), matching: find.byType(Scrollable)), findsOne);
  });

  testOnMac('rows stand 14 in from their panel\'s edges, their form chosen from the width between', (tester) async {
    await _open(
      tester,
      chain: FakeSendChain()
        ..scheduledTransfers = [_scheduled('scheduled', const Duration(hours: 23))]
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ],
    );

    for (final (panel, id) in [(InProgressPanel, 'scheduled'), (ActivityPanel, 'settled')]) {
      final box = tester.getRect(find.byType(panel));
      final row = find.descendant(
        of: find.byType(panel),
        matching: find.byWidgetPredicate((widget) => widget is ActivityRowView && widget.id == id),
      );
      expect(tester.getRect(row).left - box.left, 14, reason: '$panel');
      expect(box.right - tester.getRect(row).right, 14, reason: '$panel');
      expect(tester.widget<ActivityRowView>(row).form, ActivityRowForm.of(box.width - 28), reason: '$panel');
    }
  });

  testOnMac('In progress and Activity fade the edges of their lists', (tester) async {
    await _open(
      tester,
      chain: FakeSendChain()
        ..scheduledTransfers = [_scheduled('scheduled', const Duration(hours: 23))]
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ],
    );

    // Each list's own fade, the nearest over it: the column has one too.
    for (final panel in [InProgressPanel, ActivityPanel]) {
      expectScrollingFades(tester, find.byType(panel));
    }
  });

  // The bug: with the backup reminder over the lists in the smallest window,
  // the second row of In progress was cut at the panel's edge, as if broken.
  // The column now scrolls instead of squeezing the panel.
  testOnMac(
    'in the smallest window under the backup reminder, In progress shows its rows whole, and the column scrolls',
    (tester) async {
      await _open(
        tester,
        phraseSeen: false,
        chain: FakeSendChain()
          ..scheduledTransfers = [_scheduled('scheduled', const Duration(hours: 23))]
          ..historyPages = [
            [_received('settled', const Duration(hours: 2))],
          ],
      );
      _container(tester)
          .read(pendingTransactionsProvider.notifier)
          .add(
            PendingTransactionEvent(
              tempId: 'sending',
              from: 'qzMain',
              to: 'qzBob',
              amount: oneToken,
              timestamp: _now,
              fee: null,
            ),
          );
      tester.view.physicalSize = const Size(960, 640);
      await tester.pumpAndSettle();
      expect(find.byType(BackupReminder), findsOne);

      final inProgress = find.byType(InProgressPanel);
      final fade = find.descendant(of: inProgress, matching: find.byType(EdgeFade));
      final pending = find.descendant(of: inProgress, matching: find.byKey(const ValueKey('scheduled')));
      expect(tester.getRect(pending).bottom, lessThanOrEqualTo(tester.getRect(inProgress).bottom));
      expect(tester.widget<EdgeFade>(fade).bottom, isFalse);

      final column = find.byKey(AccountPane.columnKey);
      // Below what the column shows, until it scrolls.
      final activity = find.byType(ActivityPanel, skipOffstage: false);
      expect(tester.getRect(activity).bottom, greaterThan(tester.getRect(column).bottom));

      await tester.drag(column, const Offset(0, -600));
      await tester.pumpAndSettle();

      expect(tester.getRect(activity).bottom, lessThanOrEqualTo(tester.getRect(column).bottom));
    },
  );

  testOnMac('with no activity at all it says there are no transactions yet, how to get some, and offers Receive', (
    tester,
  ) async {
    await _open(tester, chain: FakeSendChain());

    Finder inPanel(Finder finder) => find.descendant(of: find.byType(ActivityPanel), matching: finder);
    expect(inPanel(find.text(_l10n.activityEmpty)), findsOne);
    expect(inPanel(find.text(_l10n.desktopActivityEmptyReceive)), findsOne);
    expect(inPanel(find.byKey(ActivityPanel.emptyReceiveKey)), findsOne);
    // As the Figma draws it: 42 tall, as wide as its icon and word.
    expect(tester.getSize(find.byKey(ActivityPanel.emptyReceiveKey)).height, 42);
    final word = find.descendant(of: find.byKey(ActivityPanel.emptyReceiveKey), matching: find.text(_l10n.homeReceive));
    expect(
      tester.getSize(find.byKey(ActivityPanel.emptyReceiveKey)).width,
      20 + 15 + 8 + tester.getSize(word).width + 20,
    );
    expect(
      find.descendant(of: find.byKey(ActivityPanel.emptyReceiveKey), matching: find.text(_l10n.homeReceive)),
      findsOne,
    );
    expect(find.byType(ActivityRowView), findsNothing);
  });

  testOnMac("the empty Activity's Receive opens the Receive sheet for the open account", (tester) async {
    await _open(tester, chain: FakeSendChain());

    await tester.tap(find.byKey(ActivityPanel.emptyReceiveKey));
    await tester.pumpAndSettle();

    expect(_container(tester).read(shellSheetProvider), ShellSheet.receive);
    expect(find.byType(ReceiveSheet), findsOne);
  });

  testOnMac('where the account offers no Receive, the empty Activity has no button, only its two lines', (
    tester,
  ) async {
    await _open(tester, chain: FakeSendChain(), extra: [activeAccountActionsProvider.overrideWithValue(const [])]);

    expect(find.text(_l10n.activityEmpty), findsOne);
    expect(find.text(_l10n.desktopActivityEmptyReceive), findsOne);
    expect(find.byKey(ActivityPanel.emptyReceiveKey), findsNothing);
  });

  testOnMac("behind the empty Activity stands the website's Chladni figure in orange, still and unread", (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await _open(tester, chain: FakeSendChain());

    final field = find.byKey(ActivityPanel.emptyFieldKey);
    final text = find.descendant(of: field, matching: find.byType(Text));
    expect(find.descendant(of: find.byType(ActivityPanel), matching: field), findsOne);

    final drawn = tester.widget<Text>(text).data!;
    final lines = drawn.split('\n');
    expect(drawn, renderChladniDensity(m: 7, n: 4, cols: lines.first.length, rows: lines.length));
    expect(drawn.trim(), isNotEmpty);
    final context = tester.element(field);
    expect(tester.widget<Text>(text).style?.color, context.colorsV3.accentFlare);

    await tester.pump(const Duration(seconds: 5));
    expect(tester.widget<Text>(text).data, drawn);
    // The window around it may move; the figure runs no ticker of its own.
    final tickers = <State>[];
    void visit(Element element) {
      if (element is StatefulElement && element.state is TickerProvider) tickers.add(element.state);
      element.visitChildren(visit);
    }

    visit(tester.element(field));
    expect(tickers, isEmpty);

    expect(
      find.ancestor(of: field, matching: find.byWidgetPredicate((w) => w is ExcludeSemantics && w.excluding)),
      findsWidgets,
    );
    expect(find.bySemanticsLabel(RegExp(r'[#\$&]{3}')), findsNothing);
    semantics.dispose();
  });

  group('loading', () {
    testOnMac('a load that ends within 0.4 s shows no skeleton', (tester) async {
      final chain = FakeSendChain()
        ..holdHistory = Completer<void>()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, settle: false);
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(ActivitySkeleton), findsNothing);

      chain.holdHistory!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(ActivitySkeleton), findsNothing);
      expect(_rowsIn(tester, ActivityPanel), ['settled']);
    });

    testOnMac('a slower load shows the skeleton from 0.4 s, for at least 0.5 s, then the rows', (tester) async {
      final chain = FakeSendChain()
        ..holdHistory = Completer<void>()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, settle: false);
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byType(ActivitySkeleton), findsOne);
      // The rows' shapes start where the rows will, under the header.
      expect(
        tester.getRect(find.byType(ActivitySkeleton)).top,
        moreOrLessEquals(tester.getRect(find.byType(ActivityPanel)).top + Panel.headerHeight + 1, epsilon: 1),
      );

      chain.holdHistory!.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(ActivitySkeleton), findsOne, reason: 'shown 0.15 s, so kept to 0.5 s');

      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.byType(ActivitySkeleton), findsNothing);
      expect(_rowsIn(tester, ActivityPanel), ['settled']);
    });

    testOnMac("a first load's skeleton fills the panel with days of rows, as real activity would", (tester) async {
      final chain = FakeSendChain()..holdHistory = Completer<void>();
      await _open(tester, chain: chain, settle: false);
      await tester.pump(const Duration(milliseconds: 450));

      var rows = 0;
      while (find.byKey(ActivitySkeleton.rowKey(rows)).evaluate().isNotEmpty) {
        rows++;
      }
      expect(rows, greaterThan(1));
      final last = tester.getRect(find.byKey(ActivitySkeleton.rowKey(rows - 1)));
      final panel = tester.getRect(find.byType(ActivityPanel));
      expect(last.bottom, lessThanOrEqualTo(panel.bottom));
      expect(last.bottom, greaterThan(panel.bottom - 1 - last.height), reason: 'within one row of the bottom');
      expect(find.byKey(ActivitySkeleton.headingKey(1)), findsOne, reason: 'more than one day');

      chain.holdHistory!.complete();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    });

    testOnMac('the skeleton breathes, and holds still when the system asks for less motion', (tester) async {
      final chain = FakeSendChain()..holdHistory = Completer<void>();
      await _open(tester, chain: chain, settle: false);
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byType(ActivitySkeleton), findsOne);
      // pumpShell asks for less motion: a bone is the same a moment later.
      Color? bone() =>
          (tester
                      .widget<Container>(
                        find.descendant(of: find.byType(ActivitySkeleton), matching: find.byType(Container)).first,
                      )
                      .decoration
                  as BoxDecoration?)
              ?.color;
      final before = bone();
      await tester.pump(const Duration(milliseconds: 800));
      expect(bone(), before);

      chain.holdHistory!.complete();
      await tester.pumpAndSettle(const Duration(milliseconds: 100));
    });
  });

  testOnMac('scrolling near the end loads the next page, with skeleton rows meanwhile; the last loads no more', (
    tester,
  ) async {
    final chain = FakeSendChain()
      ..historyPages = [
        [for (var i = 0; i < 20; i++) _received('first-$i', Duration(hours: i + 1))],
        [_received('second', const Duration(days: 30))],
      ];
    await _open(tester, chain: chain);
    expect(chain.historyReads, [0]);
    chain.holdHistory = Completer<void>();

    await tester.drag(find.byType(ActivityPanel), const Offset(0, -3000));
    // The list springs back to its end, where the shapes of what is coming
    // show while it loads.
    await tester.pumpAndSettle();
    expect(chain.historyReads, [0, 1]);
    expect(find.byKey(ActivityPanel.loadingMoreKey), findsOne);

    chain.holdHistory!.complete();
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ActivityPanel), const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(_rowsIn(tester, ActivityPanel).last, 'second');
    expect(find.byKey(ActivityPanel.loadingMoreKey), findsNothing);
    expect(chain.historyReads, [0, 1]);
  });

  group('loading more of what is in progress', () {
    List<ReversibleTransferEvent> scheduled(String prefix, int count) => [
      for (var i = 0; i < count; i++)
        ReversibleTransferEvent(
          id: '$prefix-$i',
          from: 'qzBob',
          to: 'qzMain',
          amount: oneToken,
          timestamp: _now,
          txId: '0x$prefix$i',
          status: ReversibleTransferStatus.SCHEDULED,
          scheduledAt: _now.add(Duration(hours: i + 1)),
          blockNumber: 1,
          blockHash: '0xblock',
        ),
    ];

    int inProgress(WidgetTester tester) => _container(tester).read(activityViewProvider).value!.inProgress.length;

    testOnMac('with nothing settled to scroll, the next page of scheduled transfers is fetched on its own', (
      tester,
    ) async {
      final chain = FakeSendChain()..scheduledPages = [scheduled('first', 20), scheduled('second', 1)];

      await _open(tester, chain: chain);

      expect(chain.historyReads, [0, 1]);
      expect(inProgress(tester), 21);
    });

    testOnMac('scrolling In progress near its end fetches the next page', (tester) async {
      final chain = FakeSendChain()
        ..scheduledPages = [scheduled('first', 20), scheduled('second', 1)]
        ..historyPages = [
          [for (var i = 0; i < 20; i++) _received('settled-$i', Duration(hours: i + 1))],
          [_received('older', const Duration(days: 30))],
        ];
      await _open(tester, chain: chain);
      expect(chain.historyReads, [0], reason: 'Activity is full: nothing is fetched until asked');

      await tester.drag(find.byType(InProgressPanel), const Offset(0, -3000));
      await tester.pumpAndSettle();

      expect(chain.historyReads, [0, 1]);
      expect(inProgress(tester), 21);
    });

    testOnMac('a page that fails is not asked for again on its own', (tester) async {
      final chain = FakeSendChain()
        ..scheduledPages = [scheduled('first', 20), scheduled('second', 1)]
        ..failingHistoryPages = {1};

      await _open(tester, chain: chain);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(seconds: 1));
      }

      expect(chain.historyReads, [0, 1]);
      expect(inProgress(tester), 20);
    });
  });

  group("a multisig's past proposals, half of its activity", () {
    final executed = MultisigProposal(
      entityId: 'executed',
      id: 7,
      multisigAddress: teamMultisig.accountId,
      proposer: 'qzMain',
      createdAt: _now.subtract(const Duration(days: 2)),
      updatedAt: _now.subtract(const Duration(days: 1)),
      pallet: '',
      call: '',
      recipient: 'qzBob',
      amount: oneToken,
      expiryBlock: 1284220,
      approvals: const ['qzMain', 'qzOther'],
      deposit: oneToken,
      status: MultisigProposalStatus.executed,
      threshold: teamMultisig.threshold,
      signerCount: teamMultisig.signers.length,
    );

    Future<void> openTeam(WidgetTester tester, FakeSendChain chain, {bool settle = true}) => _open(
      tester,
      chain: chain,
      active: MultisigDisplayAccount(teamMultisig),
      multisigs: [teamMultisig],
      settle: settle,
    );

    testOnMac('until they are read, the activity is loading, not empty', (tester) async {
      final chain = FakeSendChain()
        ..pastProposals = [executed]
        ..holdPastProposals = Completer<void>();
      await openTeam(tester, chain, settle: false);
      for (var i = 0; i < 5; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }

      expect(_container(tester).read(activityViewProvider).isLoading, isTrue);
      expect(find.text(_l10n.activityEmpty), findsNothing);

      chain.holdPastProposals!.complete();
      // The waiting shapes, once shown, stay their least time.
      await tester.pump(ActivityPanel.shownAtLeast);
      await tester.pumpAndSettle();
      expect(_rowsIn(tester, ActivityPanel), ['executed']);
    });

    testOnMac('when they cannot be read, the activity says it could not be loaded, with Try Again', (tester) async {
      await openTeam(tester, FakeSendChain()..pastProposalsError = StateError('indexer down'));

      expect(find.text(_l10n.desktopActivityLoadFailed), findsOne);
      expect(find.text(_l10n.commonTryAgain), findsOne);
      expect(find.text(_l10n.activityEmpty), findsNothing);
    });

    testOnMac('when they can no longer be read, the rows shown stay, with the note that the refresh failed', (
      tester,
    ) async {
      final chain = FakeSendChain()..pastProposals = [executed];
      await openTeam(tester, chain);
      expect(_rowsIn(tester, ActivityPanel), ['executed']);

      chain.pastProposalsError = StateError('indexer down');
      _container(tester).invalidate(multisigPastProposalsProvider(teamMultisig));
      await tester.pumpAndSettle();

      expect(_rowsIn(tester, ActivityPanel), ['executed']);
      expect(find.text(_l10n.desktopActivityRefreshFailed), findsOne);
    });
  });

  group('refreshing', () {
    testOnMac('↻ refreshes: a line runs under the header while it does, and the list stays', (tester) async {
      final polling = FakeHistoryPollingManager()..holdRefresh = Completer<void>();
      await _open(
        tester,
        polling: polling,
        chain: FakeSendChain()
          ..historyPages = [
            [_sent('settled', const Duration(hours: 2))],
          ],
      );

      await tester.tap(find.byKey(ActivityPanel.refreshKey));
      await tester.pump();
      expect(polling.calls, contains('manualRefresh'));
      expect(find.descendant(of: find.byType(ActivityPanel), matching: find.byKey(Panel.busyLineKey)), findsOne);
      expect(_rowsIn(tester, ActivityPanel), ['settled']);

      polling.holdRefresh!.complete();
      await tester.pumpAndSettle();
      expect(find.byKey(Panel.busyLineKey), findsNothing);
    });

    testOnMac('a refresh that fails stops the line all the same', (tester) async {
      final polling = FakeHistoryPollingManager()..refreshError = StateError('offline');
      await _open(tester, polling: polling, chain: FakeSendChain());

      await tester.tap(find.byKey(ActivityPanel.refreshKey));
      await tester.pumpAndSettle();

      expect(_container(tester).read(walletRefreshingProvider), isFalse);
      expect(find.byKey(Panel.busyLineKey), findsNothing);
    });
  });

  // The refreshes here run through the real polling, as the app's do: a
  // refresh asked for reloads an account's history from nothing.
  group('reloading', () {
    Finder busyLine() => find.descendant(of: find.byType(ActivityPanel), matching: find.byKey(Panel.busyLineKey));

    Future<void> refresh(WidgetTester tester) async {
      await tester.tap(find.byKey(ActivityPanel.refreshKey));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }

    testOnMac('a refresh keeps the rows on screen with the line under the header, then shows the new ones', (
      tester,
    ) async {
      final chain = FakeSendChain()
        ..historyPages = [
          [_sent('old', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, realPolling: true);
      chain
        ..holdHistory = Completer<void>()
        ..historyPages = [
          [_received('new', const Duration(minutes: 5)), _sent('old', const Duration(hours: 2))],
        ];

      await refresh(tester);

      expect(find.byType(ActivitySkeleton), findsNothing);
      expect(_rowsIn(tester, ActivityPanel), ['old']);
      expect(busyLine(), findsOne);

      chain.holdHistory!.complete();
      await tester.pumpAndSettle();
      expect(_rowsIn(tester, ActivityPanel), ['new', 'old']);
      expect(busyLine(), findsNothing);
    });

    testOnMac('a refresh leaves In progress where it is: nothing under it moves', (tester) async {
      final scheduled = ReversibleTransferEvent(
        id: 'scheduled',
        from: 'qzMain',
        to: 'qzBob',
        amount: oneToken,
        timestamp: _now,
        txId: '0xtxid',
        status: ReversibleTransferStatus.SCHEDULED,
        scheduledAt: _now.add(const Duration(hours: 23)),
        blockNumber: 1,
        blockHash: '0xblock',
      );
      final chain = FakeSendChain()
        ..scheduledTransfers = [scheduled]
        ..historyPages = [
          [_received('settled', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, realPolling: true);
      final activityTop = tester.getRect(find.byType(ActivityPanel)).top;
      chain.holdHistory = Completer<void>();

      await refresh(tester);

      expect(_rowsIn(tester, InProgressPanel), ['scheduled']);
      expect(tester.getRect(find.byType(ActivityPanel)).top, activityTop);

      chain.holdHistory!.complete();
      await tester.pumpAndSettle();
    });

    testOnMac('an account shows the skeleton on its first load only', (tester) async {
      final chain = FakeSendChain()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, realPolling: true);
      Future<void> show(String account) =>
          tester.tap(find.descendant(of: find.byType(Sidebar), matching: find.text(account)));

      chain.holdHistory = Completer<void>();
      await show('Savings');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      expect(find.byType(ActivitySkeleton), findsOne, reason: "Savings' first load");
      chain.holdHistory!.complete();
      await tester.pumpAndSettle();

      await show('Main');
      await tester.pumpAndSettle();
      chain.holdHistory = Completer<void>();
      await show('Savings');
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(ActivitySkeleton), findsNothing);
      expect(_rowsIn(tester, ActivityPanel), ['settled']);

      chain.holdHistory!.complete();
      await tester.pumpAndSettle();
    });

    testOnMac('a reload not asked for, as after an account is added, keeps the rows too, with the line', (
      tester,
    ) async {
      final chain = FakeSendChain()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, realPolling: true);
      final container = _container(tester);
      final params = activeAccountFilteredParams(container.read(activeAccountProvider).value, TransactionFilter.all)!;
      chain.holdHistory = Completer<void>();

      // What the history does when the accounts change.
      unawaited(container.read(filteredPaginationControllerProviderFamily(params).notifier).loadingRefresh());
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.byType(ActivitySkeleton), findsNothing);
      expect(_rowsIn(tester, ActivityPanel), ['settled']);
      expect(busyLine(), findsOne);

      chain.holdHistory!.complete();
      await tester.pumpAndSettle();
      expect(busyLine(), findsNothing);
    });

    testOnMac('the once-a-minute poll runs no line', (tester) async {
      final chain = FakeSendChain()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, realPolling: true);
      final reads = chain.historyReads.length;
      chain.holdHistory = Completer<void>();

      await tester.pump(GlobalHistoryPollingService.pollInterval);
      await tester.pump();
      expect(chain.historyReads.length, greaterThan(reads), reason: 'the poll is reading');

      expect(busyLine(), findsNothing);
      expect(_rowsIn(tester, ActivityPanel), ['settled']);

      chain.holdHistory!.complete();
      await tester.pumpAndSettle();
    });

    testOnMac('a refresh that fails keeps the rows, with a note and Try Again; once one succeeds the note goes', (
      tester,
    ) async {
      final chain = FakeSendChain()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ];
      await _open(tester, chain: chain, realPolling: true);
      chain.historyError = StateError('indexer down');

      await tester.tap(find.byKey(ActivityPanel.refreshKey));
      await tester.pumpAndSettle();

      expect(_rowsIn(tester, ActivityPanel), ['settled']);
      expect(find.text(_l10n.desktopActivityRefreshFailed), findsOne);
      expect(find.text(_l10n.desktopActivityLoadFailed), findsNothing);

      chain.historyError = null;
      await tester.tap(find.descendant(of: find.byType(ActivityPanel), matching: find.text(_l10n.commonTryAgain)));
      await tester.pumpAndSettle();

      expect(find.text(_l10n.desktopActivityRefreshFailed), findsNothing);
      expect(_rowsIn(tester, ActivityPanel), ['settled']);
    });

    testOnMac('a refresh of no activity that fails keeps saying there is none, with the note and Try Again', (
      tester,
    ) async {
      final chain = FakeSendChain();
      await _open(tester, chain: chain, realPolling: true);
      chain.historyError = StateError('indexer down');

      await tester.tap(find.byKey(ActivityPanel.refreshKey));
      await tester.pumpAndSettle();

      Finder inPanel(String text) => find.descendant(of: find.byType(ActivityPanel), matching: find.text(text));
      expect(inPanel(_l10n.activityEmpty), findsOne);
      expect(inPanel(_l10n.desktopActivityEmptyReceive), findsOne);
      expect(find.byKey(ActivityPanel.emptyReceiveKey), findsOne);
      expect(inPanel(_l10n.desktopActivityRefreshFailed), findsOne);
      expect(inPanel(_l10n.desktopActivityLoadFailed), findsNothing);
      expect(
        tester.getTopLeft(inPanel(_l10n.desktopActivityRefreshFailed)).dy,
        lessThan(tester.getTopLeft(inPanel(_l10n.activityEmpty)).dy),
      );

      chain.historyError = null;
      await tester.tap(inPanel(_l10n.commonTryAgain));
      await tester.pumpAndSettle();

      expect(inPanel(_l10n.desktopActivityRefreshFailed), findsNothing);
      expect(inPanel(_l10n.activityEmpty), findsOne);
    });

    testOnMac('while kept rows show over a reload, no older page is asked for at the list\'s end', (tester) async {
      final chain = FakeSendChain()
        ..historyPages = [
          [for (var i = 0; i < 20; i++) _received('first-$i', Duration(hours: i + 1))],
          [_received('second', const Duration(days: 30))],
        ];
      await _open(tester, chain: chain, realPolling: true);
      expect(chain.historyReads, [0]);
      chain.holdHistory = Completer<void>();

      await refresh(tester);
      await tester.drag(find.byType(ActivityPanel), const Offset(0, -3000));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(chain.historyReads, [0, 0], reason: 'the refresh reads the first page again, and nothing more');

      chain.holdHistory!.complete();
      await tester.pumpAndSettle();
    });
  });

  testOnMac('a failed load says so, with the error, and Try Again refreshes', (tester) async {
    final polling = FakeHistoryPollingManager();
    await _open(tester, polling: polling, chain: FakeSendChain()..historyError = StateError('indexer down'));

    expect(find.text(_l10n.desktopActivityLoadFailed), findsOne);
    expect(find.text('Bad state: indexer down'), findsOne);

    await tester.tap(find.text(_l10n.commonTryAgain));
    await tester.pumpAndSettle();
    expect(polling.calls, contains('manualRefresh'));
  });

  testOnMac('the Encrypted account lists its private history in its words, with no notice, and loads no more', (
    tester,
  ) async {
    final privateReceipt = WormholeTransferEvent(
      id: 'private',
      from: 'qzBob',
      to: 'qzEncrypted',
      amount: oneToken,
      timestamp: _now.subtract(const Duration(hours: 3)),
      fee: BigInt.zero,
      extrinsicHash: '0xprivate',
      blockNumber: 1,
    );
    final chain = FakeSendChain();
    await _open(
      tester,
      chain: chain,
      active: const RegularAccount(encryptedAccount),
      extra: [
        encryptedHistoryProvider.overrideWith((ref, walletIndex) => AsyncValue.data([privateReceipt])),
      ],
    );

    expect(_rowsIn(tester, ActivityPanel), ['private']);
    expect(find.text(_l10n.activityTxPrivateReceived), findsOne);
    expect(find.text(_l10n.activitySenderEncrypted), findsOne);
    expect(find.byType(PrivateActivityNotice), findsNothing);
    expect(chain.historyReads, isEmpty);
  });

  testOnMac('a mining reward is received from "Mining reward"', (tester) async {
    await _open(
      tester,
      chain: FakeSendChain()
        ..historyPages = [
          [
            MinerRewardEvent(
              id: 'reward',
              miner: 'qzMain',
              reward: oneToken,
              timestamp: _now.subtract(const Duration(minutes: 12)),
              blockNumber: 1,
              blockHash: '0xreward',
            ),
          ],
        ],
    );

    expect(
      find.descendant(of: find.byType(ActivityPanel), matching: find.text(_l10n.activitySenderMiningReward)),
      findsOne,
    );
    expect(find.descendant(of: find.byType(ActivityPanel), matching: find.text(_l10n.activityTxFrom)), findsOne);
  });

  testOnMac('clicking a row opens it; switching account closes it', (tester) async {
    await _open(
      tester,
      chain: FakeSendChain()
        ..historyPages = [
          [_sent('settled', const Duration(hours: 2))],
        ],
    );

    await tester.tap(find.byType(ActivityRowView));
    await tester.pumpAndSettle();
    expect(_container(tester).read(openedActivityProvider), isA<OpenedTransaction>());
    expect(tester.widget<ActivityRowView>(find.byType(ActivityRowView)).isSelected, isTrue);

    await tester.tap(find.descendant(of: find.byType(Sidebar), matching: find.text('Savings')));
    await tester.pumpAndSettle();
    expect(_container(tester).read(openedActivityProvider), isNull);
  });
}
