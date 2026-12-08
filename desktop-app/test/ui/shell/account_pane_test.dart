import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/providers/activity_providers.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_inspector.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_panel.dart';
import 'package:quantus_desktop_wallet/ui/activity/activity_row_view.dart';
import 'package:quantus_desktop_wallet/ui/activity/in_progress_panel.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/ui/receive/receive_details.dart';
import 'package:quantus_desktop_wallet/ui/shell/panel_widths.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_desktop_wallet/ui/components/balance_card.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_pane.dart';
import 'package:quantus_desktop_wallet/ui/settings/settings_sheet.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_toolbar.dart';
import 'package:quantus_desktop_wallet/ui/shell/backup_reminder.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_header.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_account_badge.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

import '../../fakes.dart';
import '../components/expect_scrolling_fades.dart';

Finder _inPane(Finder matching) => find.descendant(of: find.byType(AccountPane), matching: matching);

Finder _toolbarButton(String label) =>
    find.descendant(of: find.byType(AccountToolbar), matching: find.widgetWithText(ToolbarAction, label));

List<String> _toolbarLabels(WidgetTester tester) => [
  for (final label in ['Receive', 'Send', 'Propose', 'Swap'])
    if (_toolbarButton(label).evaluate().isNotEmpty) label,
];

Finder _inBalanceCard(Finder matching) => find.descendant(of: find.byType(BalanceCard), matching: matching);

Finder _sheetTitled(String title) => find.descendant(of: find.byType(ShellSheetView), matching: find.text(title));

Future<void> _pumpWithActive(WidgetTester tester, DisplayAccount active, {bool swapAvailable = true}) {
  return pumpShell(
    tester,
    overrides: shellOverrides(
      accounts: const [mainAccount, encryptedAccount, vaultAccount],
      settings: FakeSettingsService(activeAccount: active, multisigs: [teamMultisig]),
      balances: oneTokenEach,
      encryptedBalances: {0: oneToken},
      swapAvailable: swapAvailable,
    ),
  );
}

