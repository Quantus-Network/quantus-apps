import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/services/share_service.dart';
import 'package:quantus_desktop_wallet/ui/components/account_label.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_address_checkphrase.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_checkbox.dart';
import 'package:quantus_desktop_wallet/ui/components/segmented_control.dart';
import 'package:quantus_desktop_wallet/ui/components/send_strip.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/summary_row.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/send/send_form_parts.dart';
import 'package:quantus_desktop_wallet/ui/send/send_sheet.dart';
import 'package:quantus_desktop_wallet/ui/send/send_summary.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_toolbar.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/fiat_currency.dart';
import 'package:wallet_core/providers/app_lifecycle_state_provider.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/pending_transactions_provider.dart';
import 'package:wallet_core/send/send_fee_notifier.dart';
import 'package:wallet_core/services/user_approval.dart';
import 'package:wallet_core/utils/account_actions.dart';

import '../../fakes.dart';
import '../components/expect_scrolling_fades.dart';
import '../components/expect_sheet_frame.dart';
import 'expect_send_checkphrase_info.dart';

/// The account a send's summary names after "From": its label, on the same
/// line as that word and ending on the edge the figures end on.
Finder _expectFromAccount(WidgetTester tester, String name, {required String figure}) {
  final label = find.descendant(of: find.byType(SendSummary), matching: find.byType(AccountLabel));
  expect(label, findsOneWidget);
  expect(find.descendant(of: label, matching: find.text(name)), findsOneWidget);
  expect(tester.getCenter(label).dy, moreOrLessEquals(tester.getCenter(_inSheet(find.text('From'))).dy, epsilon: 1));
  expect(tester.getRect(label).right, tester.getRect(_inSheet(find.text(figure))).right);
  return label;
}

/// [tokens] in the chain's smallest unit; ten-thousandths of a token are exact.
BigInt _qtc(num tokens) => BigInt.from((tokens * 10000).round()) * oneToken ~/ BigInt.from(10000);

Finder _inSheet(Finder matching) => find.descendant(of: find.byType(ShellSheetView), matching: matching);

Finder _toolbarSend() =>
    find.descendant(of: find.byType(AccountToolbar), matching: find.widgetWithText(ToolbarAction, 'Send'));

Finder _editable(Key field) => find.descendant(of: find.byKey(field), matching: find.byType(EditableText));

String _typed(WidgetTester tester, Key field) => tester.widget<EditableText>(_editable(field)).controller.text;

SheetButton _button(WidgetTester tester, Key key) => tester.widget<SheetButton>(find.byKey(key));

bool _canPress(WidgetTester tester, Key key) {
  final button = _button(tester, key);
  return !button.isDisabled && !button.isLoading;
}

/// That [address] stands in the sheet with its checkphrase right under it.
void _expectAddressOverCheckphrase(WidgetTester tester, String address, {Finder? within}) {
  Finder inside(Finder matching) =>
      within == null ? _inSheet(matching) : find.descendant(of: within, matching: matching);
  final addressRect = tester.getRect(inside(find.text(address)));
  final phraseRect = tester.getRect(inside(find.text('Phrase-$address')));
  expect(phraseRect.top, greaterThanOrEqualTo(addressRect.bottom));
  expect(phraseRect.top - addressRect.bottom, lessThan(8));
  expect(phraseRect.left, addressRect.left);
}

/// That [address] stands in the sheet whole, then a CHECKPHRASE label, then
/// its checkphrase, all from the same edge.
void _expectAddressThenCheckphrase(WidgetTester tester, String address) {
  final addressRect = tester.getRect(_inSheet(find.text(address)));
  final label = tester.getRect(_inSheet(find.text('CHECKPHRASE')));
  final phrase = tester.getRect(_inSheet(find.text('Phrase-$address')));
  expect(label.top, greaterThan(addressRect.bottom));
  expect(phrase.top, greaterThan(label.bottom));
  expect(label.left, addressRect.left);
  expect(phrase.left, addressRect.left);
}

/// 1Click listing QTC at [usdPrice] dollars, or not listing it when null.
FakeSwapService _listing(double? usdPrice) =>
    FakeSwapService()..listedQuantus = usdPrice == null ? null : _qtcAt(usdPrice);

SwapToken _qtcAt(double usdPrice) => SwapToken(
  assetId: listedQtc.assetId,
  symbol: listedQtc.symbol,
  network: listedQtc.network,
  decimals: listedQtc.decimals,
  usdPrice: usdPrice,
  isQuantus: true,
);

ProviderContainer _container(WidgetTester tester) => ProviderScope.containerOf(tester.element(find.byType(SendSheet)));

/// 1Click lists QTC at [usdPrice] from now on, and the app reads it as it
/// comes back to the foreground.
Future<void> _reprice(WidgetTester tester, FakeSwapService swaps, double usdPrice) async {
  swaps.listedQuantus = _qtcAt(usdPrice);
  final lifecycle = _container(tester).read(appLifecycleStateProvider.notifier);
  lifecycle.state = AppLifecycleState.hidden;
  await tester.pump();
  lifecycle.state = AppLifecycleState.resumed;
  await tester.pump();
  await tester.pump();
}

/// The URLs handed to the browser.
final _opened = <Uri>[];

/// What was handed to the system's share picker, and from where.
final _shared = <(String, Rect?)>[];

/// Opens the wallet on [active], holding [balance] tokens, and presses Send
/// in the toolbar. Checkphrases come from [checkphraseOf] when it is given;
/// 1Click is [swaps], which lists QTC at two dollars unless given.
Future<FakeSendChain> _openSend(
  WidgetTester tester, {
  FakeSendChain? chain,
  FakeUserApproval? approval,
  num balance = 1250,
  Future<BigInt> Function(String accountId)? balanceOf,
  Size? window,
  Future<String?> Function(String address)? checkphraseOf,
  FakeSwapService? swaps,
  List<Account> extra = const [],
}) async {
  _opened.clear();
  _shared.clear();
  chain ??= FakeSendChain();
  await pumpShell(
    tester,
    overrides: [
      ...shellOverrides(
        accounts: [mainAccount, savingsAccount, encryptedAccount, ...extra],
        settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
        balances: {'qzMain': _qtc(balance), 'qzSavings': oneToken},
        balanceOf: balanceOf,
        encryptedBalances: {0: oneToken},
        approval: approval,
        chain: chain,
        // Two dollars a QTC, unless the test lists it otherwise.
        swaps: swaps ?? _listing(2),
      ),
      openExternalUrlProvider.overrideWithValue((url) async => _opened.add(url)),
      shareTextProvider.overrideWithValue((text, {origin}) async => _shared.add((text, origin))),
    ],
  );
  if (checkphraseOf != null) useFakeCheckphrases(checkphraseOf);
  if (window != null) {
    tester.view.physicalSize = window;
    await tester.pumpAndSettle();
  }
  await tester.tap(_toolbarSend());
  await tester.pumpAndSettle();
  return chain;
}

/// Four addresses of a real one's length, as the form lists them.
final _fourRecents = [
  for (final letter in ['A', 'B', 'C', 'D']) 'qz${letter * 44}',
];

/// The smallest window the app's runners allow.
const _smallestWindow = Size(960, 640);

/// A window tall enough for four rows of addresses paid before, each over
/// two lines, under the sheet's header and over its buttons.
const _roomyWindow = Size(1200, 1100);

ScrollableState _recentsScroll(WidgetTester tester) => tester.state<ScrollableState>(
  find.descendant(of: find.byKey(SendSheet.recentsKey), matching: find.byType(Scrollable)),
);

Future<void> _type(WidgetTester tester, Key field, String text) async {
  await tester.enterText(_editable(field), text);
  await tester.pump();
}

/// Past the pause a typed amount waits before its fee is asked for, and the
/// answer.
Future<void> _pastFeePause(WidgetTester tester) async {
  await tester.pump(SendFeeNotifier.debounce);
  await tester.pump();
}

