import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show SemanticsAction, SemanticsActionEvent;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/share_service.dart';
import 'package:quantus_desktop_wallet/ui/components/balance_card.dart';
import 'package:quantus_desktop_wallet/ui/components/checkphrase_info.dart';
import 'package:quantus_desktop_wallet/ui/components/copy_action.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/receive/receive_details.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

import '../../fakes.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

Finder _inDetails(Finder matching) => find.descendant(of: find.byType(ReceiveDetails), matching: matching);

Finder _action(Key key) => find.byKey(key);

/// What was shared, and from where.
final _shared = <(String, Rect?)>[];

/// The encrypted account's state as the network last gave it: its next
/// deposit address is at [EncryptedAccountState.nextIndex].
final _encryptedStates = <int, EncryptedAccountState>{};

EncryptedAccountState _stateAt(int nextIndex) {
  final empty = emptyEncryptedState(0);
  return EncryptedAccountState(
    accountId: empty.accountId,
    ownAddresses: empty.ownAddresses,
    received: empty.received,
    spends: empty.spends,
    utxos: empty.utxos,
    pendingChangeToken: empty.pendingChangeToken,
    nextIndex: nextIndex,
    nextChangeIndex: empty.nextChangeIndex,
  );
}

/// Home with [active] the active account. The encrypted account's next
/// deposit address comes from [depositAddress]; its state, while
/// [holdState] is not complete, is still being loaded.
Future<void> _openHome(
  WidgetTester tester,
  DisplayAccount active, {
  Future<String> Function()? depositAddress,
  Completer<void>? holdState,
  bool settle = true,
}) async {
  _shared.clear();
  _encryptedStates
    ..clear()
    ..[0] = _stateAt(0);
  await pumpShell(
    tester,
    overrides: [
      ...shellOverrides(
        accounts: const [mainAccount, savingsAccount, encryptedAccount],
        settings: FakeSettingsService(activeAccount: active),
        balances: oneTokenEach,
        encryptedBalances: {0: oneToken},
        // Read at each build: a test changes what it holds.
        encryptedStates: _encryptedStates,
        depositAddress: (walletIndex) {
          // Not expect or fail: this may run inside a pump.
          if (walletIndex != 0) throw StateError('a deposit address of wallet $walletIndex');
          if (depositAddress == null) throw StateError('no deposit address expected');
          return depositAddress();
        },
        holdEncryptedState: holdState == null ? null : () => holdState,
      ),
      shareTextProvider.overrideWithValue((text, {origin}) async => _shared.add((text, origin))),
    ],
    settle: settle,
  );
  // Never settles while a spinner turns: enough frames for the wallet to load.
  if (!settle) {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));

/// The network says the encrypted account's next deposit address is now at
/// [nextIndex], as it does once the one shown has been paid.
Future<void> _encryptedStateMovesTo(WidgetTester tester, int nextIndex) async {
  _encryptedStates[0] = _stateAt(nextIndex);
  _container(tester).invalidate(encryptedStateProvider(0));
  await tester.pump();
  await tester.pump();
}

/// What the app put on the clipboard last.
String? _clipboard;