void main() {
  testOnMac('the balance\'s panel shows the active account\'s balance, and no name above it', (tester) async {
    final balance = oneToken * BigInt.from(5);
    await pumpShell(
      tester,
      overrides: shellOverrides(
        accounts: const [mainAccount],
        settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
        balances: {'qzMain': balance},
      ),
    );

    final container = ProviderScope.containerOf(tester.element(find.byType(AccountPane)));
    final formatted = container.read(numberFormattingServiceProvider).formatBalance(balance);
    expect(find.descendant(of: find.byType(ShellTopBar), matching: find.text('Main')), findsNothing);
    expect(_inPane(find.text('Main')), findsNothing);
    expect(_inBalanceCard(find.text(formatted)), findsOneWidget);
  });

  testOnMac('the balance sits in a card labelled BALANCE: the amount large, the token symbol small after it', (
    tester,
  ) async {
    await _pumpWithActive(tester, const RegularAccount(mainAccount));

    final container = ProviderScope.containerOf(tester.element(find.byType(AccountPane)));
    final amount = _inBalanceCard(find.text(container.read(numberFormattingServiceProvider).formatBalance(oneToken)));
    final symbol = _inBalanceCard(find.text(AppConstants.tokenSymbol));
    expect(_inBalanceCard(find.text('BALANCE')), findsOneWidget);
    expect(_inBalanceCard(find.bySemanticsLabel('Balance')), findsOneWidget);
    expect(tester.getTopLeft(_inBalanceCard(find.text('BALANCE'))).dy, lessThan(tester.getTopLeft(amount).dy));
    expect(tester.getTopLeft(symbol).dx, greaterThan(tester.getTopRight(amount).dx));
    expect(tester.widget<Text>(amount).style!.fontSize, greaterThan(2 * tester.widget<Text>(symbol).style!.fontSize!));
    // The card runs the width of the pane; the shell keeps the gaps around it.
    final card = tester.getRect(find.byType(BalanceCard));
    final pane = tester.getRect(find.byType(AccountPane));
    expect(card.left, pane.left);
    expect(card.right, pane.right);
  });

  testOnMac('the balance as the Figma draws it: BALANCE in 10 spaced 2, the amount in Geist Light 44', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(mainAccount));

    final label = tester.widget<Text>(_inBalanceCard(find.text('BALANCE'))).style!;
    expect(label.fontSize, 10);
    expect(label.letterSpacing, 2);
    final container = ProviderScope.containerOf(tester.element(find.byType(AccountPane)));
    final amount = _inBalanceCard(find.text(container.read(numberFormattingServiceProvider).formatBalance(oneToken)));
    expect(tester.widget<Text>(amount).style!.fontSize, 44);
    expect(tester.widget<Text>(amount).style!.fontWeight, FontWeight.w300);
    final dollars = _inBalanceCard(find.textContaining('≈ '));
    expect(tester.widget<Text>(dollars).style!.color, tester.element(dollars).colorsV3.textMuted2);
  });

  group('the balance in dollars', () {
    /// 1.5 QTC, which is $3.00 at $2.
    final oneAndAHalf = oneToken * BigInt.from(3) ~/ BigInt.two;

    /// 1Click listing QTC at [usdPrice], or not listing it when null.
    FakeSwapService listing({double? usdPrice}) => FakeSwapService()
      ..listedQuantus = usdPrice == null
          ? null
          : SwapToken(
              assetId: listedQtc.assetId,
              symbol: listedQtc.symbol,
              network: listedQtc.network,
              decimals: listedQtc.decimals,
              usdPrice: usdPrice,
              isQuantus: true,
            );

    testOnMac('once QTC has a price, the card shows the balance in dollars under the amount', (tester) async {
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
          balances: {'qzMain': oneAndAHalf},
          swaps: listing(usdPrice: 2),
        ),
      );

      final container = ProviderScope.containerOf(tester.element(find.byType(AccountPane)));
      final amount = _inBalanceCard(
        find.text(container.read(numberFormattingServiceProvider).formatBalance(oneAndAHalf)),
      );
      final fiat = _inBalanceCard(find.text(r'≈ $3.00'));
      expect(fiat, findsOneWidget);
      expect(tester.getTopLeft(fiat).dy, greaterThan(tester.getBottomLeft(amount).dy));
    });

    testOnMac('while QTC has no price, there is no line in dollars', (tester) async {
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
          balances: {'qzMain': oneAndAHalf},
          swaps: listing(),
        ),
      );

      expect(_inBalanceCard(find.textContaining('≈')), findsNothing);
    });

    testOnMac('while the balance loads, and when it failed, there is no line in dollars', (tester) async {
      final arrives = Completer<BigInt>();
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
          balanceOf: (_) => arrives.future,
          swaps: listing(usdPrice: 2),
        ),
        settle: false,
      );
      await tester.pump();
      expect(_inBalanceCard(find.text('Loading...')), findsOneWidget);
      expect(_inBalanceCard(find.textContaining('≈')), findsNothing);

      arrives.completeError(StateError('offline'));
      await tester.pumpAndSettle();
      expect(_inBalanceCard(find.text('Balance unavailable')), findsOneWidget);
      expect(_inBalanceCard(find.textContaining('≈')), findsNothing);
    });

    testOnMac('the Encrypted account\'s card prices its encrypted balance', (tester) async {
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount, encryptedAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(encryptedAccount)),
          balances: {'qzMain': oneToken * BigInt.from(10)},
          encryptedBalances: {0: oneAndAHalf},
          swaps: listing(usdPrice: 2),
        ),
      );

      expect(_inBalanceCard(find.text(r'≈ $3.00')), findsOneWidget);
    });
  });

  testOnMac('while the balance loads the card says so, and it says when the balance is unavailable', (tester) async {
    final arrives = Completer<BigInt>();
    await pumpShell(
      tester,
      overrides: shellOverrides(
        accounts: const [mainAccount],
        settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
        balanceOf: (_) => arrives.future,
      ),
      settle: false,
    );
    await tester.pump();

    expect(_inBalanceCard(find.text('Loading...')), findsOneWidget);
    expect(_inBalanceCard(find.text(AppConstants.tokenSymbol)), findsNothing);

    arrives.completeError(StateError('offline'));
    await tester.pumpAndSettle();

    expect(_inBalanceCard(find.text('Balance unavailable')), findsOneWidget);
    expect(_inBalanceCard(find.text(AppConstants.tokenSymbol)), findsNothing);
  });

  testOnMac('the balance is a panel 18pt under the top bar\'s hairline', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(mainAccount));

    final bar = tester.getRect(find.byType(ShellTopBar));
    final balance = tester.getRect(find.byType(BalanceCard));
    expect(balance.top, bar.bottom + 1 + 18);
    expect(find.descendant(of: find.byType(BalanceCard), matching: find.byType(Panel)), findsOneWidget);
  });

  testOnMac('a local account\'s toolbar offers Receive, Send and Swap', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(mainAccount));

    expect(_toolbarLabels(tester), ['Receive', 'Send', 'Swap']);
  });

  testOnMac('each toolbar action carries the icon the mobile app gives it', (tester) async {
    QuantusIcons iconOf(String label) =>
        tester.widget<QuantusIcon>(find.descendant(of: _toolbarButton(label), matching: find.byType(QuantusIcon))).icon;

    await _pumpWithActive(tester, const RegularAccount(mainAccount));

    expect(iconOf('Receive'), QuantusIcons.actionReceive);
    expect(iconOf('Send'), QuantusIcons.actionSend);
    expect(iconOf('Swap'), QuantusIcons.actionSwap);
  });

  testOnMac('Propose carries the Send icon, as on the mobile app', (tester) async {
    await _pumpWithActive(tester, MultisigDisplayAccount(teamMultisig));

    expect(
      tester
          .widget<QuantusIcon>(find.descendant(of: _toolbarButton('Propose'), matching: find.byType(QuantusIcon)))
          .icon,
      QuantusIcons.actionSend,
    );
  });

  testOnMac('where swaps are not offered the toolbar has no Swap', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(mainAccount), swapAvailable: false);

    expect(_toolbarLabels(tester), ['Receive', 'Send']);
  });

  testOnMac('a multisig\'s toolbar offers Receive and Propose', (tester) async {
    await _pumpWithActive(tester, MultisigDisplayAccount(teamMultisig));

    expect(_toolbarLabels(tester), ['Receive', 'Propose']);
  });

  testOnMac('a Keystone account\'s Swap is shown disabled and opens nothing', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(vaultAccount));

    expect(_toolbarLabels(tester), ['Receive', 'Send', 'Swap']);

    await tester.tap(_toolbarButton('Swap'), warnIfMissed: false);
    await tester.pumpAndSettle();

    expect(find.byType(ShellSheetView), findsNothing);
  });

  for (final (account, label) in <(DisplayAccount, String)>[
    (const RegularAccount(mainAccount), 'Receive'),
    (const RegularAccount(mainAccount), 'Send'),
    (const RegularAccount(mainAccount), 'Swap'),
    (MultisigDisplayAccount(teamMultisig), 'Propose'),
  ]) {
    testOnMac('$label opens a sheet with its title, and Esc closes it', (tester) async {
      await _pumpWithActive(tester, account);

      await tester.tap(_toolbarButton(label));
      await tester.pumpAndSettle();

      expect(_sheetTitled(label), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(ShellSheetView), findsNothing);
    });
  }

  testOnMac('a sheet\'s Close button closes it, and another sheet can open afterwards', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(mainAccount));

    await tester.tap(_toolbarButton('Send'));
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(ShellSheetView), matching: find.byTooltip('Close')));
    await tester.pumpAndSettle();

    expect(find.byType(ShellSheetView), findsNothing);

    await tester.tap(_toolbarButton('Receive'));
    await tester.pumpAndSettle();

    expect(_sheetTitled('Receive'), findsOneWidget);
  });

  // The sidebar's row and its lock already say it is the Encrypted account
  // (the user's call, round 31): the phone's notice is not needed here.
  testOnMac('on the encrypted account the pane shows no private-account notice', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(encryptedAccount));

    expect(_inPane(find.byType(PrivateActivityNotice)), findsNothing);
    expect(_inPane(find.text('Hides the link between your account and the recipient')), findsNothing);
  });

  testOnMac('on a transparent account the pane shows no private-account notice', (tester) async {
    await _pumpWithActive(tester, const RegularAccount(mainAccount));

    expect(_inPane(find.byType(PrivateActivityNotice)), findsNothing);
    expect(_inPane(find.byType(EncryptedRingBadge)), findsNothing);
  });

  testOnMac('with no active account the pane says so and has no toolbar', (tester) async {
    await pumpShell(
      tester,
      overrides: shellOverrides(accounts: const [mainAccount], balances: oneTokenEach),
    );

    expect(_inPane(find.text('No active account')), findsOneWidget);
    expect(find.byType(AccountToolbar), findsNothing);
  });

  group('the lists keep their least width: the sidebar gives way first, then the panel at the right', () {
    final now = DateTime.now();
    const smallest = Size(960, 640);
    late FakeSettingsService settings;

    /// The window at [window], with the sidebar and the panel at the right
    /// both made their widest.
    Future<void> open(
      WidgetTester tester, {
      required Size window,
      DisplayAccount active = const RegularAccount(mainAccount),
      List<MultisigAccount> multisigs = const [],
      required FakeSendChain chain,
    }) async {
      settings = FakeSettingsService(activeAccount: active, multisigs: multisigs)
        ..strings[SidebarWidthNotifier.settingsKey] = '${SidebarWidthNotifier.maximum}'
        ..strings[InspectorWidthNotifier.settingsKey] = '${InspectorWidthNotifier.maximum}';
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount, savingsAccount],
          settings: settings,
          balances: oneTokenEach,
          chain: chain,
        ),
      );
      tester.view.physicalSize = window;
      await tester.pumpAndSettle();
    }

    FakeSendChain history() => FakeSendChain()
      ..scheduledTransfers = [
        ReversibleTransferEvent(
          id: 'scheduled',
          from: 'qzMain',
          to: 'qzBob4hGy7UwE2nXk9VcMp3QsLd6TfRa8ZoJi1Wb5eNt9cPu',
          amount: oneToken,
          timestamp: now,
          txId: '0xtxid',
          status: ReversibleTransferStatus.SCHEDULED,
          scheduledAt: now.add(const Duration(hours: 5)),
          blockNumber: 1,
          blockHash: '0xblock',
        ),
      ]
      ..historyPages = [
        [
          TransferEvent(
            id: 'sent',
            from: 'qzMain',
            to: 'qzBob4hGy7UwE2nXk9VcMp3QsLd6TfRa8ZoJi1Wb5eNt9cPu',
            amount: oneToken * BigInt.from(1250),
            timestamp: now.subtract(const Duration(hours: 2)),
            fee: FakeSendChain.usualFee,
            extrinsicHash: '0xsent',
            blockNumber: 1,
            blockHash: '0xblock',
          ),
        ],
      ];

    Future<void> openSent(WidgetTester tester) async {
      final sent = find.byWidgetPredicate((w) => w is ActivityRowView && w.id == 'sent', skipOffstage: false);
      // The smallest window's list may hold it below what it shows.
      await tester.ensureVisible(sent);
      await tester.pumpAndSettle();
      await tester.tap(sent);
      await tester.pumpAndSettle();
    }

    double widthOf(WidgetTester tester, Type panel) => tester.getSize(find.byType(panel)).width;

    testOnMac('in the smallest window, the sidebar narrows to its least, the panel at the right gives the rest', (
      tester,
    ) async {
      await open(tester, window: smallest, chain: history());

      await openSent(tester);

      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      expect(widthOf(tester, Sidebar), SidebarWidthNotifier.minimum);
      // 960, less the sidebar's 200 and its edge, the 20 at either side of
      // the panels, the 14 between the lists and the panel at the right, and
      // the lists' least.
      expect(widthOf(tester, ActivityInspector), 960 - 200 - sidebarEdge - 2 * 20 - 14 - listsLeast);
      expect(widthOf(tester, ActivityPanel), listsLeast);
    });

    testOnMac('what was made stays: the saved widths are unchanged, and a closed panel gives the sidebar back', (
      tester,
    ) async {
      await open(tester, window: smallest, chain: history());
      await openSent(tester);

      expect(settings.strings[SidebarWidthNotifier.settingsKey], '${SidebarWidthNotifier.maximum}');
      expect(settings.strings[InspectorWidthNotifier.settingsKey], '${InspectorWidthNotifier.maximum}');

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ActivityInspector), findsNothing);
      expect(widthOf(tester, Sidebar), SidebarWidthNotifier.maximum);
    });

    testOnMac('a sheet hangs centred on the panels beside the sidebar as it is shown', (tester) async {
      await open(tester, window: smallest, chain: history());
      await openSent(tester);

      await tester.tap(
        find.descendant(of: find.byType(AccountToolbar), matching: find.widgetWithText(ToolbarAction, 'Receive')),
      );
      await tester.pumpAndSettle();

      final left = tester.getRect(find.byType(Sidebar)).right + sidebarEdge + 20;
      expect(tester.getRect(find.byType(ShellSheetView)).center.dx, moreOrLessEquals((left + 960 - 20) / 2));
    });

    testOnMac('with room, both keep the widths they were made', (tester) async {
      await open(tester, window: const Size(1600, 900), chain: history());

      await openSent(tester);

      expect(widthOf(tester, Sidebar), SidebarWidthNotifier.maximum);
      expect(widthOf(tester, ActivityInspector), InspectorWidthNotifier.maximum);
    });
  });

  group('the receive details, in the balance\'s panel', () {
    // An address of a real one's length: where they fit depends on it.
    const longId = 'qzpyxSr48YN9EQe2ito734iCReTXjnungmNCSY4Yph1YznEda';
    const longMain = Account(walletIndex: 0, index: 0, name: 'Main', accountId: longId);
    final now = DateTime.now();

    FakeSendChain sentOnce() => FakeSendChain()
      ..historyPages = [
        [
          TransferEvent(
            id: 'sent',
            from: longId,
            to: 'qzBob4hGy7UwE2nXk9VcMp3QsLd6TfRa8ZoJi1Wb5eNt9cPu',
            amount: oneToken,
            timestamp: now.subtract(const Duration(hours: 2)),
            fee: FakeSendChain.usualFee,
            extrinsicHash: '0xsent',
            blockNumber: 1,
            blockHash: '0xblock',
          ),
        ],
      ];

    Future<void> open(
      WidgetTester tester, {
      Size window = const Size(1200, 800),
      DisplayAccount active = const RegularAccount(longMain),
      BigInt? balance,
      FakeSendChain? chain,
    }) async {
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [longMain, vaultAccount],
          settings: FakeSettingsService(activeAccount: active, multisigs: [teamMultisig]),
          balances: {...oneTokenEach, longId: balance ?? oneToken, 'qzWard': oneToken},
          chain: chain,
        ),
      );
      tester.view.physicalSize = window;
      await tester.pumpAndSettle();
    }

    final panel = find.descendant(of: find.byType(BalanceCard), matching: find.byType(Panel));
    final details = find.byType(ReceiveDetails);
    final split = find.byKey(BalanceCard.splitKey);
    final amount = find.descendant(of: find.byType(BalanceCard), matching: find.text('1'));

    // Tests draw every glyph a square, so an address is wider here than on
    // screen: the windows are chosen for that. The screenshots show the
    // default window, where they sit beside.
    testOnMac('where two thirds hold the QR code and the whole address, they sit beside the balance, past a hairline', (
      tester,
    ) async {
      await open(tester, window: const Size(1600, 800));
      final needed = ReceiveDetails.widthBeside(tester.element(details), longId);
      expect((tester.getSize(panel).width - 1) * 2 / 3, greaterThanOrEqualTo(needed));

      final box = tester.getRect(panel);
      final line = tester.getRect(split);
      expect(line.width, 1);
      expect(line.top, box.top);
      expect(line.bottom, box.bottom);
      expect(line.left, moreOrLessEquals(box.left + (box.width - 1) / 3, epsilon: 0.5));
      expect(tester.getRect(details).width, moreOrLessEquals((box.width - 1) * 2 / 3, epsilon: 0.5));
      expect(tester.widget<ColoredBox>(split).color, tester.element(split).colorsV3.borderHairline);
      // The QR code at the left of the text.
      final qr = tester.getRect(find.descendant(of: details, matching: find.byType(QuantusQr)));
      expect(qr.right, lessThan(tester.getRect(find.descendant(of: details, matching: find.text(longId))).left));
    });

    testOnMac('where two thirds cannot hold the QR code and the whole address, they go under the balance', (
      tester,
    ) async {
      await open(tester);
      final needed = ReceiveDetails.widthBeside(tester.element(details), longId);
      expect((tester.getSize(panel).width - 1) * 2 / 3, lessThan(needed));
      expect(tester.getSize(panel).width, greaterThanOrEqualTo(needed));

      final box = tester.getRect(panel);
      final line = tester.getRect(split);
      expect(line.height, 1);
      expect(line.left, box.left);
      expect(line.right, box.right);
      expect(line.top, greaterThan(tester.getRect(amount).bottom));
      expect(tester.getRect(details).top, greaterThanOrEqualTo(line.bottom));
      expect(tester.getRect(details).width, box.width);
      final qr = tester.getRect(find.descendant(of: details, matching: find.byType(QuantusQr)));
      expect(qr.right, lessThan(tester.getRect(find.descendant(of: details, matching: find.text(longId))).left));
    });

    testOnMac('narrower than the QR code and the whole address, the QR code goes above, and the address wraps whole', (
      tester,
    ) async {
      await open(tester, window: const Size(960, 640), chain: sentOnce());
      final sent = find.byWidgetPredicate((w) => w is ActivityRowView && w.id == 'sent', skipOffstage: false);
      await tester.ensureVisible(sent);
      await tester.pumpAndSettle();
      await tester.tap(sent);
      await tester.pumpAndSettle();
      expect(find.byType(ActivityInspector), findsOne);

      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      final qr = tester.getRect(find.descendant(of: details, matching: find.byType(QuantusQr)));
      final address = find.descendant(of: details, matching: find.text(longId));
      expect(qr.bottom, lessThan(tester.getRect(address).top));
      final text = tester.widget<Text>(address);
      expect(text.overflow, isNot(TextOverflow.ellipsis));
      expect(text.maxLines, isNull);
      final style = DefaultTextStyle.of(tester.element(address)).style.merge(text.style);
      expect(tester.getSize(address).height, greaterThan(style.fontSize! * style.height! * 1.5), reason: 'it wraps');
    });

    testOnMac('an entrusted account, which offers no Receive, has its balance alone, full width', (tester) async {
      await open(
        tester,
        active: const EntrustedDisplayAccount(
          EntrustedAccount(parentAccountId: longId, index: 0, name: 'Ward', accountId: 'qzWard'),
        ),
      );

      expect(find.byType(BalanceCard), findsOne);
      expect(details, findsNothing);
      expect(split, findsNothing);
    });

    for (final (kind, active, address) in <(String, DisplayAccount, String)>[
      ('a multisig', MultisigDisplayAccount(teamMultisig), 'qzTeam'),
      ('a Keystone account', const RegularAccount(vaultAccount), 'qzVault'),
    ]) {
      testOnMac('$kind shows its receive details as any account does', (tester) async {
        await open(tester, active: active);

        expect(find.descendant(of: details, matching: find.text(address)), findsOne);
        expect(
          tester.widget<QuantusQr>(find.descendant(of: details, matching: find.byType(QuantusQr))).accountId,
          address,
        );
      });
    }

    testOnMac('a big balance shrinks to fit its third, whole', (tester) async {
      await open(
        tester,
        window: const Size(1600, 800),
        balance: oneToken * BigInt.from(12345678) + oneToken ~/ BigInt.from(8),
      );

      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      final figure = find.descendant(of: find.byType(BalanceCard), matching: find.textContaining('12,345,678'));
      expect(tester.widget<Text>(figure).overflow, isNot(TextOverflow.ellipsis));
      expect(tester.getRect(figure).right, lessThanOrEqualTo(tester.getRect(split).left));
      expect(
        tester.getRect(figure).height,
        lessThan(tester.element(figure).themeTextV3.displayBalance.fontSize!),
        reason: 'drawn smaller than its size, to fit',
      );
    });

    testOnMac('with the balances hidden the details still show: an address is not an amount', (tester) async {
      await open(tester);

      await tester.tap(find.byKey(BalanceCard.hideBalancesKey));
      await tester.pumpAndSettle();

      expect(find.descendant(of: details, matching: find.text(longId)), findsOne);
      expect(find.descendant(of: details, matching: find.byType(QuantusQr)), findsOne);
    });
  });

  group('the column scrolls rather than squeeze its panels', () {
    final now = DateTime.now();
    final column = find.byKey(AccountPane.columnKey);

    ScrollPosition position(WidgetTester tester) =>
        tester.state<ScrollableState>(find.descendant(of: column, matching: find.byType(Scrollable)).first).position;

    FakeSendChain history({int settled = 1, int scheduled = 1}) => FakeSendChain()
      ..scheduledTransfers = [
        for (var i = 0; i < scheduled; i++)
          ReversibleTransferEvent(
            id: 'scheduled-$i',
            from: 'qzMain',
            to: 'qzBob',
            amount: oneToken,
            timestamp: now,
            txId: '0xtxid$i',
            status: ReversibleTransferStatus.SCHEDULED,
            scheduledAt: now.add(Duration(hours: i + 1)),
            blockNumber: 1,
            blockHash: '0xblock',
          ),
      ]
      ..historyPages = [
        [
          for (var i = 0; i < settled; i++)
            TransferEvent(
              id: 'sent-$i',
              from: 'qzMain',
              to: 'qzBob',
              amount: oneToken,
              timestamp: now.subtract(Duration(hours: i + 1)),
              fee: FakeSendChain.usualFee,
              extrinsicHash: '0xsent$i',
              blockNumber: 1,
              blockHash: '0xblock',
            ),
        ],
      ];

    Future<void> open(WidgetTester tester, {required Size window, required FakeSendChain chain}) async {
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
          balances: oneTokenEach,
          chain: chain,
        ),
      );
      tester.view.physicalSize = window;
      await tester.pumpAndSettle();
    }

    testOnMac('in the smallest window, under the backup reminder and In progress, Activity keeps about five rows', (
      tester,
    ) async {
      await open(tester, window: const Size(960, 640), chain: history());
      expect(find.byType(BackupReminder), findsOne);
      expect(find.byType(InProgressPanel), findsOne);

      expect(tester.takeException(), isNull, reason: 'nothing overflows');
      // Below what the column shows, until it scrolls.
      final activity = find.byType(ActivityPanel, skipOffstage: false);
      expect(tester.getSize(activity).height, greaterThanOrEqualTo(AccountPane.activityLeast));
      expect(position(tester).maxScrollExtent, greaterThan(0));

      position(tester).jumpTo(position(tester).maxScrollExtent);
      await tester.pumpAndSettle();
      expect(tester.getRect(activity).bottom, lessThanOrEqualTo(tester.getRect(column).bottom));
    });

    testOnMac('with room, Activity reaches down to the window\'s foot, and nothing scrolls', (tester) async {
      await open(tester, window: const Size(1200, 800), chain: history(scheduled: 0));

      expect(position(tester).maxScrollExtent, 0);
      expect(tester.getRect(find.byType(ActivityPanel)).bottom, tester.getRect(column).bottom);
    });

    testOnMac('↓ into a row below what the column shows scrolls the column to it', (tester) async {
      await open(tester, window: const Size(960, 640), chain: history(settled: 10));
      final first = find.byWidgetPredicate((w) => w is ActivityRowView && w.id == 'scheduled-0', skipOffstage: false);
      await tester.ensureVisible(first);
      await tester.pumpAndSettle();
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(ProviderScope.containerOf(tester.element(column)).read(openedActivityViewProvider)?.id, 'scheduled-0');

      for (var i = 0; i < 10; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pumpAndSettle();
      }

      final last = find.byWidgetPredicate((w) => w is ActivityRowView && w.id == 'sent-9', skipOffstage: false);
      expect(position(tester).pixels, greaterThan(0));
      expect(tester.getRect(last).bottom, lessThanOrEqualTo(tester.getRect(column).bottom));
    });

    testOnMac('the column fades its edges where there is more to scroll to', (tester) async {
      await open(tester, window: const Size(960, 640), chain: history());

      expect(find.ancestor(of: column, matching: find.byType(ScrollEdgeFade)), findsOne);
      expectScrollingFades(tester, find.byType(AccountPane));
    });
  });

  group('the backup reminder', () {
    testOnMac('shows under the balance while the active wallet\'s phrase has not been seen', (tester) async {
      await _pumpWithActive(tester, const RegularAccount(mainAccount));

      final reminder = _inPane(find.byType(BackupReminder));
      expect(reminder, findsOneWidget);
      expect(_inPane(find.text('Back up your recovery phrase')), findsOneWidget);
      expect(tester.getRect(reminder).top, greaterThan(tester.getRect(find.byType(BalanceCard)).bottom));
    });

    testOnMac('is not there once the wallet\'s phrase has been seen', (tester) async {
      final device = FakeWalletDevice()..store([mainAccount]);
      device.storage.viewedPhrases.add(0);
      await pumpShell(tester, overrides: device.overrides);
      expect(find.byType(BalanceCard), findsOneWidget);

      expect(find.byType(BackupReminder), findsNothing);
      expect(find.text('Back up your recovery phrase'), findsNothing);
    });

    testOnMac('opens Settings on the wallet\'s recovery phrase caution', (tester) async {
      await _pumpWithActive(tester, const RegularAccount(mainAccount));

      await tester.tap(find.byKey(BackupReminder.backUpKey));
      await tester.pumpAndSettle();

      expect(_sheetTitled('Recovery Phrase'), findsOneWidget);
      expect(
        find.descendant(of: find.byType(ShellSheetView), matching: find.byKey(SettingsSheet.continueKey)),
        findsOneWidget,
      );
    });
  });
}