/// Fills the form with a payment of [amount] to [recipient] and waits for
/// its fee.
Future<void> _fill(WidgetTester tester, {String recipient = 'qzPayee', String amount = '250'}) async {
  await _type(tester, SendSheet.addressFieldKey, recipient);
  await _type(tester, SendSheet.amountFieldKey, amount);
  await _pastFeePause(tester);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _toReview(WidgetTester tester, {String recipient = 'qzPayee', String amount = '250'}) async {
  await _fill(tester, recipient: recipient, amount: amount);
  await _tap(tester, SendSheet.reviewKey);
}

/// The QTC | fiat switch of the amount.
SegmentedControl<bool> _unit(WidgetTester tester) =>
    tester.widget<SegmentedControl<bool>>(find.byKey(SendSheet.unitKey));

/// Chooses [unit] on the amount's switch.
Future<void> _chooseUnit(WidgetTester tester, String unit) async {
  await tester.tap(find.descendant(of: find.byKey(SendSheet.unitKey), matching: find.text(unit)));
  await tester.pumpAndSettle();
}

/// The line under the amount field: what the amount is worth in the other unit.
String _worth(WidgetTester tester) => tester.widget<Text>(find.byKey(SendSheet.worthKey)).data!;

Finder _amountBox() => find.byKey(SendSheet.amountFieldKey);

/// The amount field takes typing and the keyboard.
bool _amountEditable(WidgetTester tester) {
  final editable = tester.widget<EditableText>(_editable(SendSheet.amountFieldKey));
  return !editable.readOnly && editable.focusNode.canRequestFocus;
}

/// The strip's buttons: the three shares, then MAX.
final _stripKeys = [SendSheet.percentKey(25), SendSheet.percentKey(50), SendSheet.percentKey(75), SendSheet.maxKey];

ScrollableState _formScroll(WidgetTester tester) => tester.state<ScrollableState>(
  find.descendant(of: find.byKey(SendSheet.formScrollKey), matching: find.byType(Scrollable)).first,
);

/// Answers the app's reads of the clipboard with [text].
void _putOnClipboard(WidgetTester tester, String text) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') return {'text': text};
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

/// Holds the app's reads of the clipboard until the returned completer is
/// given the text they answer with.
Completer<String> _holdClipboard(WidgetTester tester) {
  final held = Completer<String>();
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') return {'text': await held.future};
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
  return held;
}

void main() {
  group('availability', () {
    Future<void> pumpOn(WidgetTester tester, Account active) => pumpShell(
      tester,
      overrides: shellOverrides(
        accounts: const [mainAccount, encryptedAccount, vaultAccount],
        settings: FakeSettingsService(activeAccount: RegularAccount(active)),
        balances: oneTokenEach,
        encryptedBalances: {0: oneToken},
      ),
    );

    AccountAction sendAction(WidgetTester tester) => ProviderScope.containerOf(
      tester.element(find.byType(DesktopShell)),
    ).read(activeAccountActionsProvider).singleWhere((action) => action.kind == AccountActionKind.send);

    testOnMac('Send can be used on a transparent account', (tester) async {
      await pumpOn(tester, mainAccount);

      expect(sendAction(tester).isEnabled, isTrue);
      expect(tester.widget<ToolbarAction>(_toolbarSend()).onPressed, isNotNull);
    });

    testOnMac('Send can be used on the Encrypted account, in the toolbar and the Account menu alike', (tester) async {
      await pumpOn(tester, encryptedAccount);

      expect(sendAction(tester).isEnabled, isTrue);
      expect(tester.widget<ToolbarAction>(_toolbarSend()).onPressed, isNotNull);
    });

    testOnMac('Send can be used on an account that signs on a cold wallet', (tester) async {
      await pumpOn(tester, vaultAccount);

      expect(sendAction(tester).isEnabled, isTrue);
      expect(tester.widget<ToolbarAction>(_toolbarSend()).onPressed, isNotNull);
    });
  });

  group('the form', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _openSend(tester);

      expectSheetFrame(tester);
    });
    testOnMac('the recents fade their edges', (tester) async {
      await _openSend(tester, chain: FakeSendChain()..recents = _fourRecents);

      expectScrollingFades(tester, find.byKey(SendSheet.recentsKey));
    });

    testOnMac('opens titled Send for the account, the address field ready for typing, Review unavailable', (
      tester,
    ) async {
      await _openSend(tester);

      expect(_inSheet(find.text('Send')), findsOneWidget);
      expect(_inSheet(find.text('Main')), findsOneWidget);
      expect(tester.widget<EditableText>(_editable(SendSheet.addressFieldKey)).focusNode.hasFocus, isTrue);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
      expect(_inSheet(find.text('RECENTS')), findsNothing);
      // What only a private send has.
      expect(find.byKey(SendSheet.privateNoticeKey), findsNothing);
      expect(_inSheet(find.text('Pending')), findsNothing);
      expect(_inSheet(find.text('NETWORK FEE')), findsOneWidget);
    });

    testOnMac('lists every address paid before, newest first, never its own, each whole over its checkphrase', (
      tester,
    ) async {
      const long = 'qzpK3wXs9DfL2mVb7NcQ8rTy4HgJ6aZe1UoBi5WnRk7tYe';
      final chain = FakeSendChain()..recents = [long, 'qzMain', 'qzBo', 'qzCy', 'qzDee', 'qzEve'];

      await _openSend(tester, chain: chain, window: _roomyWindow);

      expect(_inSheet(find.text('RECENTS (5)')), findsOneWidget);
      for (final address in [long, 'qzBo', 'qzCy', 'qzDee']) {
        _expectAddressOverCheckphrase(tester, address, within: find.byKey(SendSheet.recentKey(address)));
      }
      expect(find.byKey(SendSheet.recentKey('qzMain')), findsNothing);

      // The fifth is under the fourth, out of view until the list is scrolled.
      _recentsScroll(tester).position.jumpTo(_recentsScroll(tester).position.maxScrollExtent);
      await tester.pumpAndSettle();
      _expectAddressOverCheckphrase(tester, 'qzEve', within: find.byKey(SendSheet.recentKey('qzEve')));
      expect(
        tester.getTopLeft(find.byKey(SendSheet.recentKey('qzEve'))).dy,
        greaterThan(tester.getTopLeft(find.byKey(SendSheet.recentKey('qzDee'))).dy),
      );
    });

    testOnMac('in a window with room, more than four addresses paid before: four rows show and the rest scroll in', (
      tester,
    ) async {
      final six = [..._fourRecents, 'qz${'E' * 44}', 'qz${'F' * 44}'];
      await _openSend(tester, chain: FakeSendChain()..recents = six, window: _roomyWindow);

      final row = tester.getRect(find.byKey(SendSheet.recentKey(six.first))).height;
      expect(tester.getRect(find.byKey(SendSheet.recentsKey)).height, moreOrLessEquals(4 * row, epsilon: 0.5));
      expect(find.byKey(SendSheet.recentKey(six.last)).hitTestable(), findsNothing);

      final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(tester.getCenter(find.byKey(SendSheet.recentsKey)));
      await tester.sendEventToBinding(wheel.scroll(Offset(0, _recentsScroll(tester).position.maxScrollExtent)));
      await tester.pumpAndSettle();
      await _tap(tester, SendSheet.recentKey(six.last));

      expect(_typed(tester, SendSheet.addressFieldKey), six.last);
    });

    testOnMac('with more than four addresses paid before, the heading says how many there are', (tester) async {
      final seven = [
        ..._fourRecents,
        for (final letter in ['E', 'F', 'G']) 'qz${letter * 44}',
      ];
      await _openSend(tester, chain: FakeSendChain()..recents = seven);

      expect(_inSheet(find.text('RECENTS (7)')), findsOneWidget);
    });

    testOnMac('with four addresses paid before or fewer, the heading has no count', (tester) async {
      await _openSend(tester, chain: FakeSendChain()..recents = _fourRecents);

      expect(_inSheet(find.text('RECENTS')), findsOneWidget);
      expect(_inSheet(find.textContaining('RECENTS (')), findsNothing);
    });

    testOnMac('each address paid before is as tall as its own checkphrase needs, however the phrases wrap', (
      tester,
    ) async {
      // Addresses all of one length, the first with a short phrase and the
      // rest with one that wraps onto more lines.
      final six = [..._fourRecents, 'qz${'E' * 44}', 'qz${'F' * 44}'];
      final longPhrase = List.filled(6, 'Renaissance-Sophisticated-Irreplaceable').join('-');
      String phraseOf(String address) => address == six.first ? 'Able-Ace-Act-Add-Age' : longPhrase;
      await _openSend(
        tester,
        chain: FakeSendChain()..recents = six,
        checkphraseOf: (address) async => phraseOf(address),
      );

      Future<void> expectFits(String address) async {
        final row = find.byKey(SendSheet.recentKey(address));
        await tester.ensureVisible(row);
        await tester.pumpAndSettle();
        final phrase = find.descendant(of: row, matching: find.text(phraseOf(address)));
        expect(tester.getRect(phrase).bottom, lessThanOrEqualTo(tester.getRect(row).bottom), reason: address);
      }

      expect(
        tester.getRect(find.byKey(SendSheet.recentKey(six[1]))).height,
        greaterThan(tester.getRect(find.byKey(SendSheet.recentKey(six.first))).height),
      );
      for (final address in six) {
        await expectFits(address);
      }
    });

    testOnMac('a screen reader hears each address paid before once, as the button that picks it', (tester) async {
      final semantics = tester.ensureSemantics();
      final five = [..._fourRecents, 'qz${'E' * 44}'];
      await _openSend(tester, chain: FakeSendChain()..recents = five, window: _roomyWindow);

      for (final address in _fourRecents) {
        expect(find.bySemanticsLabel(address), findsOneWidget, reason: address);
      }
      semantics.dispose();
    });

    testOnMac('Tab from the address goes through the rows in view, never through hidden ones', (tester) async {
      final five = [..._fourRecents, 'qz${'E' * 44}'];
      await _openSend(tester, chain: FakeSendChain()..recents = five);
      await tester.tap(_editable(SendSheet.addressFieldKey));
      await tester.pump();

      for (final address in _fourRecents) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        final focused = FocusManager.instance.primaryFocus?.context;
        expect(
          find.descendant(
            of: find.byKey(SendSheet.recentKey(address)),
            matching: find.byElementPredicate((element) => element == focused),
          ),
          findsOneWidget,
          reason: 'Tab should reach $address in the list',
        );
      }
    });

    testOnMac('of a hundred addresses paid before, only the rows in view are built', (tester) async {
      final hundred = [for (var i = 0; i < 100; i++) 'qz${i.toString().padLeft(44, '0')}'];
      await _openSend(tester, chain: FakeSendChain()..recents = hundred);

      // Every row built, those kept just out of view included.
      final built = find.descendant(
        of: find.byKey(SendSheet.recentsKey),
        matching: find.byType(SendRecentRow, skipOffstage: false),
        skipOffstage: false,
      );
      expect(built.evaluate().length, lessThan(20));
      expect(find.byKey(SendSheet.recentKey(hundred.first)).hitTestable(), findsOneWidget);
    });

    testOnMac('the addresses paid before stand in a frame, their heading at its top', (tester) async {
      await _openSend(tester, chain: FakeSendChain()..recents = ['qzAda', 'qzBo']);

      final frame = tester.getRect(find.byKey(SendSheet.recentsFrameKey));
      final heading = tester.getRect(_inSheet(find.text('RECENTS')));
      expect(frame.contains(heading.center), isTrue);
      for (final address in ['qzAda', 'qzBo']) {
        final row = tester.getRect(find.byKey(SendSheet.recentKey(address)));
        expect(row.top, greaterThan(heading.bottom));
        expect(frame.contains(row.center), isTrue);
      }
      final border = tester.widget<DecoratedBox>(find.byKey(SendSheet.recentsFrameKey)).decoration as BoxDecoration;
      expect(border.border, isNotNull);
    });

    testOnMac('each address paid before has its checkphrase\'s first letter in a ringed circle before it', (
      tester,
    ) async {
      await _openSend(
        tester,
        chain: FakeSendChain()..recents = ['qzAda', 'qzBo'],
        checkphraseOf: (address) async => address == 'qzAda' ? 'amber-lake' : 'Birch-Cove',
      );

      for (final (address, initial) in [('qzAda', 'A'), ('qzBo', 'B')]) {
        final row = find.byKey(SendSheet.recentKey(address));
        final mark = find.descendant(of: row, matching: find.byKey(SendRecentRow.initialKey));
        expect(find.descendant(of: mark, matching: find.text(initial)), findsOneWidget);
        final circle = tester.getRect(mark);
        expect(circle.size, const Size.square(SendRecentRow.initialSize));
        expect(circle.right, lessThan(tester.getRect(find.descendant(of: row, matching: find.text(address))).left));
        final ring = tester.widget<DecoratedBox>(mark).decoration as BoxDecoration;
        expect(ring.shape, BoxShape.circle);
        expect(ring.border, isNotNull);
      }
    });

    testOnMac('an address of the wallet\'s own accounts paid before shows the account\'s name at its row\'s end', (
      tester,
    ) async {
      await _openSend(tester, chain: FakeSendChain()..recents = ['qzSavings', 'qzAda']);

      final own = find.byKey(SendSheet.recentKey('qzSavings'));
      final name = find.descendant(of: own, matching: find.text('Savings'));
      expect(name, findsOneWidget);
      expect(
        tester.getRect(name).left,
        greaterThan(tester.getRect(find.descendant(of: own, matching: find.text('qzSavings'))).right),
      );
      final stranger = find.byKey(SendSheet.recentKey('qzAda'));
      expect(find.descendant(of: stranger, matching: find.text('Main')), findsNothing);
      expect(find.descendant(of: stranger, matching: find.text('Savings')), findsNothing);
    });

    testOnMac('an own account with a very long name keeps its address readable in the smallest window', (tester) async {
      final name = 'Treasury' * 12;
      await _openSend(
        tester,
        chain: FakeSendChain()..recents = ['qzTreasury'],
        extra: [Account(walletIndex: 0, index: 3, name: name, accountId: 'qzTreasury')],
        window: _smallestWindow,
      );

      expect(tester.takeException(), isNull);
      final row = find.byKey(SendSheet.recentKey('qzTreasury'));
      final rowRect = tester.getRect(row);
      final nameRect = tester.getRect(find.descendant(of: row, matching: find.text(name)));
      // The room the address and its checkphrase are given, not the width
      // of this short test address.
      final address = tester.getRect(find.descendant(of: row, matching: find.byType(DesktopAddressCheckphrase)));
      expect(nameRect.right, lessThanOrEqualTo(rowRect.right));
      expect(address.width, greaterThanOrEqualTo(rowRect.width / 2));
      expect(address.right, lessThan(nameRect.left));
    });

    testOnMac('in the smallest window, four addresses paid before keep two rows in view, the form scrolls under them '
        'and its buttons stay in reach', (tester) async {
      await _openSend(tester, chain: FakeSendChain()..recents = _fourRecents, window: _smallestWindow);

      final sheet = tester.getRect(find.byType(ShellSheetView));
      expect(sheet.bottom, lessThanOrEqualTo(_smallestWindow.height));
      expect(tester.getRect(find.byKey(SendSheet.reviewKey)).bottom, lessThan(sheet.bottom));
      final list = tester.getRect(find.byKey(SendSheet.recentsKey));
      for (final address in _fourRecents.take(2)) {
        final row = tester.getRect(find.byKey(SendSheet.recentKey(address)));
        expect(row.top, greaterThanOrEqualTo(list.top));
        expect(row.bottom, lessThanOrEqualTo(list.bottom));
      }
      final form = _formScroll(tester);
      expect(form.position.maxScrollExtent, greaterThan(0));
      expect(find.byKey(SendSheet.maxKey).hitTestable(), findsNothing);

      form.position.jumpTo(form.position.maxScrollExtent);
      await tester.pumpAndSettle();

      expect(find.byKey(SendSheet.maxKey).hitTestable(), findsOneWidget);
      expect(tester.getRect(find.byKey(SendSheet.reviewKey)).bottom, lessThan(sheet.bottom));

      await _tap(tester, SendSheet.cancelKey);

      expect(find.byType(ShellSheetView), findsNothing);
    });

    testOnMac('in the smallest window, the list of addresses paid before scrolls to the last, which can be picked', (
      tester,
    ) async {
      await _openSend(tester, chain: FakeSendChain()..recents = _fourRecents, window: _smallestWindow);
      expect(_recentsScroll(tester).position.maxScrollExtent, greaterThan(0));

      expect(find.byKey(SendSheet.recentKey(_fourRecents.last)).hitTestable(), findsNothing);

      // The mouse's wheel, turned over the list as far as it goes.
      final wheel = TestPointer(1, PointerDeviceKind.mouse)..hover(tester.getCenter(find.byKey(SendSheet.recentsKey)));
      await tester.sendEventToBinding(wheel.scroll(Offset(0, _recentsScroll(tester).position.maxScrollExtent)));
      await tester.pumpAndSettle();
      await _tap(tester, SendSheet.recentKey(_fourRecents.last));

      expect(_typed(tester, SendSheet.addressFieldKey), _fourRecents.last);
    });

    testOnMac('in a window with room, all four addresses paid before show, and neither the list nor the form scrolls', (
      tester,
    ) async {
      await _openSend(tester, chain: FakeSendChain()..recents = _fourRecents, window: _roomyWindow);

      expect(_recentsScroll(tester).position.maxScrollExtent, 0);
      expect(_formScroll(tester).position.maxScrollExtent, 0);
      for (final address in _fourRecents) {
        expect(find.byKey(SendSheet.recentKey(address)).hitTestable(), findsOneWidget);
      }
    });

    testOnMac('a click on an address paid before fills the field, and the list makes way', (tester) async {
      await _openSend(tester, chain: FakeSendChain()..recents = ['qzAda', 'qzBo']);

      await _tap(tester, SendSheet.recentKey('qzBo'));

      expect(_typed(tester, SendSheet.addressFieldKey), 'qzBo');
      expect(_inSheet(find.text('RECENTS')), findsNothing);
      expect(find.byKey(SendSheet.recentKey('qzAda')), findsNothing);
    });

    testOnMac('Paste fills the address from the clipboard', (tester) async {
      _putOnClipboard(tester, '  qzPasted \n');
      await _openSend(tester);

      await _tap(tester, SendSheet.pasteKey);

      expect(_typed(tester, SendSheet.addressFieldKey), 'qzPasted');
    });

    testOnMac('Review does not open on an address the form has not accepted, even before it is drawn again', (
      tester,
    ) async {
      final clipboard = _holdClipboard(tester);
      await _openSend(tester);
      await _fill(tester);
      await tester.tap(find.byKey(SendSheet.pasteKey));
      await tester.pump();

      // The account's own address lands, and Review is pressed before a
      // frame has shown it refused.
      clipboard.complete('qzMain');
      await tester.idle();
      await tester.tap(find.byKey(SendSheet.reviewKey));
      await tester.pumpAndSettle();

      expect(find.byKey(SendSheet.sendKey), findsNothing);
      expect(_typed(tester, SendSheet.addressFieldKey), 'qzMain');
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('a valid address shows its checkphrase under a CHECKPHRASE label with the explainer\'s info button', (
      tester,
    ) async {
      await _openSend(tester);

      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await tester.pumpAndSettle();

      final field = tester.getRect(find.byKey(SendSheet.addressFieldKey));
      final label = tester.getRect(_inSheet(find.text('CHECKPHRASE')));
      final info = tester.getRect(sendCheckphraseInfo());
      final phrase = tester.getRect(_inSheet(find.text('Phrase-qzPayee')));
      expect(label.top, greaterThan(field.bottom));
      expect(info.left, greaterThanOrEqualTo(label.right));
      expect(info.center.dy, moreOrLessEquals(label.center.dy, epsilon: 1));
      expect(phrase.top, greaterThan(label.bottom));
    });

    testOnMac('the info button waits for the address\'s phrase, and the label stays put when it comes', (tester) async {
      final phrase = Completer<String?>();
      await _openSend(
        tester,
        checkphraseOf: (address) => address == 'qzPayee' ? phrase.future : fakeCheckphrase(address),
      );

      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await tester.pump();
      await tester.pump();
      expect(_inSheet(find.text('CHECKPHRASE')), findsOne);
      expect(sendCheckphraseInfo(), findsNothing);
      final label = tester.getRect(_inSheet(find.text('CHECKPHRASE')));

      phrase.complete('Phrase-qzPayee');
      await tester.pumpAndSettle();
      expect(sendCheckphraseInfo(), findsOne);
      expect(tester.getRect(_inSheet(find.text('CHECKPHRASE'))), label);
    });

    testOnMac('the info button explains the checkphrase with the recipient\'s phrase, in Send\'s wording', (
      tester,
    ) async {
      await _openSend(tester);

      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await tester.pumpAndSettle();

      await expectSendCheckphraseInfo(tester, 'Phrase-qzPayee');
    });

    testOnMac('another address: the info button waits for its phrase, and never explains the old one', (tester) async {
      final second = Completer<String?>();
      await _openSend(
        tester,
        checkphraseOf: (address) => address == 'qzPayee2' ? second.future : fakeCheckphrase(address),
      );
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await tester.pumpAndSettle();
      expect(sendCheckphraseInfo(), findsOne);

      await _type(tester, SendSheet.addressFieldKey, 'qzPayee2');
      await tester.pump();
      await tester.pump();
      expect(sendCheckphraseInfo(), findsNothing);

      second.complete('Phrase-qzPayee2');
      await tester.pumpAndSettle();
      await expectSendCheckphraseInfo(tester, 'Phrase-qzPayee2');
      expect(find.text('Phrase-qzPayee'), findsNothing);
    });

    testOnMac('the info button moves nothing: the label and phrase keep their gaps, the button its full height', (
      tester,
    ) async {
      await _openSend(tester);

      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await tester.pumpAndSettle();

      final field = tester.getRect(find.byKey(SendSheet.addressFieldKey));
      final label = tester.getRect(_inSheet(find.text('CHECKPHRASE')));
      final phrase = tester.getRect(_inSheet(find.text('Phrase-qzPayee')));
      expect(label.top - field.bottom, 18.5);
      expect(phrase.top - label.bottom, 8.5);
      expect(tester.getSize(sendCheckphraseInfo()).height, ToolbarAction.height);
    });

    testOnMac('the checkphrase and its label start at the field\'s edge', (tester) async {
      await _openSend(tester);

      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await tester.pumpAndSettle();

      final edge = tester.getRect(find.byKey(SendSheet.addressFieldKey)).left;
      expect(tester.getTopLeft(_inSheet(find.text('CHECKPHRASE'))).dx, edge);
      expect(tester.getTopLeft(_inSheet(find.text('Phrase-qzPayee'))).dx, edge);
    });

    testOnMac('what is not an address is said to be none, and cannot be reviewed', (tester) async {
      await _openSend(tester);

      await _fill(tester, recipient: 'not an address');

      expect(_inSheet(find.text('This is not a Quantus address.')), findsOneWidget);
      expect(_inSheet(find.textContaining('Phrase-')), findsNothing);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('the account\'s own address is refused', (tester) async {
      await _openSend(tester);

      await _fill(tester, recipient: 'qzMain');

      expect(_inSheet(find.text('You can’t send to the account you’re sending from.')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('shows what can be spent, and the network fee as an estimate until it is exact', (tester) async {
      await _openSend(tester);

      expect(_inSheet(find.text('1,250 QTC')), findsOneWidget);
      expect(_inSheet(find.text('~0.0012 QTC')), findsOneWidget);

      await _fill(tester);

      expect(_inSheet(find.text('0.0012 QTC')), findsOneWidget);
      expect(_inSheet(find.text('~0.0012 QTC')), findsNothing);
    });

    testOnMac('a typed amount is priced once the typing pauses', (tester) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      final before = chain.quotes.length;

      await _type(tester, SendSheet.amountFieldKey, '2');
      await _type(tester, SendSheet.amountFieldKey, '25');
      await tester.pump(SendFeeNotifier.debounce - const Duration(milliseconds: 1));
      expect(chain.quotes, hasLength(before));

      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump();

      expect(chain.quotes.sublist(before), [(recipient: 'qzPayee', amount: _qtc(25))]);
    });

    testOnMac('an amount is priced before there is an address to pay', (tester) async {
      final chain = await _openSend(tester);

      await _type(tester, SendSheet.amountFieldKey, '25');
      await _pastFeePause(tester);

      expect(chain.quotes.last, (recipient: 'qzMain', amount: _qtc(25)));
      expect(_inSheet(find.text('0.0012 QTC')), findsOneWidget);
    });

    testOnMac('more than can be sent is said under the field, with the most that can', (tester) async {
      await _openSend(tester);

      await _fill(tester, amount: '2000');

      expect(_inSheet(find.text('More than the 1,249.9988 QTC you can send.')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('less than the smallest send is said under the field', (tester) async {
      await _openSend(tester);

      await _fill(tester, amount: '0.001');

      expect(_inSheet(find.text('Minimum is 0.01 QTC')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('the amount reads in QTC at first, with QTC | USD at the end of its label\'s line', (tester) async {
      await _openSend(tester);

      final unit = _unit(tester);
      expect(unit.segments.map((segment) => segment.$2), ['QTC', 'USD']);
      expect(unit.value, isFalse);
      expect(unit.onChanged, isNotNull);
      final label = tester.getRect(_inSheet(find.text('AMOUNT')));
      final toggle = tester.getRect(find.byKey(SendSheet.unitKey));
      final field = tester.getRect(_amountBox());
      expect(toggle.center.dy, moreOrLessEquals(label.center.dy, epsilon: 1));
      expect(toggle.right, field.right);
      expect(toggle.bottom, lessThan(field.top));
      expect(field.height, SendSheet.amountFieldHeight);
      expect(find.descendant(of: find.byKey(SendSheet.amountFieldKey), matching: find.text('QTC')), findsOneWidget);
    });

    testOnMac('the toggle\'s other unit is the fiat currency chosen in Settings', (tester) async {
      await _openSend(tester);

      await _container(tester).read(selectedFiatCurrencyProvider.notifier).select(FiatCurrency.eur);
      await tester.pumpAndSettle();
      await _type(tester, SendSheet.amountFieldKey, '250');

      expect(_unit(tester).segments.map((segment) => segment.$2), ['QTC', 'EUR']);
      expect(_worth(tester), '≈ €425.00');
    });

    testOnMac('a typed amount shows what it is worth under the field, an empty one nothing worth', (tester) async {
      await _openSend(tester);

      expect(_worth(tester), r'≈ $0.00');

      await _type(tester, SendSheet.amountFieldKey, '250');

      expect(_worth(tester), r'≈ $500.00');
      final field = tester.getRect(_amountBox());
      final worth = tester.getRect(find.byKey(SendSheet.worthKey));
      expect(worth.top, greaterThan(field.bottom));
      expect(worth.left, field.left);
    });

    testOnMac('an amount worth less than a cent says so, not that it is worth nothing', (tester) async {
      await _openSend(tester);

      await _type(tester, SendSheet.amountFieldKey, '0.002');

      expect(_worth(tester), r'< $0.01');
    });

    testOnMac('choosing USD shows the amount in dollars, and the exact QTC is still what is sent', (tester) async {
      final chain = await _openSend(tester);
      await _fill(tester, amount: '123.4567');

      await _chooseUnit(tester, 'USD');

      expect(_unit(tester).value, isTrue);
      expect(_typed(tester, SendSheet.amountFieldKey), '246.91');
      expect(find.descendant(of: find.byKey(SendSheet.amountFieldKey), matching: find.text('USD')), findsOneWidget);
      expect(_worth(tester), '≈ 123.4567 QTC');

      await _pastFeePause(tester);
      await _tap(tester, SendSheet.reviewKey);
      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: _qtc(123.4567)));
    });

    testOnMac('typed dollars become QTC at the current price, and follow the price while on the form', (tester) async {
      final swaps = _listing(2);
      final chain = await _openSend(tester, swaps: swaps);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _chooseUnit(tester, 'USD');

      await _type(tester, SendSheet.amountFieldKey, '10');
      await _pastFeePause(tester);

      expect(_worth(tester), '≈ 5 QTC');
      expect(chain.quotes.last, (recipient: 'qzPayee', amount: _qtc(5)));

      await _reprice(tester, swaps, 4);
      await _pastFeePause(tester);

      expect(_typed(tester, SendSheet.amountFieldKey), '10');
      expect(_worth(tester), '≈ 2.5 QTC');
      expect(chain.quotes.last, (recipient: 'qzPayee', amount: _qtc(2.5)));
    });

    testOnMac('the QTC of typed dollars stops following the price once the review opens', (tester) async {
      final swaps = _listing(2);
      final chain = await _openSend(tester, swaps: swaps);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _chooseUnit(tester, 'USD');
      await _type(tester, SendSheet.amountFieldKey, '10');
      await _pastFeePause(tester);
      await _tap(tester, SendSheet.reviewKey);

      await _reprice(tester, swaps, 4);
      await tester.pumpAndSettle();

      expect(_inSheet(find.text('5')), findsOneWidget);

      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: _qtc(5)));
    });

    testOnMac('back from the review, the form is still in dollars, as they were typed', (tester) async {
      await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _chooseUnit(tester, 'USD');
      await _type(tester, SendSheet.amountFieldKey, '10');
      await _pastFeePause(tester);
      await _tap(tester, SendSheet.reviewKey);

      await _tap(tester, SendSheet.backKey);

      expect(_unit(tester).value, isTrue);
      expect(_typed(tester, SendSheet.amountFieldKey), '10');
      expect(_worth(tester), '≈ 5 QTC');
    });

    testOnMac('choosing QTC again shows the exact amount, with nothing lost to the dollars\' rounding', (tester) async {
      await _openSend(tester);
      await _type(tester, SendSheet.amountFieldKey, '123.4567');
      await _chooseUnit(tester, 'USD');

      await _chooseUnit(tester, 'QTC');

      expect(_typed(tester, SendSheet.amountFieldKey), '123.4567');

      await _chooseUnit(tester, 'USD');
      await _type(tester, SendSheet.amountFieldKey, '10');
      await _chooseUnit(tester, 'QTC');

      expect(_typed(tester, SendSheet.amountFieldKey), '5');
    });

    testOnMac('while QTC has no price the toggle is dimmed and nothing shows a worth, until a price comes', (
      tester,
    ) async {
      final swaps = _listing(null);
      await _openSend(tester, swaps: swaps);
      await _fill(tester);

      expect(_unit(tester).onChanged, isNull);
      expect(_inSheet(find.textContaining('≈')), findsNothing);
      expect(_inSheet(find.textContaining('<')), findsNothing);

      await _reprice(tester, swaps, 2);

      expect(_unit(tester).onChanged, isNotNull);
      expect(_worth(tester), r'≈ $500.00');
    });

    testOnMac('the toggle is a stop of its own for the keyboard, and the arrows switch it', (tester) async {
      await _openSend(tester);
      await tester.tap(find.byKey(SendSheet.amountFieldKey));
      await tester.pumpAndSettle();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.shift);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shift);
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();

      expect(_unit(tester).value, isTrue);
    });

    testOnMac('25%, 50%, 75% and MAX stand in one strip under the worth, as wide as the field; there is no checkbox', (
      tester,
    ) async {
      await _openSend(tester);

      final field = tester.getRect(_amountBox());
      final worth = tester.getRect(find.byKey(SendSheet.worthKey));
      final cells = [for (final key in _stripKeys) tester.getRect(find.byKey(key))];
      for (final (key, text) in [
        (SendSheet.percentKey(25), '25%'),
        (SendSheet.percentKey(50), '50%'),
        (SendSheet.percentKey(75), '75%'),
        (SendSheet.maxKey, 'MAX'),
      ]) {
        expect(find.descendant(of: find.byKey(key), matching: find.text(text)), findsOneWidget);
      }
      expect(cells.first.top, greaterThan(worth.bottom));
      expect(cells.first.left, field.left);
      expect(cells.last.right, field.right);
      for (final cell in cells) {
        expect(cell.top, cells.first.top);
        expect(cell.width, moreOrLessEquals(cells.first.width, epsilon: 1));
      }
      expect(_inSheet(find.byType(DesktopCheckbox)), findsNothing);
      expect(_inSheet(find.text('Send the maximum amount')), findsNothing);
    });

    testOnMac('25%, 50% and 75% fill that share of what can be spent, the fee on top, and the field stays open', (
      tester,
    ) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');

      for (final (percent, typed, amount) in [(25, '312.5', 312.5), (50, '625', 625), (75, '937.5', 937.5)]) {
        await _tap(tester, SendSheet.percentKey(percent));
        await _pastFeePause(tester);

        expect(_typed(tester, SendSheet.amountFieldKey), typed);
        expect(chain.quotes.last, (recipient: 'qzPayee', amount: _qtc(amount)));
      }
      expect(_amountEditable(tester), isTrue);

      await _tap(tester, SendSheet.reviewKey);

      expect(_inSheet(find.text('937.5012 QTC')), findsOneWidget);
    });

    testOnMac('MAX fills in the balance less the fee of sending everything, and follows that fee', (tester) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      final sendingAll = Completer<BigInt>();
      chain.fee = () => sendingAll.future;

      await tester.tap(find.byKey(SendSheet.maxKey));
      await tester.pump();

      expect(_typed(tester, SendSheet.amountFieldKey), '1249.9988');
      expect(chain.quotes.last, (recipient: 'qzPayee', amount: null));

      sendingAll.complete(_qtc(0.002));
      await tester.pump();
      await tester.pump();

      expect(_typed(tester, SendSheet.amountFieldKey), '1249.998');
      expect(_inSheet(find.text('0.002 QTC')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    testOnMac('MAX leaves the field open: a click gives it the keyboard', (tester) async {
      await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _tap(tester, SendSheet.maxKey);

      await tester.tap(find.byKey(SendSheet.amountFieldKey));
      await tester.pumpAndSettle();

      expect(_amountEditable(tester), isTrue);
      expect(tester.widget<EditableText>(_editable(SendSheet.amountFieldKey)).focusNode.hasFocus, isTrue);
    });

    testOnMac('typing after MAX sends what is typed, priced as itself, and no longer follows the fee', (tester) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _tap(tester, SendSheet.maxKey);

      await _type(tester, SendSheet.amountFieldKey, '5');
      await _pastFeePause(tester);
      chain.fee = () async => _qtc(0.002);
      await _type(tester, SendSheet.amountFieldKey, '5.5');
      await _pastFeePause(tester);

      expect(_typed(tester, SendSheet.amountFieldKey), '5.5');
      expect(chain.quotes.last, (recipient: 'qzPayee', amount: _qtc(5.5)));

      await _tap(tester, SendSheet.reviewKey);
      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: _qtc(5.5)));
    });

    testOnMac('a share pressed after MAX ends sending everything', (tester) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _tap(tester, SendSheet.maxKey);

      await _tap(tester, SendSheet.percentKey(50));
      await _pastFeePause(tester);
      chain.fee = () async => _qtc(0.002);
      await _tap(tester, SendSheet.percentKey(50));
      await _pastFeePause(tester);

      expect(_typed(tester, SendSheet.amountFieldKey), '625');

      await _tap(tester, SendSheet.reviewKey);
      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: _qtc(625)));
    });

    testOnMac('in dollars, a share or MAX shows its worth and sends the exact QTC', (tester) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _chooseUnit(tester, 'USD');

      await _tap(tester, SendSheet.percentKey(25));
      await _pastFeePause(tester);

      expect(_typed(tester, SendSheet.amountFieldKey), '625.00');
      expect(_worth(tester), '≈ 312.5 QTC');
      expect(chain.quotes.last, (recipient: 'qzPayee', amount: _qtc(312.5)));

      await _tap(tester, SendSheet.maxKey);
      await _pastFeePause(tester);

      expect(_typed(tester, SendSheet.amountFieldKey), '2500.00');
      expect(_worth(tester), '≈ 1,249.9988 QTC');

      await _tap(tester, SendSheet.reviewKey);
      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: null));
      expect(chain.transfers.single.amount, _qtc(1249.9988));
    });

    testOnMac('the shares and MAX are unavailable until the balance is known', (tester) async {
      final balance = Completer<BigInt>();
      await _openSend(tester, balanceOf: (_) => balance.future);

      for (final key in _stripKeys) {
        expect(tester.widget<SendStripButton>(find.byKey(key)).onPressed, isNull);
      }

      balance.complete(_qtc(1250));
      await tester.pumpAndSettle();

      for (final key in _stripKeys) {
        expect(tester.widget<SendStripButton>(find.byKey(key)).onPressed, isNotNull);
      }
    });

    testOnMac('Available and the network fee stand under the strip, each under its label, with their worths', (
      tester,
    ) async {
      await _openSend(tester);
      await _fill(tester);

      final field = tester.getRect(_amountBox());
      final strip = tester.getRect(find.byKey(SendSheet.maxKey));
      final available = tester.getRect(_inSheet(find.text('AVAILABLE')));
      final fee = tester.getRect(_inSheet(find.text('NETWORK FEE')));
      expect(available.top, greaterThan(strip.bottom));
      expect(available.left, field.left);
      expect(fee.right, field.right);
      expect(fee.top, available.top);
      final balance = tester.getRect(_inSheet(find.text('1,250 QTC')));
      expect(balance.top, greaterThan(available.bottom));
      expect(balance.left, field.left);
      final balanceWorth = tester.getRect(_inSheet(find.text(r'≈ $2,500.00')));
      expect(balanceWorth.left, greaterThan(balance.right));
      final feeFigure = tester.getRect(_inSheet(find.text('0.0012 QTC')));
      final feeWorth = tester.getRect(_inSheet(find.text(r'< $0.01')));
      expect(feeFigure.top, greaterThan(fee.bottom));
      expect(feeWorth.left, greaterThan(feeFigure.right));
      expect(feeWorth.right, field.right);
    });

    testOnMac('in dollars, more than can be sent is said with the dollars of the most that can', (tester) async {
      await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _chooseUnit(tester, 'USD');

      await _type(tester, SendSheet.amountFieldKey, '3000');
      await _pastFeePause(tester);

      expect(_inSheet(find.text(r'More than the 1,249.9988 QTC (≈ $2,500.00) you can send.')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('in dollars, less than the smallest send is said with the dollars of the smallest', (tester) async {
      await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _chooseUnit(tester, 'USD');

      await _type(tester, SendSheet.amountFieldKey, '0.01');
      await _pastFeePause(tester);

      expect(_inSheet(find.text(r'Minimum is 0.01 QTC (≈ $0.02)')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('a fee that cannot be had is said with Retry, which asks again', (tester) async {
      final chain = FakeSendChain()..fee = () async => throw StateError('offline');
      await _openSend(tester, chain: chain);
      await _fill(tester);

      expect(_inSheet(find.text('Unable to estimate fee')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);

      chain.fee = () async => FakeSendChain.usualFee;
      await _tap(tester, SendSheet.retryFeeKey);

      expect(_inSheet(find.text('Unable to estimate fee')), findsNothing);
      expect(_inSheet(find.text('0.0012 QTC')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    testOnMac('a balance that could not be read keeps Review unavailable without claiming a shortfall', (tester) async {
      await _openSend(tester, balanceOf: (accountId) async => throw StateError('offline'));

      await _fill(tester);

      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
      expect(_inSheet(find.textContaining('More than')), findsNothing);
      for (final key in _stripKeys) {
        expect(tester.widget<SendStripButton>(find.byKey(key)).onPressed, isNull);
      }
    });

    testOnMac('where nothing can approve a send, the form says what to set up and Review is unavailable', (
      tester,
    ) async {
      await _openSend(tester, approval: FakeUserApproval()..availabilityAnswer = ApprovalAvailability.notSetUp);

      await _fill(tester);

      expect(_inSheet(find.text('Set up a login password for this Mac to use this.')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('a filled form can be reviewed, with Enter in the amount field too', (tester) async {
      await _openSend(tester);
      await _fill(tester);
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);

      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(find.byKey(SendSheet.sendKey), findsOneWidget);
    });

    testOnMac('Cancel closes the sheet', (tester) async {
      await _openSend(tester);

      await _tap(tester, SendSheet.cancelKey);

      expect(find.byType(ShellSheetView), findsNothing);
    });
  });

  group('the review', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _openSend(tester);
      await _toReview(tester);

      expectSheetFrame(tester);
    });
    testOnMac('its lines fade their edges', (tester) async {
      await _openSend(tester);
      await _toReview(tester);

      expectScrollingFades(tester, find.byType(ShellSheetView));
    });

    testOnMac('the row with the account\'s badge is as tall as the rows without', (tester) async {
      // No price, so the fee's row is a plain line, with no worth under it.
      await _openSend(tester, swaps: _listing(null));

      await _toReview(tester);

      Rect row(String label) =>
          tester.getRect(find.ancestor(of: _inSheet(find.text(label)), matching: find.byType(SummaryRow)).first);
      expect(row('From').height, SummaryRow.height);
      expect(row('Network fee').height, SummaryRow.height);
    });

    testOnMac('in the review, the account the send leaves shows its address on hover; the header names it plainly', (
      tester,
    ) async {
      await _openSend(tester);
      await _toReview(tester);

      Iterable<bool> reveal(Type within) => tester
          .widgetList<AccountLabel>(find.descendant(of: find.byType(within), matching: find.byType(AccountLabel)))
          .map((label) => label.revealsAddress);
      expect(reveal(ShellSheetHeader), [false]);
      expect(reveal(SendSummary), isNotEmpty);
      expect(reveal(SendSummary), everyElement(isTrue));
      expect(reveal(SendTotal), everyElement(isTrue));
    });

    testOnMac('names the account the send leaves by its badge and its name', (tester) async {
      await _openSend(tester);

      await _toReview(tester);

      final from = _expectFromAccount(tester, 'Main', figure: '0.0012 QTC');
      expect(find.descendant(of: from, matching: find.byType(AccountBadge)), findsOneWidget);
    });

    testOnMac('shows the way back, the amount, who is paid in full, and what it costs', (tester) async {
      await _openSend(tester);

      await _toReview(tester);

      expect(find.descendant(of: find.byKey(ShellSheetHeader.backKey), matching: find.text('Send')), findsOneWidget);
      expect(_inSheet(find.text('Review')), findsOneWidget);
      expect(_inSheet(find.text('SENDING')), findsOneWidget);
      expect(_inSheet(find.text('250')), findsOneWidget);
      _expectAddressThenCheckphrase(tester, 'qzPayee');
      expect(_inSheet(find.text('From')), findsOneWidget);
      expect(_inSheet(find.text('Main')), findsNWidgets(2));
      expect(_inSheet(find.text('Network fee')), findsOneWidget);
      expect(_inSheet(find.text('0.0012 QTC')), findsOneWidget);
      expect(_inSheet(find.text('You pay')), findsOneWidget);
      expect(_inSheet(find.text('250.0012 QTC')), findsOneWidget);
      expect(find.byKey(SendSheet.addressFieldKey), findsNothing);
    });

    testOnMac('shows what the amount, the fee and what is paid in all are worth, each under its figure', (
      tester,
    ) async {
      await _openSend(tester);

      await _toReview(tester);

      final hero = tester.getRect(_inSheet(find.text('250')));
      final worths = _inSheet(find.text(r'≈ $500.00'));
      expect(worths, findsNWidgets(2));
      final heroWorth = tester.getRect(worths.first);
      expect(heroWorth.top, greaterThan(hero.bottom));
      expect(heroWorth.left, hero.left);
      final fee = tester.getRect(_inSheet(find.text('0.0012 QTC')));
      final feeWorth = tester.getRect(_inSheet(find.text(r'< $0.01')));
      expect(feeWorth.top, greaterThan(fee.bottom));
      expect(feeWorth.right, fee.right);
      final total = tester.getRect(_inSheet(find.text('250.0012 QTC')));
      final totalWorth = tester.getRect(worths.last);
      expect(totalWorth.top, greaterThan(total.bottom));
      expect(totalWorth.right, total.right);
    });

    for (final (page, open) in <(String, Future<void> Function(WidgetTester))>[
      ('review', (tester) async {}),
      ('receipt', (tester) => _tap(tester, SendSheet.sendKey)),
    ]) {
      testOnMac(
        'on the $page, the network fee\'s line with its worth leaves room above its figure and below its worth',
        (tester) async {
          await _openSend(tester);
          await _toReview(tester);
          await open(tester);

          final fee = tester.getRect(_inSheet(find.text('0.0012 QTC')));
          final worth = tester.getRect(_inSheet(find.text(r'< $0.01')));
          final rules = [
            for (final rule in _inSheet(find.byType(MenuDivider)).evaluate())
              if (rule.renderObject case final RenderBox box) box.localToGlobal(Offset.zero) & box.size,
          ];
          final above = rules.where((rule) => rule.bottom <= fee.top).map((rule) => rule.bottom).reduce(math.max);
          final below = rules.where((rule) => rule.top >= worth.bottom).map((rule) => rule.top).reduce(math.min);
          expect(fee.top - above, greaterThanOrEqualTo(SummaryRow.padding.top));
          expect(below - worth.bottom, greaterThanOrEqualTo(SummaryRow.padding.bottom));
        },
      );
    }

    testOnMac('the info button keeps the review\'s gaps, and explains the phrase in Send\'s wording', (tester) async {
      await _openSend(tester);

      await _toReview(tester);

      final address = tester.getRect(_inSheet(find.text('qzPayee')));
      final label = tester.getRect(_inSheet(find.text('CHECKPHRASE')));
      final phrase = tester.getRect(_inSheet(find.text('Phrase-qzPayee')));
      expect(label.top - address.bottom, 16.5);
      expect(phrase.top - label.bottom, 8.5);
      expect(tester.getSize(sendCheckphraseInfo()).height, ToolbarAction.height);
      await expectSendCheckphraseInfo(tester, 'Phrase-qzPayee');
    });

    testOnMac('names who is paid by the whole address, then its checkphrase under a label, and rules off From', (
      tester,
    ) async {
      await _openSend(tester);

      await _toReview(tester);

      _expectAddressThenCheckphrase(tester, 'qzPayee');
      final from = tester.getRect(_inSheet(find.text('From')));
      final fee = tester.getRect(_inSheet(find.text('Network fee')));
      final between = [
        for (final rule in _inSheet(find.byType(MenuDivider)).evaluate())
          if (rule.renderObject case final RenderBox box
              when box.localToGlobal(Offset.zero).dy > from.bottom && box.localToGlobal(Offset.zero).dy < fee.top)
            box,
      ];
      expect(between, hasLength(1));
    });

    for (final (way, goBack) in <(String, Future<void> Function(WidgetTester))>[
      ('Back', (tester) => _tap(tester, SendSheet.backKey)),
      ('the path\'s Send', (tester) => _tap(tester, ShellSheetHeader.backKey)),
      (
        'Command-[',
        (tester) async {
          await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
          await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
          await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
          await tester.pumpAndSettle();
        },
      ),
    ]) {
      testOnMac('$way returns to the form as it was left', (tester) async {
        await _openSend(tester);
        await _toReview(tester);

        await goBack(tester);

        expect(find.byKey(SendSheet.sendKey), findsNothing);
        expect(_typed(tester, SendSheet.addressFieldKey), 'qzPayee');
        expect(_typed(tester, SendSheet.amountFieldKey), '250');
        expect(_canPress(tester, SendSheet.reviewKey), isTrue);
      });
    }

    testOnMac('back from the review, the keyboard is on the amount, after MAX too', (tester) async {
      bool focused(Key field) => tester.widget<EditableText>(_editable(field)).focusNode.hasFocus;
      await _openSend(tester);
      await _toReview(tester);

      await _tap(tester, SendSheet.backKey);
      expect(focused(SendSheet.amountFieldKey), isTrue);

      await _tap(tester, SendSheet.maxKey);
      await _tap(tester, SendSheet.reviewKey);
      await _tap(tester, SendSheet.backKey);

      expect(focused(SendSheet.amountFieldKey), isTrue);
    });

    testOnMac('a paste answered after the review opened does not change who is paid', (tester) async {
      final clipboard = _holdClipboard(tester);
      final chain = await _openSend(tester);
      await _fill(tester);
      await tester.tap(find.byKey(SendSheet.pasteKey));
      await tester.pump();
      await _tap(tester, SendSheet.reviewKey);

      // Send is pressed before a frame could show the late answer.
      clipboard.complete('qzOther');
      await tester.idle();
      await tester.tap(find.byKey(SendSheet.sendKey));
      await tester.pumpAndSettle();

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: _qtc(250)));
      expect(_inSheet(find.text('SUBMITTED')), findsOneWidget);
      expect(_inSheet(find.text('qzPayee')), findsOneWidget);
      expect(_inSheet(find.text('qzOther')), findsNothing);
    });

    testOnMac('a paste answered after the review opened cannot get the account\'s own address paid', (tester) async {
      final clipboard = _holdClipboard(tester);
      final chain = await _openSend(tester);
      await _fill(tester);
      await tester.tap(find.byKey(SendSheet.pasteKey));
      await tester.pump();
      await _tap(tester, SendSheet.reviewKey);

      clipboard.complete('qzMain');
      await tester.pumpAndSettle();

      expect(_inSheet(find.text('qzPayee')), findsOneWidget);
      expect(_canPress(tester, SendSheet.sendKey), isTrue);

      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: _qtc(250)));
    });

    testOnMac('a paste answered after the form was left is dropped, even once the form is back', (tester) async {
      final clipboard = _holdClipboard(tester);
      await _openSend(tester);
      await _fill(tester);
      await tester.tap(find.byKey(SendSheet.pasteKey));
      await tester.pump();
      await _tap(tester, SendSheet.reviewKey);
      await _tap(tester, SendSheet.backKey);

      clipboard.complete('qzOther');
      await tester.pumpAndSettle();

      expect(_typed(tester, SendSheet.addressFieldKey), 'qzPayee');
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    testOnMac('a send within one more fee of the balance waits for the fee of exactly its amount', (tester) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      final exact = Completer<BigInt>();
      chain.fee = () => exact.future;
      await _type(tester, SendSheet.amountFieldKey, '1249.998');

      await tester.tap(find.byKey(SendSheet.reviewKey));
      await tester.pump();
      await tester.pump();

      expect(chain.quotes.last, (recipient: 'qzPayee', amount: _qtc(1249.998)));
      expect(_canPress(tester, SendSheet.sendKey), isFalse);
      expect(_inSheet(find.text('~0.0012 QTC')), findsOneWidget);

      exact.complete(FakeSendChain.usualFee);
      await tester.pump();
      await tester.pump();

      expect(_canPress(tester, SendSheet.sendKey), isTrue);
      expect(_inSheet(find.text('0.0012 QTC')), findsOneWidget);
    });

    testOnMac('Send asks for approval with the send\'s reason, then pays from the account the sheet opened on', (
      tester,
    ) async {
      final approval = FakeUserApproval();
      final chain = await _openSend(tester, approval: approval);
      await _toReview(tester);

      await _tap(tester, SendSheet.sendKey);

      expect(approval.reasons, ['Authenticate to confirm transaction']);
      expect(chain.transfers, [
        (
          from: 'qzMain',
          call: (recipient: 'qzPayee', amount: _qtc(250)),
          amount: _qtc(250),
          fee: FakeSendChain.usualFee,
        ),
      ]);
    });

    testOnMac('while a send is under way Send turns, Back is dimmed and nothing closes the sheet', (tester) async {
      final asked = Completer<ApprovalResult>();
      final chain = await _openSend(tester, approval: FakeUserApproval()..answer = () => asked.future);
      await _toReview(tester);

      await tester.tap(find.byKey(SendSheet.sendKey));
      await tester.pump();

      expect(_button(tester, SendSheet.sendKey).isLoading, isTrue);
      expect(_button(tester, SendSheet.backKey).isDisabled, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.tap(find.byKey(ShellSheetHeader.closeGlyphKey));
      await tester.pump();
      await tester.tapAt(const Offset(1190, 790));
      await tester.pump();
      await tester.tap(find.byKey(ShellSheetHeader.backKey));
      await tester.pump();

      expect(find.byKey(SendSheet.sendKey), findsOneWidget);
      expect(chain.transfers, isEmpty);

      asked.complete(ApprovalResult.approved);
      await tester.pumpAndSettle();

      expect(chain.transfers, hasLength(1));
      expect(find.byKey(SendSheet.doneKey), findsOneWidget);
    });

    // The wallet lists a send as pending before it is broadcast, so what the
    // account can spend drops below the amount while it goes out.
    testOnMac('while a send goes out, nothing is said beside the buttons, though its pending amount leaves too '
        'little; then the receipt', (tester) async {
      final broadcast = Completer<String>();
      final chain = FakeSendChain();
      chain.submit = () {
        ProviderScope.containerOf(tester.element(find.byType(ShellSheetView)))
            .read(pendingTransactionsProvider.notifier)
            .add(
              PendingTransactionEvent(
                tempId: 'pending-send',
                from: 'qzMain',
                to: 'qzPayee',
                amount: _qtc(1000),
                fee: FakeSendChain.usualFee,
                timestamp: DateTime(2026),
                blockNumber: 0,
              ),
            );
        return broadcast.future;
      };
      await _openSend(tester, chain: chain);
      await _toReview(tester, amount: '1000');
      expect(_inSheet(find.textContaining('More than')), findsNothing);

      await tester.tap(find.byKey(SendSheet.sendKey));
      await tester.pump();
      await tester.pump();

      expect(_button(tester, SendSheet.sendKey).isLoading, isTrue);
      expect(_inSheet(find.textContaining('More than')), findsNothing);

      broadcast.complete('0xhash');
      await tester.pumpAndSettle();

      expect(find.byKey(SendSheet.doneKey), findsOneWidget);
    });

    testOnMac('a declined approval sends nothing and says so beside the buttons; Send can be pressed again', (
      tester,
    ) async {
      final approval = FakeUserApproval()..answer = () async => ApprovalResult.declined;
      final chain = await _openSend(tester, approval: approval);
      await _toReview(tester);

      await _tap(tester, SendSheet.sendKey);

      expect(_inSheet(find.text('Authentication required to send')), findsOneWidget);
      expect(chain.transfers, isEmpty);
      expect(_canPress(tester, SendSheet.sendKey), isTrue);
      expect(_canPress(tester, SendSheet.backKey), isTrue);

      approval.answer = () async => ApprovalResult.approved;
      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers, hasLength(1));
      expect(_inSheet(find.text('Authentication required to send')), findsNothing);
    });

    testOnMac('a send the network refuses is said beside the buttons', (tester) async {
      final chain = FakeSendChain()..submit = () async => throw StateError('offline');
      await _openSend(tester, chain: chain);
      await _toReview(tester);

      await _tap(tester, SendSheet.sendKey);

      expect(_inSheet(find.text('Failed submitting transaction')), findsOneWidget);
      expect(find.byKey(SendSheet.doneKey), findsNothing);
      expect(_canPress(tester, SendSheet.backKey), isTrue);
    });

    testOnMac('a max send hands over a transfer of everything', (tester) async {
      final chain = await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');
      await _tap(tester, SendSheet.maxKey);
      await _tap(tester, SendSheet.reviewKey);

      expect(_inSheet(find.text('1,249.9988')), findsOneWidget);
      expect(_inSheet(find.text('1,250 QTC')), findsOneWidget);

      await _tap(tester, SendSheet.sendKey);

      expect(chain.transfers.single.call, (recipient: 'qzPayee', amount: null));
      expect(chain.transfers.single.amount, _qtc(1249.9988));
    });
  });

  group('the receipt', () {
    Future<FakeSendChain> send(WidgetTester tester) async {
      final chain = await _openSend(tester);
      await _toReview(tester);
      await _tap(tester, SendSheet.sendKey);
      return chain;
    }

    testOnMac('is built on the shared sheet frame', (tester) async {
      await send(tester);

      expectSheetFrame(tester);
    });

    testOnMac('the info button beside CHECKPHRASE explains the phrase in Send\'s wording', (tester) async {
      await send(tester);

      await expectSendCheckphraseInfo(tester, 'Phrase-qzPayee');
    });

    testOnMac('names the account the send left by its badge and its name', (tester) async {
      await send(tester);

      final from = _expectFromAccount(tester, 'Main', figure: '0.0012 QTC');
      expect(find.descendant(of: from, matching: find.byType(AccountBadge)), findsOneWidget);
    });

    testOnMac('says the send was submitted, who was paid and what left the account, with no way back', (tester) async {
      await send(tester);

      expect(_inSheet(find.text('SUBMITTED')), findsOneWidget);
      expect(_inSheet(find.text('250 QTC sent')), findsOneWidget);
      expect(_inSheet(find.text(r'≈ $500.00 · On its way')), findsOneWidget);
      _expectAddressThenCheckphrase(tester, 'qzPayee');
      expect(_inSheet(find.text('From')), findsOneWidget);
      expect(_inSheet(find.text('Network fee')), findsOneWidget);
      expect(_inSheet(find.text('0.0012 QTC')), findsOneWidget);
      expect(_inSheet(find.text('You paid')), findsOneWidget);
      expect(_inSheet(find.text('250.0012 QTC')), findsOneWidget);
      expect(_inSheet(find.text('You pay')), findsNothing);
      expect(find.byKey(ShellSheetHeader.backKey), findsNothing);
      expect(find.byKey(SendSheet.backKey), findsNothing);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      expect(_inSheet(find.text('SUBMITTED')), findsOneWidget);
    });

    testOnMac('keeps the worths the review showed, whatever the price does after', (tester) async {
      final swaps = _listing(2);
      await _openSend(tester, swaps: swaps);
      await _toReview(tester);
      await _tap(tester, SendSheet.sendKey);

      await _reprice(tester, swaps, 4);
      await tester.pumpAndSettle();

      final paid = tester.getRect(_inSheet(find.text('250.0012 QTC')));
      final worth = tester.getRect(_inSheet(find.text(r'≈ $500.00')));
      expect(worth.top, greaterThan(paid.bottom));
      expect(_inSheet(find.text(r'< $0.01')), findsOneWidget);
      expect(_inSheet(find.text(r'≈ $500.00 · On its way')), findsOneWidget);
      expect(_inSheet(find.textContaining(r'$1,000')), findsNothing);
    });

    testOnMac('with no price for QTC, neither the review nor the receipt says what anything is worth', (tester) async {
      await _openSend(tester, swaps: _listing(null));
      await _toReview(tester);

      expect(_inSheet(find.textContaining('≈')), findsNothing);
      expect(_inSheet(find.textContaining('<')), findsNothing);

      await _tap(tester, SendSheet.sendKey);

      expect(_inSheet(find.textContaining('≈')), findsNothing);
      expect(_inSheet(find.textContaining('<')), findsNothing);
      expect(_inSheet(find.text('On its way')), findsOneWidget);
    });

    testOnMac('View in Explorer opens the transaction in the browser', (tester) async {
      await send(tester);

      await _tap(tester, SendSheet.explorerKey);

      expect(_opened, [Uri.parse('${AppConstants.explorerEndpoint}/transactions/0xhash')]);
    });

    testOnMac('Share stands after View in Explorer and hands the transaction\'s link to the share picker', (
      tester,
    ) async {
      await send(tester);

      final share = tester.getRect(find.byKey(SendSheet.shareKey));
      final explorer = tester.getRect(find.byKey(SendSheet.explorerKey));
      expect(share.left, greaterThan(explorer.right));
      expect(share.center.dy, explorer.center.dy);

      await _tap(tester, SendSheet.shareKey);

      expect(_shared, [('${AppConstants.explorerEndpoint}/transactions/0xhash', share)]);
      expect(_opened, isEmpty);
    });

    testOnWindowsAndLinux('there is no Share where the system has no share picker', (tester) async {
      await send(tester);

      expect(find.byKey(SendSheet.explorerKey), findsOneWidget);
      expect(find.byKey(SendSheet.shareKey), findsNothing);
    });

    testOnMac('Done closes the sheet, and Send opens empty again with a fresh fee', (tester) async {
      final chain = await send(tester);

      await _tap(tester, SendSheet.doneKey);
      expect(find.byType(ShellSheetView), findsNothing);

      final before = chain.quotes.length;
      await tester.tap(_toolbarSend());
      await tester.pumpAndSettle();

      expect(_typed(tester, SendSheet.addressFieldKey), isEmpty);
      expect(_typed(tester, SendSheet.amountFieldKey), isEmpty);
      expect(chain.quotes.sublist(before), [(recipient: 'qzMain', amount: oneToken)]);
    });
  });
}