void _recordClipboard(WidgetTester tester) {
  _clipboard = null;
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') _clipboard = (call.arguments as Map)['text'] as String?;
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

String _label(WidgetTester tester, Key key) => tester.widget<ToolbarAction>(_action(key)).label;

void main() {
  testOnMac('Home shows the account\'s QR code, its address unbroken, the checkphrase and the footnote', (
    tester,
  ) async {
    await _openHome(tester, const RegularAccount(mainAccount));

    expect(find.descendant(of: find.byType(BalanceCard), matching: find.byType(ReceiveDetails)), findsOne);
    expect(tester.widget<QuantusQr>(_inDetails(find.byType(QuantusQr))).accountId, 'qzMain');
    expect(_inDetails(find.text('YOUR ADDRESS')), findsOneWidget);
    final address = tester.widget<Text>(_inDetails(find.text('qzMain')));
    expect(address.overflow, isNot(TextOverflow.ellipsis));
    expect(address.maxLines, isNull);
    expect(_inDetails(find.text('CHECKPHRASE')), findsOneWidget);
    expect(_inDetails(find.text('Phrase-qzMain')), findsOneWidget);
    expect(_inDetails(find.text(_l10n.receiveCheckphraseFootnote)), findsOneWidget);
    expect(find.byKey(ReceiveDetails.encryptedNoticeKey), findsNothing);
  });

  testOnMac('Copy beside the address copies it, and says Copied for two seconds', (tester) async {
    _recordClipboard(tester);
    await _openHome(tester, const RegularAccount(mainAccount));

    await tester.tap(_action(ReceiveDetails.copyAddressKey));
    await tester.pump();

    expect(_clipboard, 'qzMain');
    expect(_label(tester, ReceiveDetails.copyAddressKey), 'Copied');

    await tester.pump(const Duration(seconds: 2));

    expect(_label(tester, ReceiveDetails.copyAddressKey), 'Copy');
  });

  testOnMac('Copy beside the checkphrase copies the checkphrase', (tester) async {
    _recordClipboard(tester);
    await _openHome(tester, const RegularAccount(mainAccount));

    await tester.tap(_action(ReceiveDetails.copyCheckphraseKey));
    await tester.pump();

    expect(_clipboard, 'Phrase-qzMain');
    expect(_label(tester, ReceiveDetails.copyCheckphraseKey), 'Copied');
    await tester.pump(const Duration(seconds: 2));
  });

  testOnMac('the info icon after CHECKPHRASE explains it with this address\'s phrase and Receive\'s advice', (
    tester,
  ) async {
    final phrase = Completer<String?>();
    await _openHome(tester, const RegularAccount(mainAccount));
    useFakeCheckphrases((address) => phrase.future);
    // Another account, whose phrase is still being looked up: no icon yet.
    await tester.tap(find.descendant(of: find.byType(Sidebar), matching: find.text('Savings')));
    await tester.pump();
    await tester.pump();
    expect(_inDetails(find.byType(CheckphraseInfoButton)), findsNothing);

    phrase.complete('Phrase-qzSavings');
    await tester.pumpAndSettle();
    final icon = _inDetails(find.byType(CheckphraseInfoButton));
    expect(icon, findsOne);
    final label = tester.getRect(_inDetails(find.text('CHECKPHRASE')));
    expect(tester.getRect(icon).left, greaterThanOrEqualTo(label.right));
    expect(tester.getRect(icon).center.dy, moreOrLessEquals(label.center.dy, epsilon: 1));

    await tester.tap(icon);
    await tester.pumpAndSettle();

    final dialog = find.byType(CheckphraseInfoDialog);
    expect(find.descendant(of: dialog, matching: find.text('Phrase-qzSavings')), findsOne);
    expect(find.descendant(of: dialog, matching: find.text(_l10n.desktopCheckphraseInfoBody)), findsOne);
    expect(find.descendant(of: dialog, matching: find.text(_l10n.desktopCheckphraseInfoAdvice)), findsOne);
  });

  testOnMac('the encrypted account is paid at its next deposit address, and says why it changes', (tester) async {
    _recordClipboard(tester);
    await _openHome(tester, const RegularAccount(encryptedAccount), depositAddress: () async => 'qzDeposit7');

    expect(_inDetails(find.text('DEPOSIT ADDRESS')), findsOneWidget);
    expect(_inDetails(find.text('qzDeposit7')), findsOneWidget);
    expect(tester.widget<QuantusQr>(_inDetails(find.byType(QuantusQr))).accountId, 'qzDeposit7');
    expect(_inDetails(find.text('Phrase-qzDeposit7')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(ReceiveDetails.encryptedNoticeKey),
        matching: find.text(_l10n.desktopReceiveEncryptedNotice),
      ),
      findsOneWidget,
    );

    await tester.tap(_action(ReceiveDetails.copyAddressKey));
    await tester.pump();

    expect(_clipboard, 'qzDeposit7');
    await tester.pump(const Duration(seconds: 2));
  });

  testOnMac('once the deposit address shown has been paid, the next one is shown, with its phrase and QR code', (
    tester,
  ) async {
    var next = 'qzDeposit7';
    var reads = 0;
    await _openHome(
      tester,
      const RegularAccount(encryptedAccount),
      depositAddress: () async {
        reads++;
        return next;
      },
    );
    expect(_inDetails(find.text('qzDeposit7')), findsOneWidget);
    final readsAtFirst = reads;

    // A new state that has not moved on asks for nothing.
    await _encryptedStateMovesTo(tester, 0);
    await tester.pumpAndSettle();
    expect(reads, readsAtFirst);

    next = 'qzDeposit8';
    await _encryptedStateMovesTo(tester, 1);
    await tester.pumpAndSettle();

    expect(_inDetails(find.text('qzDeposit8')), findsOneWidget);
    expect(_inDetails(find.text('Phrase-qzDeposit8')), findsOneWidget);
    expect(tester.widget<QuantusQr>(_inDetails(find.byType(QuantusQr))).accountId, 'qzDeposit8');
    expect(_inDetails(find.text('qzDeposit7')), findsNothing);
  });

  testOnMac('a deposit address shown before the account first loads is worked out again once it has: it may be paid', (
    tester,
  ) async {
    final firstLoad = Completer<void>();
    var next = 'qzAlreadyPaid';
    var reads = 0;
    await _openHome(
      tester,
      const RegularAccount(encryptedAccount),
      depositAddress: () async {
        reads++;
        return next;
      },
      holdState: firstLoad,
      settle: false,
    );
    // The address saved last, before the account's load has looked for deposits.
    expect(_inDetails(find.text('qzAlreadyPaid')), findsOneWidget);
    final readsAtFirst = reads;

    // The load finds that address paid and moves the account on.
    next = 'qzFreshDeposit';
    _encryptedStates[0] = _stateAt(1);
    firstLoad.complete();
    await tester.pumpAndSettle();

    expect(_inDetails(find.text('qzFreshDeposit')), findsOneWidget);
    expect(tester.widget<QuantusQr>(_inDetails(find.byType(QuantusQr))).accountId, 'qzFreshDeposit');
    expect(_inDetails(find.text('qzAlreadyPaid')), findsNothing, reason: 'the paid address is not to be paid again');
    expect(reads, readsAtFirst + 1);
  });

  testOnMac('while the next deposit address is worked out, the one shown stays, with no spinner', (tester) async {
    var next = Future.value('qzDeposit7');
    await _openHome(tester, const RegularAccount(encryptedAccount), depositAddress: () => next);

    final derived = Completer<String>();
    next = derived.future;
    await _encryptedStateMovesTo(tester, 1);

    expect(_inDetails(find.text('qzDeposit7')), findsOneWidget);
    expect(_inDetails(find.byType(Loader)), findsNothing);

    derived.complete('qzDeposit8');
    await tester.pumpAndSettle();

    expect(_inDetails(find.text('qzDeposit8')), findsOneWidget);
  });

  testOnMac('a spinner holds the place of the deposit address while it is first worked out', (tester) async {
    final derived = Completer<String>();
    await _openHome(
      tester,
      const RegularAccount(encryptedAccount),
      depositAddress: () => derived.future,
      settle: false,
    );

    expect(_inDetails(find.byType(Loader)), findsOneWidget);
    expect(_inDetails(find.byType(QuantusQr)), findsNothing);

    derived.complete('qzDeposit7');
    await tester.pumpAndSettle();

    expect(_inDetails(find.byType(Loader)), findsNothing);
    expect(_inDetails(find.text('qzDeposit7')), findsOneWidget);
  });

  testOnMac('a deposit address that cannot be worked out is reported in the panel', (tester) async {
    await _openHome(
      tester,
      const RegularAccount(encryptedAccount),
      depositAddress: () async => throw StateError('keychain is locked'),
    );

    expect(_inDetails(find.text('Error loading account data: Bad state: keychain is locked')), findsOneWidget);
    expect(_inDetails(find.byType(QuantusQr)), findsNothing);
    expect(find.byKey(ReceiveDetails.copyAddressKey), findsNothing);
  });

  testOnMac('a next deposit address that cannot be worked out is reported in place of the paid one', (tester) async {
    Future<String> Function() next = () async => 'qzDeposit7';
    await _openHome(tester, const RegularAccount(encryptedAccount), depositAddress: () => next());

    next = () async => throw StateError('keychain is locked');
    await _encryptedStateMovesTo(tester, 1);
    await tester.pumpAndSettle();

    expect(_inDetails(find.text('Error loading account data: Bad state: keychain is locked')), findsOneWidget);
    expect(_inDetails(find.text('qzDeposit7')), findsNothing, reason: 'the paid address is not to be paid again');
    expect(_inDetails(find.byType(QuantusQr)), findsNothing);
    expect(find.byKey(ReceiveDetails.copyAddressKey), findsNothing);
  });

  testOnMac('a next deposit address that could not be worked out is worked out again when the account refreshes', (
    tester,
  ) async {
    Future<String> Function() next = () async => 'qzDeposit7';
    await _openHome(tester, const RegularAccount(encryptedAccount), depositAddress: () => next());
    next = () async => throw StateError('keychain is locked');
    await _encryptedStateMovesTo(tester, 1);
    await tester.pumpAndSettle();
    expect(_inDetails(find.text('Error loading account data: Bad state: keychain is locked')), findsOneWidget);

    // The keychain opens again; a refresh finds the account where it was.
    next = () async => 'qzDeposit8';
    await _encryptedStateMovesTo(tester, 1);
    await tester.pumpAndSettle();

    expect(_inDetails(find.text('qzDeposit8')), findsOneWidget);
    expect(tester.widget<QuantusQr>(_inDetails(find.byType(QuantusQr))).accountId, 'qzDeposit8');
    expect(_inDetails(find.textContaining('keychain is locked')), findsNothing);
    expect(_inDetails(find.text('qzDeposit7')), findsNothing, reason: 'the paid address is not to be paid again');
  });

  testOnMac('the paid address\'s phrase, come after the next address is known, is not offered with the next', (
    tester,
  ) async {
    final first = Completer<String>();
    var next = first.future;
    await _openHome(tester, const RegularAccount(encryptedAccount), depositAddress: () => next, settle: false);
    final paidPhrase = Completer<String?>();
    final nextPhrase = Completer<String?>();
    useFakeCheckphrases(
      (address) => switch (address) {
        'qzDeposit7' => paidPhrase.future,
        'qzDeposit8' => nextPhrase.future,
        _ => fakeCheckphrase(address),
      },
    );
    first.complete('qzDeposit7');
    await tester.pump();
    await tester.pump();
    expect(_inDetails(find.text('qzDeposit7')), findsOneWidget);

    // The next address is worked out; before Home draws it, the paid
    // address's phrase comes in.
    next = Future.value('qzDeposit8');
    _encryptedStates[0] = _stateAt(1);
    _container(tester).invalidate(encryptedStateProvider(0));
    await tester.idle();
    await tester.idle();
    paidPhrase.complete('Phrase-qzDeposit7');
    await tester.idle();
    // The next address's phrase cannot be looked up.
    await tester.pump();
    nextPhrase.complete(null);
    await tester.pumpAndSettle();

    expect(_inDetails(find.text('qzDeposit8')), findsOneWidget);
    final copy = find.ancestor(of: find.byKey(ReceiveDetails.copyCheckphraseKey), matching: find.byType(CopyAction));
    expect(tester.widget<CopyAction>(copy).text, isNull);
    expect(_inDetails(find.byType(CheckphraseInfoButton)), findsNothing);
  });

  testOnMac('Share hands the address to the system share picker, from the Share button', (tester) async {
    await _openHome(tester, const RegularAccount(mainAccount));

    await tester.tap(_action(ReceiveDetails.shareKey));
    await tester.pump();

    expect(_shared.map((share) => share.$1), ['qzMain']);
    expect(_shared.single.$2, tester.getRect(_action(ReceiveDetails.shareKey)));
  });

  testOnWindowsAndLinux('there is no Share where the system has no share picker', (tester) async {
    await _openHome(tester, const RegularAccount(mainAccount));

    expect(find.byKey(ReceiveDetails.shareKey), findsNothing);
    expect(find.byKey(ReceiveDetails.copyAddressKey), findsOneWidget);
  });

  testOnMac('a screen reader can press Copy, Share and the checkphrase\'s info icon', (tester) async {
    final semantics = tester.ensureSemantics();
    _recordClipboard(tester);
    await _openHome(tester, const RegularAccount(mainAccount));
    void press(Finder action) => tester.binding.performSemanticsAction(
      SemanticsActionEvent(
        type: SemanticsAction.tap,
        viewId: tester.view.viewId,
        nodeId: tester.getSemantics(action).id,
      ),
    );

    press(_action(ReceiveDetails.copyAddressKey));
    press(_action(ReceiveDetails.shareKey));
    await tester.pump();

    expect(_clipboard, 'qzMain');
    expect(_shared.map((share) => share.$1), ['qzMain']);

    press(_inDetails(find.descendant(of: find.byType(CheckphraseInfoButton), matching: find.byType(ToolbarAction))));
    await tester.pumpAndSettle();
    expect(find.byType(CheckphraseInfoDialog), findsOne);
    semantics.dispose();
  });

  testOnMac('switching to another account shows that account\'s address', (tester) async {
    await _openHome(tester, const RegularAccount(mainAccount));

    await tester.tap(find.descendant(of: find.byType(Sidebar), matching: find.text('Savings')));
    await tester.pumpAndSettle();

    expect(_inDetails(find.text('qzSavings')), findsOneWidget);
    expect(_inDetails(find.text('Phrase-qzSavings')), findsOneWidget);
    expect(tester.widget<QuantusQr>(_inDetails(find.byType(QuantusQr))).accountId, 'qzSavings');
    expect(_inDetails(find.text('qzMain')), findsNothing);
  });

  testOnMac('each Copy ends at the panel\'s inner right edge', (tester) async {
    await _openHome(tester, const RegularAccount(mainAccount));
    final panel = tester.getRect(find.descendant(of: find.byType(BalanceCard), matching: find.byType(Panel)));
    final contentRight = panel.right - ReceiveDetails.padding.right;

    for (final key in [ReceiveDetails.copyAddressKey, ReceiveDetails.copyCheckphraseKey]) {
      final label = find.descendant(of: find.byKey(key), matching: find.text('Copy'));
      expect(tester.getRect(label).right, moreOrLessEquals(contentRight, epsilon: 0.5), reason: '$key');
    }
  });
}
