import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer, ProviderScope;
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/background_mode.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/services/own_activity_notifications.dart';
import 'package:quantus_desktop_wallet/services/share_service.dart';
import 'package:quantus_desktop_wallet/ui/components/account_label.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/summary_row.dart';
import 'package:quantus_desktop_wallet/ui/components/terminal_line.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/send/send_sheet.dart';
import 'package:quantus_desktop_wallet/ui/send/send_summary.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_toolbar.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_account_badge.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/encrypted_send_provider.dart';
import 'package:wallet_core/send/send_fee_notifier.dart';
import 'package:wallet_core/services/user_approval.dart';

import '../../fakes.dart';
import '../../services/fake_notification_plugin.dart';
import '../components/expect_scrolling_fades.dart';
import '../components/expect_sheet_frame.dart';
import 'expect_send_checkphrase_info.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));
const _colors = AppColorsV3.dark();

BigInt _qtc(int tokens) => oneToken * BigInt.from(tokens);

/// The URLs handed to the browser.
final _opened = <Uri>[];

/// What was handed to the system's share picker, and from where.
final _shared = <(String, Rect?)>[];

/// The explorer's page of the transaction with [hash] of a private send.
String _wormholePage(String hash) => '${AppConstants.explorerEndpoint}/transactions/wormhole/$hash';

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

Future<void> _type(WidgetTester tester, Key field, String text) async {
  await tester.enterText(_editable(field), text);
  await tester.pump();
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

/// Fills the form with a payment of [amount] to [recipient]; the lookups of
/// the address and the fee have answered.
Future<void> _fill(WidgetTester tester, {String recipient = 'qzPayee', String amount = '250'}) async {
  await _type(tester, SendSheet.addressFieldKey, recipient);
  await _type(tester, SendSheet.amountFieldKey, amount);
  await tester.pump(SendFeeNotifier.debounce);
  await tester.pumpAndSettle();
}

/// The whole [address] who is paid, then its checkphrase under a label.
void _expectAddressThenCheckphrase(WidgetTester tester, String address) {
  final addressRect = tester.getRect(_inSheet(find.text(address)));
  final label = tester.getRect(_inSheet(find.text('CHECKPHRASE')));
  final phrase = tester.getRect(_inSheet(find.text('Phrase-$address')));
  expect(label.top, greaterThan(addressRect.bottom));
  expect(phrase.top, greaterThan(label.bottom));
  expect(label.left, addressRect.left);
  expect(phrase.left, addressRect.left);
}

TerminalLine _line(WidgetTester tester, int step) => tester.widget<TerminalLine>(find.byKey(SendSheet.stepKey(step)));

ClaimProgressItem _progress(int step, int completed, int total) =>
    ClaimProgressItem(step: step, title: 'step $step', completed: completed, total: total);

/// A private send part of the way: prepared, its proofs generated, the
/// third of eight privacy proofs being built.
EncryptedSendState _partWay(
  EncryptedSendPhase phase, {
  String? errorMessage,
  BigInt? submitted,
  List<String> txHashes = const [],
}) => EncryptedSendState(
  phase: phase,
  currentStep: 5,
  stepProgress: {4: _progress(4, 8, 8), 5: _progress(5, 3, 8)},
  errorMessage: errorMessage,
  submittedRecipientToken: submitted,
  txHashes: txHashes,
);

/// Opens the wallet on the Encrypted account, holding one deposit of 1,250
/// tokens unless told otherwise, and presses Send in the toolbar.
Future<FakeEncryptedSendController> _openSend(
  WidgetTester tester, {
  List<int> deposits = const [1250],
  int pending = 0,
  Set<String> ownAddresses = const {},
  FakeOneClickService? oneClick,
  FakeUserApproval? approval,
  Size? window,
  bool reduceMotion = true,
  FakeSendChain? chain,
  FakeNotificationPlugin? notifications,
  FakeSwapService? swaps,
}) async {
  final proving = FakeEncryptedSendController();
  _opened.clear();
  _shared.clear();
  await pumpShell(
    tester,
    reduceMotion: reduceMotion,
    notifications: notifications,
    overrides: [
      ...shellOverrides(
        accounts: const [mainAccount, encryptedAccount],
        settings: FakeSettingsService(activeAccount: const RegularAccount(encryptedAccount)),
        balances: {'qzMain': oneToken},
        encryptedStates: {0: encryptedHolding(deposits, pending: pending)},
        ownEncryptedAddresses: ownAddresses,
        oneClick: oneClick,
        approval: approval,
        proving: proving,
        chain: chain,
        swaps: swaps,
      ),
      openExternalUrlProvider.overrideWithValue((url) async => _opened.add(url)),
      shareTextProvider.overrideWithValue((text, {origin}) async => _shared.add((text, origin))),
    ],
  );
  if (window != null) {
    tester.view.physicalSize = window;
    await tester.pumpAndSettle();
  }
  await tester.tap(_toolbarSend());
  await tester.pumpAndSettle();
  return proving;
}

/// Fills the form, reviews and presses Send: the proving has been started.
///
/// With [reduceMotion] off the progress step's spinner turns from then on, so
/// nothing after this may wait for the window to settle.
Future<FakeEncryptedSendController> _startSend(
  WidgetTester tester, {
  Size? window,
  bool reduceMotion = true,
  FakeSendChain? chain,
  FakeNotificationPlugin? notifications,
  FakeSwapService? swaps,
}) async {
  final proving = await _openSend(
    tester,
    window: window,
    reduceMotion: reduceMotion,
    chain: chain,
    notifications: notifications,
    swaps: swaps,
  );
  await _fill(tester);
  await _tap(tester, SendSheet.reviewKey);
  if (reduceMotion) {
    await _tap(tester, SendSheet.sendKey);
  } else {
    await tester.tap(find.byKey(SendSheet.sendKey));
    await tester.pump();
    await tester.pump();
  }
  return proving;
}

/// The spinner's face on the line of [step], if it has one on screen.
String? _face(WidgetTester tester, int step) => TerminalLine.busyFaces
    .where(
      (face) =>
          find.descendant(of: find.byKey(SendSheet.stepKey(step)), matching: find.text(face)).evaluate().isNotEmpty,
    )
    .singleOrNull;

Future<void> _report(WidgetTester tester, FakeEncryptedSendController proving, EncryptedSendState state) async {
  proving.report(state);
  await tester.pumpAndSettle();
}

void main() {
  testOnMac('proving is built on the shared sheet frame', (tester) async {
    await _startSend(tester);

    expectSheetFrame(tester);
  });

  testOnMac('what ended it is built on the shared sheet frame', (tester) async {
    final proving = await _startSend(tester);

    await _report(tester, proving, _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it'));

    expectSheetFrame(tester);
  });

  testOnMac('a send of several transactions is built on the shared sheet frame', (tester) async {
    final proving = await _startSend(tester);

    await _report(tester, proving, _partWay(EncryptedSendPhase.succeeded, txHashes: const ['0xa', '0xb', '0xc']));

    expectSheetFrame(tester);
  });
  group('its notification', () {
    testOnMac('still comes once the chain has the send, after the sheet was closed', (tester) async {
      final chain = FakeSendChain();
      final notifications = FakeNotificationPlugin();
      final proving = await _startSend(tester, chain: chain, notifications: notifications);
      await _report(tester, proving, EncryptedSendState(phase: EncryptedSendPhase.succeeded, txHashes: ['0xhash']));
      await _tap(tester, SendSheet.doneKey);
      expect(notifications.shown, isEmpty);

      chain.indexedTransfers['0xhash'] = TransferEvent(
        id: 'indexed',
        from: 'qzExit',
        to: 'qzPayee',
        amount: _qtc(250),
        timestamp: DateTime(2026, 11, 22),
        fee: BigInt.zero,
        extrinsicHash: '0xhash',
        blockNumber: 10,
        blockHash: '0xblock',
      );
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();

      expect(notifications.shown.map((n) => (n.title, n.body)), [('Sent 250 QTC', 'From Encrypted Account')]);
    });

    testOnMac('says so when the proving fails', (tester) async {
      final notifications = FakeNotificationPlugin();
      final proving = await _startSend(tester, notifications: notifications);

      await _report(tester, proving, _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it'));
      // More said about the same ending is not another notification.
      await _report(tester, proving, _partWay(EncryptedSendPhase.failed, errorMessage: 'It refused it again'));

      expect(notifications.shown.single.title, 'Send failed');
    });

    testOnMac('knows each transaction of a send as its own from the moment it is handed over', (tester) async {
      final proving = await _startSend(tester, notifications: FakeNotificationPlugin());
      final own = ProviderScope.containerOf(
        tester.element(find.byType(DesktopShell)),
      ).read(ownActivityNotificationsProvider);

      await _report(tester, proving, _partWay(EncryptedSendPhase.running, txHashes: const ['0xfirst']));
      expect(own.isEncryptedSendFromHere('0xfirst'), isTrue, reason: 'while the next batch is still being proved');
      expect(own.isEncryptedSendFromHere('0xsecond'), isFalse);

      await _report(
        tester,
        proving,
        _partWay(
          EncryptedSendPhase.failed,
          errorMessage: 'The network refused it',
          txHashes: const ['0xfirst', '0xsecond'],
        ),
      );
      expect(
        own.isEncryptedSendFromHere('0xsecond'),
        isTrue,
        reason: 'a send that failed paid what it had handed over',
      );
    });

    testOnMac('never keeps a proving alive: closing the sheet still ends it', (tester) async {
      final proving = await _startSend(tester, notifications: FakeNotificationPlugin());
      await _report(tester, proving, _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it'));
      expect(proving.wasDisposed, isFalse);

      await _tap(tester, SendSheet.closeKey);

      expect(proving.wasDisposed, isTrue);
    });
  });

  testOnMac('closing the window leaves a private send being proved running', (tester) async {
    final proving = await _startSend(tester);
    expect(proving.starts, hasLength(1));
    await _report(tester, proving, _partWay(EncryptedSendPhase.running));

    final closing = ProviderScope.containerOf(
      tester.element(find.byType(DesktopShell)),
    ).read(backgroundModeProvider).closeWindow();
    await tester.pump();
    await closing;
    await tester.pumpAndSettle();

    expect(proving.cancels, 0);
    expect(proving.wasDisposed, isFalse);
    expect(find.byKey(SendSheet.stepKey(5)), findsOneWidget);
  });

  group('as work under way', () {
    ProviderContainer container(WidgetTester tester) =>
        ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));

    testOnMac('counts from the press of Send, before anything is recorded, until the approval is declined', (
      tester,
    ) async {
      final answer = Completer<ApprovalResult>();
      await _openSend(tester, approval: FakeUserApproval()..answer = () => answer.future);
      await _fill(tester);
      await _tap(tester, SendSheet.reviewKey);
      expect(container(tester).read(pendingWorkProvider), isFalse);

      await tester.tap(find.byKey(SendSheet.sendKey));
      await tester.pump();
      expect(container(tester).read(pendingWorkProvider), isTrue);

      answer.complete(ApprovalResult.declined);
      await tester.pumpAndSettle();
      expect(container(tester).read(pendingWorkProvider), isFalse);
    });

    testOnMac('still counts once the proving succeeds, with no gap: the chain has yet to show the send', (
      tester,
    ) async {
      final proving = await _startSend(tester, notifications: FakeNotificationPlugin(grants: false));
      await _report(tester, proving, _partWay(EncryptedSendPhase.running));

      proving.report(EncryptedSendState(phase: EncryptedSendPhase.succeeded, txHashes: const ['0xabc']));

      expect(container(tester).read(pendingWorkProvider), isTrue);
      await tester.pumpAndSettle();
      expect(container(tester).read(pendingWorkProvider), isTrue);
    });

    for (final (ending, state) in [
      ('fails', EncryptedSendState(phase: EncryptedSendPhase.failed, errorMessage: 'no')),
      ('is cancelled', EncryptedSendState(phase: EncryptedSendPhase.cancelled)),
      ('goes stale', EncryptedSendState(phase: EncryptedSendPhase.planStale)),
    ]) {
      testOnMac('counts while proving and stopping, until the proving $ending, with no frame needed', (tester) async {
        // Notifications off: one on its way would count as work of its own.
        final proving = await _startSend(tester, notifications: FakeNotificationPlugin(grants: false));
        await _report(tester, proving, _partWay(EncryptedSendPhase.running));
        expect(container(tester).read(pendingWorkProvider), isTrue);
        await _report(tester, proving, _partWay(EncryptedSendPhase.canceling));
        expect(container(tester).read(pendingWorkProvider), isTrue);

        // A closed window draws no frames, so this must not wait for one.
        proving.report(state);

        expect(container(tester).read(pendingWorkProvider), isFalse);
        await tester.pumpAndSettle();
      });
    }

    testOnMac('stops counting when the sheet goes away with the proving under way', (tester) async {
      final proving = await _startSend(tester);
      await _report(tester, proving, _partWay(EncryptedSendPhase.running));
      expect(container(tester).read(pendingWorkProvider), isTrue);

      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();

      expect(container(tester).read(pendingWorkProvider), isFalse);
    });
  });

  group('the form', () {
    testOnMac('opens titled Send for the Encrypted account and says the send is private', (tester) async {
      await _openSend(tester);

      expect(_inSheet(find.text('Send')), findsOneWidget);
      expect(_inSheet(find.text('Encrypted Account')), findsOneWidget);
      final notice = find.byKey(SendSheet.privateNoticeKey);
      expect(find.descendant(of: notice, matching: find.textContaining('Private Send', findRichText: true)), findsOne);
      expect(
        find.descendant(
          of: notice,
          matching: find.textContaining('Hides the link between your account and the recipient', findRichText: true),
        ),
        findsOne,
      );
    });

    testOnMac('in the smallest window the form is whole, its buttons in reach', (tester) async {
      const smallestWindow = Size(960, 640);
      await _openSend(tester, pending: 12, window: smallestWindow);
      await _fill(tester);

      final sheet = tester.getRect(find.byType(ShellSheetView));
      expect(sheet.bottom, lessThanOrEqualTo(smallestWindow.height));
      expect(tester.getRect(find.byKey(SendSheet.reviewKey)).bottom, lessThan(sheet.bottom));
    });

    testOnMac('shows what can be spent, and what is pending beside it only when something is', (tester) async {
      await _openSend(tester, pending: 12);

      expect(_inSheet(find.text('1,250 QTC')), findsOneWidget);
      expect(_inSheet(find.text('Pending')), findsOneWidget);
      expect(_inSheet(find.text('12 QTC')), findsOneWidget);
    });

    testOnMac('says nothing of pending when nothing is', (tester) async {
      await _openSend(tester);

      expect(_inSheet(find.text('Pending')), findsNothing);
    });

    testOnMac('what the send costs is called the transaction fee', (tester) async {
      await _openSend(tester);
      await _fill(tester);

      expect(_inSheet(find.text('TRANSACTION FEE')), findsOneWidget);
      expect(_inSheet(find.text('NETWORK FEE')), findsNothing);
      expect(_inSheet(find.text('0.5 QTC')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    for (final (what, address) in [
      ('the account\'s address', 'qzEncrypted'),
      ('an address it derived', 'qzOwnChange'),
    ]) {
      testOnMac('$what is refused as its own', (tester) async {
        await _openSend(tester, ownAddresses: {'qzOwnChange'});

        await _fill(tester, recipient: address);

        expect(_inSheet(find.text('You can’t send to the account you’re sending from.')), findsOneWidget);
        expect(_canPress(tester, SendSheet.reviewKey), isFalse);
      });
    }

    testOnMac('a single-use NEAR Intents deposit address is refused, with what to do instead', (tester) async {
      await _openSend(tester, oneClick: FakeOneClickService(deposits: {'qzDeposit'}));

      await _fill(tester, recipient: 'qzDeposit');

      expect(_inSheet(find.text(_l10n.encryptedSendNearIntentsDescription)), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('an amount that is not a whole step is said under the field', (tester) async {
      await _openSend(tester);

      await _fill(tester, amount: '250.005');

      expect(_inSheet(find.text('Use steps of 0.01 QTC')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('more than can be sent is said under the field, with the most that can', (tester) async {
      await _openSend(tester);

      await _fill(tester, amount: '2000');

      expect(_inSheet(find.text('More than the 1,249.5 QTC you can send.')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('the maximum is what the deposits leave once the fee is taken', (tester) async {
      await _openSend(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');

      await tester.tap(find.byKey(SendSheet.maxKey));
      await tester.pumpAndSettle();

      expect(_typed(tester, SendSheet.amountFieldKey), '1249.5');
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });
  });

  group('the review', () {
    testOnMac('the row with the lock badge is as tall as the rows without', (tester) async {
      // No price, so the fee's row is a plain line, with no worth under it.
      await _openSend(tester, swaps: FakeSwapService()..listedQuantus = null);
      await _fill(tester);
      await _tap(tester, SendSheet.reviewKey);

      Rect row(String label) =>
          tester.getRect(find.ancestor(of: _inSheet(find.text(label)), matching: find.byType(SummaryRow)).first);
      expect(row('From').height, SummaryRow.height);
      expect(row('Transaction fee').height, SummaryRow.height);
    });

    testOnMac('names the Encrypted account by its lock and its name', (tester) async {
      await _openSend(tester);
      await _fill(tester);

      await _tap(tester, SendSheet.reviewKey);

      final from = find.descendant(of: find.byType(SendSummary), matching: find.byType(AccountLabel));
      expect(from, findsOneWidget);
      expect(find.descendant(of: from, matching: find.text('Encrypted Account')), findsOneWidget);
      expect(find.descendant(of: from, matching: find.byType(EncryptedRingBadge)), findsOneWidget);
      expect(find.descendant(of: from, matching: find.byType(AccountBadge)), findsNothing);
    });

    testOnMac('shows the amount, who is paid, the transaction fee and what leaves the account', (tester) async {
      await _openSend(tester);
      await _fill(tester);

      await _tap(tester, SendSheet.reviewKey);

      expect(_inSheet(find.text('250')), findsOneWidget);
      expect(_inSheet(find.text('qzPayee')), findsOneWidget);
      expect(_inSheet(find.text('Phrase-qzPayee')), findsOneWidget);
      expect(_inSheet(find.text('Encrypted Account')), findsNWidgets(2));
      expect(_inSheet(find.text('Transaction fee')), findsOneWidget);
      expect(_inSheet(find.text('0.5 QTC')), findsOneWidget);
      expect(_inSheet(find.text('You pay')), findsOneWidget);
      expect(_inSheet(find.text('250.5 QTC')), findsOneWidget);
    });

    testOnMac('Send asks for approval, then starts the proving once, with what was reviewed', (tester) async {
      final approval = FakeUserApproval();
      final proving = await _openSend(tester, approval: approval);
      await _fill(tester);
      await _tap(tester, SendSheet.reviewKey);

      await _tap(tester, SendSheet.sendKey);

      expect(approval.reasons, ['Authenticate to confirm transaction']);
      final start = proving.starts.single;
      expect(start.account, encryptedAccount);
      expect(start.amount, _qtc(250));
      expect(start.plan.amountToken, _qtc(250));
      expect(start.recipient, 'qzPayee');
      expect(find.byKey(SendSheet.sendKey), findsNothing);
      expect(find.byKey(SendSheet.stopKey), findsOneWidget);
    });

    testOnMac('a declined approval starts nothing and says so beside the buttons', (tester) async {
      final proving = await _openSend(
        tester,
        approval: FakeUserApproval()..answer = () async => ApprovalResult.declined,
      );
      await _fill(tester);
      await _tap(tester, SendSheet.reviewKey);

      await _tap(tester, SendSheet.sendKey);

      expect(_inSheet(find.text('Authentication required to send')), findsOneWidget);
      expect(proving.starts, isEmpty);
      expect(_canPress(tester, SendSheet.sendKey), isTrue);
    });
  });

  group('the progress', () {
    testOnMac('names the send: the amount, and the whole address over its checkphrase under a label', (tester) async {
      await _startSend(tester);

      expect(_inSheet(find.text('SENDING PRIVATELY')), findsOneWidget);
      expect(_inSheet(find.text('250')), findsOneWidget);
      _expectAddressThenCheckphrase(tester, 'qzPayee');
    });

    testOnMac('says what the amount is worth under it', (tester) async {
      await _startSend(tester);

      final hero = tester.getRect(_inSheet(find.text('250')));
      final worth = tester.getRect(_inSheet(find.text(r'≈ $104.70')));
      expect(worth.top, greaterThan(hero.bottom));
      expect(worth.left, hero.left);
    });

    for (final (ending, state) in [
      ('cancelled', _partWay(EncryptedSendPhase.cancelled)),
      ('failed', _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it')),
    ]) {
      testOnMac('a send that $ending still says what the amount is worth and labels the checkphrase', (tester) async {
        final proving = await _startSend(tester);

        await _report(tester, proving, state);

        final hero = tester.getRect(_inSheet(find.text('250')));
        expect(tester.getRect(_inSheet(find.text(r'≈ $104.70'))).top, greaterThan(hero.bottom));
        _expectAddressThenCheckphrase(tester, 'qzPayee');
      });
    }

    testOnMac('with no price for QTC, the progress says nothing of worth', (tester) async {
      await _startSend(tester, swaps: FakeSwapService()..listedQuantus = null);

      expect(_inSheet(find.text('250')), findsOneWidget);
      expect(_inSheet(find.textContaining('≈')), findsNothing);
    });

    testOnMac('each step is a line: done ones say OK, the running one its count, later ones wait dimmed', (
      tester,
    ) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.running));

      expect(_line(tester, 1).name, 'Preparing');
      expect(_line(tester, 1).status, '[OK]');
      expect(_line(tester, 1).statusColor, _colors.semanticSage);
      expect(_line(tester, 4).name, 'Generate proofs');
      expect(_line(tester, 4).status, '[OK]');
      expect(_line(tester, 5).name, 'Building privacy proof');
      expect(_line(tester, 5).status, '3/8');
      expect(_line(tester, 5).statusColor, _colors.accentFlare);
      expect(_line(tester, 5).isDim, isFalse);
      expect(_line(tester, 6).name, 'Submitting to chain');
      expect(_line(tester, 6).status, isNull);
      expect(_line(tester, 6).isDim, isTrue);
      expect(
        [
          for (final step in [1, 4, 5, 6]) _line(tester, step).isBusy,
        ],
        [false, false, true, false],
      );
    });

    testOnMac('a step that runs without a count is busy, and says so in dots where nothing may turn', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, EncryptedSendState(phase: EncryptedSendPhase.running, currentStep: 1));

      expect(_line(tester, 1).isBusy, isTrue);
      expect(_line(tester, 1).status, isNull);
      expect(_line(tester, 1).statusColor, _colors.accentFlare);
      expect(_line(tester, 1).isDim, isFalse);
      expect(find.descendant(of: find.byKey(SendSheet.stepKey(1)), matching: find.text('...')), findsOneWidget);
    });

    testOnMac('from the press of Send the first step is busy, before the proving has reported anything', (
      tester,
    ) async {
      await _startSend(tester);

      expect(
        [
          for (final step in [1, 4, 5, 6]) _line(tester, step).isBusy,
        ],
        [true, false, false, false],
      );
      expect(_line(tester, 1).isDim, isFalse);
      expect(_line(tester, 4).isDim, isTrue);
    });

    testOnMac('the running step turns a spinner after its count, and the first step one of its own', (tester) async {
      final proving = await _startSend(tester, reduceMotion: false);
      await tester.pump(TerminalLine.busyTurn ~/ 2);

      final first = _face(tester, 1);
      await tester.pump(TerminalLine.busyTurn);

      expect(first, isNotNull);
      expect(_face(tester, 1), isNot(first));

      proving.report(_partWay(EncryptedSendPhase.running));
      await tester.pump();
      await tester.pump(TerminalLine.busyTurn ~/ 2);

      expect(_face(tester, 1), isNull);
      final line = find.byKey(SendSheet.stepKey(5));
      final count = tester.getRect(find.descendant(of: line, matching: find.text('3/8')));
      final face = _face(tester, 5)!;
      expect(count.right, lessThan(tester.getRect(find.descendant(of: line, matching: find.text(face))).left));

      await tester.pump(TerminalLine.busyTurn);

      expect(_face(tester, 5), isNot(face));
      expect(tester.getRect(find.descendant(of: line, matching: find.text('3/8'))), count);
    });

    testOnMac('a step stays busy while a cancel is stopping the work, and no longer once it stopped or failed', (
      tester,
    ) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.canceling));
      expect(_line(tester, 5).isBusy, isTrue);

      await _report(tester, proving, _partWay(EncryptedSendPhase.cancelled));
      expect([
        for (final step in [1, 4, 5, 6]) _line(tester, step).isBusy,
      ], everyElement(isFalse));

      await _report(tester, proving, _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it'));
      expect([
        for (final step in [1, 4, 5, 6]) _line(tester, step).isBusy,
      ], everyElement(isFalse));
    });

    testOnMac('in the smallest window the turning spinner pushes nothing out of the sheet', (tester) async {
      const smallestWindow = Size(960, 640);
      final proving = await _startSend(tester, window: smallestWindow, reduceMotion: false);

      proving.report(_partWay(EncryptedSendPhase.running));
      await tester.pump();
      await tester.pump(TerminalLine.busyTurn * 3);

      final sheet = tester.getRect(find.byType(ShellSheetView));
      expect(_face(tester, 5), isNotNull);
      expect(sheet.bottom, lessThanOrEqualTo(smallestWindow.height));
      expect(tester.getRect(find.byKey(SendSheet.stopKey)).bottom, lessThan(sheet.bottom));
      expect(tester.getRect(find.byKey(SendSheet.stepKey(5))).right, lessThanOrEqualTo(sheet.right));
    });

    testOnMac('in the smallest window, the info button beside CHECKPHRASE explains the phrase in Send\'s wording', (
      tester,
    ) async {
      final proving = await _startSend(tester, window: const Size(960, 640));

      await _report(tester, proving, _partWay(EncryptedSendPhase.running));

      await expectSendCheckphraseInfo(tester, 'Phrase-qzPayee');
    });

    testOnMac('the proving is kept alive while the sheet shows it', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.running));
      await tester.pump(const Duration(seconds: 30));

      expect(proving.wasDisposed, isFalse);
    });

    testOnMac('while it runs it says to keep the app open, and nothing but Cancel leaves it', (tester) async {
      final proving = await _startSend(tester);
      await _report(tester, proving, _partWay(EncryptedSendPhase.running));

      expect(_inSheet(find.text(_l10n.encryptedSendProgressFooter)), findsOneWidget);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.tap(find.byKey(ShellSheetHeader.closeGlyphKey));
      await tester.pump();
      await tester.tapAt(const Offset(1190, 790));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      expect(find.byKey(SendSheet.stopKey), findsOneWidget);
      expect(find.byKey(ShellSheetHeader.backKey), findsNothing);
      expect(proving.cancels, 0);

      await tester.tap(find.byKey(SendSheet.stopKey));
      await tester.pump();

      expect(proving.cancels, 1);
      expect(_button(tester, SendSheet.stopKey).isDisabled, isTrue);
      expect(_inSheet(find.text('Canceling...')), findsOneWidget);
      expect(_inSheet(find.text(_l10n.encryptedSendProgressFooter)), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ShellSheetView), findsOneWidget);
    });

    testOnMac('cancelled before anything was sent: the line it stopped at says so, and the funds are safe', (
      tester,
    ) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.cancelled));

      expect(_inSheet(find.text('SEND CANCELLED')), findsOneWidget);
      expect(_line(tester, 4).status, '[OK]');
      expect(_line(tester, 5).status, '[STOPPED]');
      expect(_line(tester, 5).statusColor, _colors.semanticSand);
      expect(_line(tester, 6).status, isNull);
      expect(_inSheet(find.text('Your funds are safe')), findsOneWidget);
      expect(_inSheet(find.text('Still in Encrypted Account. Nothing left your wallet.')), findsOneWidget);
      expect(find.byKey(SendSheet.stopKey), findsNothing);

      await _tap(tester, SendSheet.closeKey);

      expect(find.byType(ShellSheetView), findsNothing);
    });

    testOnMac('cancelled after part was sent: it says how much went out', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.cancelled, submitted: _qtc(100)));

      expect(_inSheet(find.text(_l10n.encryptedSendCancelledPartial('100 QTC'))), findsOneWidget);
      expect(_inSheet(find.text('Your funds are safe')), findsNothing);
      expect(find.byKey(SendSheet.closeKey), findsOneWidget);
    });

    testOnMac('what ended it fades its edges', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it'));

      expectScrollingFades(tester, find.byType(ShellSheetView));
    });

    testOnMac('failed: the line it failed at says so, with what went wrong and no way to try again', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it'));

      expect(_inSheet(find.text('SEND FAILED')), findsOneWidget);
      expect(_line(tester, 5).status, '[FAILED]');
      expect(_line(tester, 5).statusColor, _colors.semanticEmber);
      expect(_inSheet(find.text('The network refused it')), findsOneWidget);
      expect(find.byKey(SendSheet.sendKey), findsNothing);
      expect(find.byKey(SendSheet.backKey), findsNothing);
      expect(find.byKey(ShellSheetHeader.backKey), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(ShellSheetView), findsNothing);
    });

    testOnMac('in the smallest window, a failure however long leaves Close in the sheet', (tester) async {
      const smallestWindow = Size(960, 640);
      final proving = await _startSend(tester, window: smallestWindow);

      await _report(
        tester,
        proving,
        _partWay(EncryptedSendPhase.failed, errorMessage: 'The network refused it. ' * 60),
      );

      final sheet = tester.getRect(find.byType(ShellSheetView));
      expect(sheet.bottom, lessThanOrEqualTo(smallestWindow.height));
      expect(tester.getRect(find.byKey(SendSheet.closeKey)).bottom, lessThan(sheet.bottom));

      await _tap(tester, SendSheet.closeKey);

      expect(find.byType(ShellSheetView), findsNothing);
    });

    testOnMac('a balance that changed under the review fails the send before any step ran', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, EncryptedSendState(phase: EncryptedSendPhase.planStale));

      expect(_inSheet(find.text('SEND FAILED')), findsOneWidget);
      expect(_inSheet(find.text(_l10n.encryptedSendPlanStale)), findsOneWidget);
      for (final step in [1, 4, 5, 6]) {
        expect(_line(tester, step).status, isNull);
      }
      expect(find.byKey(SendSheet.closeKey), findsOneWidget);
    });
  });

  group('the receipt', () {
    testOnMac('says what was sent and what it cost', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.succeeded, txHashes: const ['0xproof']));

      expect(_inSheet(find.text('SUBMITTED')), findsOneWidget);
      expect(_inSheet(find.text('250 QTC sent')), findsOneWidget);
      expect(_inSheet(find.text(r'≈ $104.70 · On its way')), findsOneWidget);
      expect(_inSheet(find.text('qzPayee')), findsOneWidget);
      expect(_inSheet(find.text('Transaction fee')), findsOneWidget);
      expect(_inSheet(find.text('0.5 QTC')), findsOneWidget);
      expect(_inSheet(find.text('You paid')), findsOneWidget);
      expect(_inSheet(find.text('250.5 QTC')), findsOneWidget);
      expect(find.byKey(SendSheet.stopKey), findsNothing);

      await _tap(tester, SendSheet.doneKey);

      expect(find.byType(ShellSheetView), findsNothing);
    });

    testOnMac('a send that was one transaction opens and shares its page, as a transparent send does', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.succeeded, txHashes: const ['0xproof']));

      expect(find.byKey(SendSheet.transactionKey(0)), findsNothing);
      final share = tester.getRect(find.byKey(SendSheet.shareKey));
      expect(share.left, greaterThan(tester.getRect(find.byKey(SendSheet.explorerKey)).right));

      await _tap(tester, SendSheet.explorerKey);
      await _tap(tester, SendSheet.shareKey);

      expect(_opened, [Uri.parse(_wormholePage('0xproof'))]);
      expect(_shared, [(_wormholePage('0xproof'), share)]);
    });

    testOnMac('what was paid stands as far below its hairline as above the list of transactions', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.succeeded, txHashes: const ['0xa', '0xb', '0xc']));

      final total = find.byType(SendTotal);
      final totalRect = tester.getRect(total);
      // A line's first line is as tall as a row's badge, its text centred on it.
      final middle = tester.getCenter(find.descendant(of: total, matching: find.byType(FigureText))).dy;
      final rules = [
        for (final rule in _inSheet(find.byType(MenuDivider)).evaluate())
          if (rule.renderObject case final RenderBox box) box.localToGlobal(Offset.zero) & box.size,
      ];
      final above = rules.singleWhere((rule) => rule.top >= totalRect.top && rule.bottom <= middle);
      final below = rules.where((rule) => rule.top >= totalRect.bottom).reduce((a, b) => a.top < b.top ? a : b);
      // What it is worth hangs under the figure.
      final worth = tester.getRect(find.descendant(of: total, matching: find.textContaining(r'$')));
      expect(worth.top, greaterThan(middle));
      expect(
        below.top - worth.bottom,
        moreOrLessEquals(middle - SummaryRow.firstLine / 2 - above.bottom, epsilon: 0.5),
      );
    });

    testOnMac('the list of its transactions fades its edges', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.succeeded, txHashes: const ['0xa', '0xb', '0xc']));

      expectScrollingFades(tester, find.byType(ShellSheetView));
    });

    testOnMac('a send that took several transactions lists each with its own page, and shares them all', (
      tester,
    ) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.succeeded, txHashes: const ['0xa', '0xb', '0xc']));

      expect(find.byKey(SendSheet.explorerKey), findsNothing);
      for (final (index, name) in ['Transaction 1 of 3', 'Transaction 2 of 3', 'Transaction 3 of 3'].indexed) {
        final row = find.byKey(SendSheet.transactionKey(index));
        expect(find.descendant(of: row, matching: find.text(name)), findsOneWidget);
        expect(find.descendant(of: row, matching: find.text('View in Explorer')), findsOneWidget);
      }
      expect(
        tester.getRect(find.byKey(SendSheet.transactionKey(0))).bottom,
        lessThanOrEqualTo(tester.getRect(find.byKey(SendSheet.transactionKey(1))).top),
      );

      await tester.tap(
        find.descendant(of: find.byKey(SendSheet.transactionKey(1)), matching: find.byType(ToolbarAction)),
      );
      await tester.pumpAndSettle();
      await _tap(tester, SendSheet.shareKey);

      expect(_opened, [Uri.parse(_wormholePage('0xb'))]);
      expect(_shared.single.$1, [_wormholePage('0xa'), _wormholePage('0xb'), _wormholePage('0xc')].join('\n'));
    });

    testOnWindowsAndLinux('there is no Share where the system has no share picker', (tester) async {
      final proving = await _startSend(tester);

      await _report(tester, proving, _partWay(EncryptedSendPhase.succeeded, txHashes: const ['0xproof']));

      expect(find.byKey(SendSheet.explorerKey), findsOneWidget);
      expect(find.byKey(SendSheet.shareKey), findsNothing);
    });

    testOnMac('in the smallest window, however many transactions it took, Done stays in the sheet', (tester) async {
      const smallestWindow = Size(960, 640);
      final proving = await _startSend(tester, window: smallestWindow);

      await _report(
        tester,
        proving,
        _partWay(EncryptedSendPhase.succeeded, txHashes: [for (var i = 0; i < 12; i++) '0x$i']),
      );

      final sheet = tester.getRect(find.byType(ShellSheetView));
      expect(sheet.bottom, lessThanOrEqualTo(smallestWindow.height));
      expect(tester.getRect(find.byKey(SendSheet.doneKey)).bottom, lessThan(sheet.bottom));
      expect(tester.getRect(find.byKey(SendSheet.shareKey)).bottom, lessThan(sheet.bottom));

      await _tap(tester, SendSheet.doneKey);

      expect(find.byType(ShellSheetView), findsNothing);
    });
  });
}
