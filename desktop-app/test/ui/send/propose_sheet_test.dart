import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/services/share_service.dart';
import 'package:quantus_desktop_wallet/ui/components/account_label.dart';
import 'package:quantus_desktop_wallet/ui/components/approval_marks.dart';
import 'package:quantus_desktop_wallet/ui/components/pop_up_button.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_scaffold.dart';
import 'package:quantus_desktop_wallet/ui/components/summary_row.dart';
import 'package:quantus_desktop_wallet/ui/components/terminal_line.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/keystone/keystone_signing_view.dart';
import 'package:quantus_desktop_wallet/ui/send/send_sheet.dart';
import 'package:quantus_desktop_wallet/ui/send/send_summary.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_toolbar.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_desktop_wallet/ui/shell/sidebar.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/multisig_proposal_confirmations_provider.dart';
import 'package:wallet_core/providers/pending_multisig_proposals_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/send/send_strategy.dart';
import 'package:wallet_core/services/user_approval.dart';

import '../../fakes.dart';
import '../components/expect_scrolling_fades.dart';
import '../components/expect_sheet_frame.dart';
import 'expect_send_checkphrase_info.dart';

/// A multisig of three signers that needs two of them, of which Main, an
/// account of this wallet, is one.
final _team = MultisigAccount(
  name: 'Team',
  accountId: 'qzTeam',
  signers: const ['qzMain', 'qzOther', 'qzThird'],
  threshold: 2,
  nonce: BigInt.zero,
  myMemberAccountId: 'qzMain',
);

/// [tokens] in the chain's smallest unit; ten-thousandths of a token are exact.
BigInt _qtc(num tokens) => BigInt.from((tokens * 10000).round()) * oneToken ~/ BigInt.from(10000);

Finder _inSheet(Finder matching) => find.descendant(of: find.byType(ShellSheetView), matching: matching);

Finder _toolbarPropose() =>
    find.descendant(of: find.byType(AccountToolbar), matching: find.widgetWithText(ToolbarAction, 'Propose'));

Finder _editable(Key field) => find.descendant(of: find.byKey(field), matching: find.byType(EditableText));

String _typed(WidgetTester tester, Key field) => tester.widget<EditableText>(_editable(field)).controller.text;

bool _canPress(WidgetTester tester, Key key) {
  final button = tester.widget<SheetButton>(find.byKey(key));
  return !button.isDisabled && !button.isLoading;
}

/// The label of [account] on the same line as [text].
Finder _accountBeside(WidgetTester tester, String text, String account) {
  final line = tester.getCenter(_inSheet(find.text(text))).dy;
  return find.byElementPredicate((element) {
    final widget = element.widget;
    if (widget is! AccountLabel || widget.account.name != account) return false;
    final box = element.renderObject! as RenderBox;
    return (box.localToGlobal(box.size.center(Offset.zero)).dy - line).abs() <= 2;
  }, description: 'the label of $account beside "$text"');
}

/// The URLs handed to the browser.
final _opened = <Uri>[];

/// What was handed to the system's share picker.
final _shared = <String>[];

const _smallestWindow = Size(960, 640);

/// What Main, the member's account, holds on the chain as the test stands.
late BigInt _mainHolds;

List<Override> _overrides({
  required MultisigAccount multisig,
  FakeSendChain? chain,
  FakeUserApproval? approval,
  num teamHolds = 4800,
  num mainHolds = 1250,
  Account member = mainAccount,
  List<Account> extra = const [],
  FakeSwapService? swaps,
}) {
  _mainHolds = _qtc(mainHolds);
  final others = {
    'qzTeam': _qtc(teamHolds),
    'qzSavings': oneToken,
    'qzVault': oneToken,
    for (final account in extra) account.accountId: oneToken,
  };
  return [
    ...shellOverrides(
      accounts: [member, savingsAccount, vaultAccount, ...extra],
      settings: FakeSettingsService(activeAccount: MultisigDisplayAccount(multisig), multisigs: [multisig]),
      balanceOf: (accountId) async =>
          accountId == 'qzMain' ? _mainHolds : others[accountId] ?? (throw StateError('no balance set for $accountId')),
      approval: approval,
      chain: chain,
      swaps: swaps,
    ),
    openExternalUrlProvider.overrideWithValue((url) async => _opened.add(url)),
    shareTextProvider.overrideWithValue((text, {origin}) async => _shared.add(text)),
  ];
}

/// Main comes to hold [tokens] on the chain, and the wallet reads it again.
Future<void> _setMainHolds(WidgetTester tester, num tokens) async {
  _mainHolds = _qtc(tokens);
  ProviderScope.containerOf(tester.element(find.byType(ShellSheetView))).invalidate(balanceProviderFamily('qzMain'));
  await tester.pumpAndSettle();
}

/// Opens the wallet on the multisig and presses Propose in the toolbar.
/// [member] stands for Main as the multisig's member in this wallet.
Future<FakeSendChain> _openPropose(
  WidgetTester tester, {
  FakeSendChain? chain,
  FakeUserApproval? approval,
  num teamHolds = 4800,
  num mainHolds = 1250,
  Size? window,
  MultisigAccount? multisig,
  Account member = mainAccount,
  List<Account> extra = const [],
  FakeSwapService? swaps,
}) async {
  _opened.clear();
  _shared.clear();
  chain ??= FakeSendChain();
  await pumpShell(
    tester,
    overrides: _overrides(
      multisig: multisig ?? _team,
      chain: chain,
      approval: approval,
      teamHolds: teamHolds,
      mainHolds: mainHolds,
      member: member,
      extra: extra,
      swaps: swaps,
    ),
  );
  if (window != null) {
    tester.view.physicalSize = window;
    await tester.pumpAndSettle();
  }
  await tester.tap(_toolbarPropose());
  await tester.pumpAndSettle();
  return chain;
}

Future<void> _type(WidgetTester tester, Key field, String text) async {
  await tester.enterText(_editable(field), text);
  await tester.pumpAndSettle();
}

Future<void> _fill(WidgetTester tester, {String recipient = 'qzPayee', String amount = '250'}) async {
  await _type(tester, SendSheet.addressFieldKey, recipient);
  await _type(tester, SendSheet.amountFieldKey, amount);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

Future<void> _toReview(WidgetTester tester) async {
  await _fill(tester);
  await _tap(tester, SendSheet.reviewKey);
}

/// To the receipt of a proposal just broadcast, which the network has not
/// yet been seen to create.
Future<void> _toReceipt(WidgetTester tester) async {
  await _toReview(tester);
  await _tap(tester, SendSheet.sendKey);
}

/// The wallet learns what became of the proposal broadcast, whose
/// transaction is the fake chain's `0xhash`.
void _settle(WidgetTester tester, SendConfirmation outcome) => ProviderScope.containerOf(
  tester.element(find.byType(ShellSheetView)),
).read(multisigProposalConfirmationsProvider.notifier).settle('0xhash', outcome);

/// To the receipt of a proposal the network has created.
Future<void> _toCreatedReceipt(WidgetTester tester) async {
  await _toReceipt(tester);
  _settle(tester, SendConfirmation.confirmed);
  await tester.pumpAndSettle();
}

/// The face the receipt's spinner shows, if it turns.
String? _spinnerFace(WidgetTester tester) {
  final spinner = _inSheet(find.byType(TerminalSpinner));
  if (spinner.evaluate().isEmpty) return null;
  return tester.widget<Text>(find.descendant(of: spinner, matching: find.byType(Text))).data;
}

void main() {
  group('where Propose is offered', () {
    for (final (why, member) in [('is not in this wallet', 'qzGone')]) {
      testOnMac('it is unavailable, in the toolbar and the menu, for a multisig whose member $why', (tester) async {
        final multisig = MultisigAccount(
          name: 'Team',
          accountId: 'qzTeam',
          signers: [member, 'qzOther'],
          threshold: 2,
          nonce: BigInt.zero,
          myMemberAccountId: member,
        );
        await pumpShell(tester, overrides: _overrides(multisig: multisig));

        expect(tester.widget<ToolbarAction>(_toolbarPropose()).onPressed, isNull);
        final menu = tester.widget<PlatformMenuBar>(find.byType(PlatformMenuBar)).menus.cast<PlatformMenu>();
        final items = [
          for (final entry in menu.singleWhere((m) => m.label == 'Account').menus)
            if (entry is PlatformMenuItemGroup) ...entry.members else entry,
        ];
        expect(items.singleWhere((item) => item.label == 'Propose').onSelected, isNull);

        await tester.tap(_toolbarPropose(), warnIfMissed: false);
        await tester.pumpAndSettle();
        expect(find.byType(ShellSheetView), findsNothing);
      });
    }

    testOnMac('with its member gone, another of its signers here proposes and pays', (tester) async {
      final multisig = MultisigAccount(
        name: 'Team',
        accountId: 'qzTeam',
        signers: const ['qzGone', 'qzSavings'],
        threshold: 2,
        nonce: BigInt.zero,
        myMemberAccountId: 'qzGone',
      );
      final chain = await _openPropose(tester, multisig: multisig);

      expect(find.byType(ShellSheetView), findsOneWidget);
      expect(_accountBeside(tester, 'Paid by', 'Savings'), findsOneWidget);
      expect(_inSheet(find.byKey(SendSheet.proposerKey)), findsNothing);
      await _toReceipt(tester);
      expect(chain.proposals.single.signer, 'qzSavings');
    });
  });

  group('the account that proposes', () {
    /// A multisig of which Main (its member), Savings and Vault, a cold
    /// wallet account, are all signers in this wallet.
    final shared = MultisigAccount(
      name: 'Team',
      accountId: 'qzTeam',
      signers: const ['qzVault', 'qzOther', 'qzSavings', 'qzMain'],
      threshold: 2,
      nonce: BigInt.zero,
      myMemberAccountId: 'qzMain',
    );

    PopUpButton<String> proposer(WidgetTester tester) =>
        tester.widget<PopUpButton<String>>(_inSheet(find.byKey(SendSheet.proposerKey)));

    Future<void> choose(WidgetTester tester, String name) async {
      await _tap(tester, SendSheet.proposerKey);
      await tester.tap(find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text(name)));
      await tester.pumpAndSettle();
    }

    testOnMac('with one signer here, the cost names it with nothing to choose', (tester) async {
      await _openPropose(tester);

      expect(_accountBeside(tester, 'Paid by', 'Main'), findsOneWidget);
      expect(_inSheet(find.byKey(SendSheet.proposerKey)), findsNothing);
    });

    testOnMac('with several signers here, the cost\'s payer is a choice of them, the member first and chosen', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();
      await _openPropose(tester, multisig: shared);

      expect(_inSheet(find.text('0.6012 QTC')), findsOneWidget);
      expect(proposer(tester).items.map((item) => item.label), ['Main', 'Savings', 'Vault']);
      expect(proposer(tester).value, 'qzMain');
      final data = tester.getSemantics(_inSheet(find.byKey(SendSheet.proposerKey))).getSemanticsData();
      expect((data.label, data.value), ('Paid by', 'Main'));
      semantics.dispose();
    });

    testOnMac('another signer chosen is priced, named on the review, and signs the proposal', (tester) async {
      final chain = await _openPropose(tester, multisig: shared);

      await choose(tester, 'Savings');
      expect(chain.proposalQuoteSigners.last, 'qzSavings');
      await _toReview(tester);

      expect(_accountBeside(tester, 'Proposed by', 'Savings'), findsOneWidget);
      expect(_accountBeside(tester, 'Proposed by', 'Main'), findsNothing);
      await _tap(tester, SendSheet.sendKey);
      expect(chain.proposals.single.signer, 'qzSavings');
    });

    testOnMac('when the member cannot pay, choosing a signer who can clears the problem and opens Review', (
      tester,
    ) async {
      await _openPropose(tester, multisig: shared, mainHolds: 0.2);
      await _fill(tester);
      expect(
        tester.widget<Text>(find.byKey(SendSheet.costProblemKey)).data,
        'Main does not hold enough to pay the proposal cost.',
      );
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);

      await choose(tester, 'Savings');

      expect(find.byKey(SendSheet.costProblemKey), findsNothing);
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    testOnMac('a cold wallet signer chosen signs on its cold wallet, with no approval asked', (tester) async {
      final approval = FakeUserApproval();
      final chain = await _openPropose(tester, multisig: shared, approval: approval);

      await choose(tester, 'Vault');
      await _toReview(tester);
      await _tap(tester, SendSheet.sendKey);

      expect(tester.widget<KeystoneSigningView>(_inSheet(find.byType(KeystoneSigningView))).account.name, 'Vault');
      expect(approval.reasons, isEmpty);
      expect(chain.proposals, isEmpty);
    });

    testOnMac('a signer who signs here chosen again after a cold wallet one asks for approval', (tester) async {
      final approval = FakeUserApproval();
      final chain = await _openPropose(tester, multisig: shared, approval: approval);

      await choose(tester, 'Vault');
      await choose(tester, 'Main');
      await _toReview(tester);
      await _tap(tester, SendSheet.sendKey);

      expect(approval.reasons, hasLength(1));
      expect(chain.proposals.single.signer, 'qzMain');
      expect(find.byType(KeystoneSigningView), findsNothing);
    });

    testOnMac('where this Mac cannot approve, Review opens once a cold wallet signer is chosen', (tester) async {
      await _openPropose(
        tester,
        multisig: shared,
        approval: FakeUserApproval()..availabilityAnswer = ApprovalAvailability.notSetUp,
      );
      await _fill(tester);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);

      await choose(tester, 'Vault');

      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    testOnMac('back from the review, the signer chosen is still chosen', (tester) async {
      await _openPropose(tester, multisig: shared);
      await choose(tester, 'Savings');
      await _toReview(tester);

      await _tap(tester, SendSheet.backKey);

      expect(proposer(tester).value, 'qzSavings');
    });

    testOnMac('the sheet opened again starts on the member', (tester) async {
      await _openPropose(tester, multisig: shared);
      await choose(tester, 'Savings');

      await _tap(tester, SendSheet.cancelKey);
      await tester.tap(_toolbarPropose());
      await tester.pumpAndSettle();

      expect(proposer(tester).value, 'qzMain');
    });
  });

  group('the form', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _openPropose(tester);

      expectSheetFrame(tester);
    });
    testOnMac('opens titled Propose on the multisig, with what the multisig holds to give', (tester) async {
      await _openPropose(tester);

      expect(_inSheet(find.text('Propose')), findsOneWidget);
      expect(find.descendant(of: find.byType(ShellSheetHeader), matching: find.text('Team')), findsOneWidget);
      expect(_inSheet(find.text('AVAILABLE')), findsOneWidget);
      expect(_inSheet(find.text('4,800 QTC')), findsOneWidget);
      expect(_inSheet(find.text('Propose the maximum amount')), findsNothing);
      expect(_inSheet(find.byKey(SendSheet.maxKey)), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('says what proposing costs and names the account that pays it, before anyone is named to pay', (
      tester,
    ) async {
      final chain = await _openPropose(tester);

      expect(_inSheet(find.text('PROPOSAL COST')), findsOneWidget);
      expect(_inSheet(find.text('0.6012 QTC')), findsOneWidget);
      expect(_accountBeside(tester, 'Paid by', 'Main'), findsOneWidget);
      // Priced to the multisig itself until there is a recipient.
      expect(chain.proposalQuotes, ['qzTeam']);
    });

    testOnMac('the cost stands at the end of the AVAILABLE line on two lines: its figure and worth, then who pays it '
        'under them', (tester) async {
      await _openPropose(tester);

      final available = tester.getRect(_inSheet(find.text('AVAILABLE')));
      final label = tester.getRect(_inSheet(find.text('PROPOSAL COST')));
      final cost = tester.getRect(_inSheet(find.text('0.6012 QTC')));
      final worth = tester.getRect(_inSheet(find.text(r'≈ $0.25')));
      final paidBy = tester.getRect(_inSheet(find.text('Paid by')));
      final payer = tester.getRect(_accountBeside(tester, 'Paid by', 'Main'));
      expect(label.top, moreOrLessEquals(available.top, epsilon: 0.5));
      expect(label.left, greaterThan(available.right));
      expect(cost.top, greaterThan(label.bottom));
      expect(worth.left, greaterThan(cost.right));
      expect(paidBy.top, greaterThan(cost.bottom));
      expect(payer.left, greaterThan(paidBy.right));
      // One edge at the end for the label, the worth and the payer.
      expect(worth.right, moreOrLessEquals(label.right, epsilon: 0.5));
      expect(payer.right, moreOrLessEquals(label.right, epsilon: 0.5));
    });

    testOnMac('the account that pays the cost shows its address on hover; the header names the multisig plainly', (
      tester,
    ) async {
      await _openPropose(tester);

      final payer = find.descendant(
        of: find.byWidgetPredicate((w) => w is AccountLabel && w.account.name == 'Main'),
        matching: find.byType(AccountLabel),
        matchRoot: true,
      );
      expect(tester.widget<AccountLabel>(payer).revealsAddress, isTrue);
      final header = find.descendant(of: find.byType(ShellSheetHeader), matching: find.byType(AccountLabel));
      expect(tester.widgetList<AccountLabel>(header).map((label) => label.revealsAddress), [false]);
    });

    testOnMac('prices the proposal to the recipient once there is one', (tester) async {
      final chain = await _openPropose(tester);

      await _fill(tester);

      expect(chain.proposalQuotes.last, 'qzPayee');
      expect(_inSheet(find.text('0.6012 QTC')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    testOnMac('a cost that cannot be had says so, with a way to ask again', (tester) async {
      final chain = FakeSendChain()..proposalCost = () async => throw StateError('offline');
      await _openPropose(tester, chain: chain);

      expect(_inSheet(find.text('Unable to estimate fee')), findsOneWidget);
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);

      chain.proposalCost = () async => FakeSendChain.usualProposalCost;
      await _tap(tester, SendSheet.retryFeeKey);

      expect(_inSheet(find.text('0.6012 QTC')), findsOneWidget);
    });

    testOnMac('when the member\'s account cannot pay the cost, it says so by name and Review is unavailable', (
      tester,
    ) async {
      await _openPropose(tester, mainHolds: 0.2);

      await _fill(tester);

      final problem = find.byKey(SendSheet.costProblemKey);
      expect(tester.widget<Text>(problem).data, 'Main does not hold enough to pay the proposal cost.');
      // Under the cost, and not the amount's to answer for.
      expect(
        tester.getRect(problem).top,
        greaterThanOrEqualTo(tester.getRect(_inSheet(find.text('PROPOSAL COST'))).bottom),
      );
      expect(
        find.descendant(of: find.byKey(SendSheet.amountFieldKey), matching: find.textContaining('does not hold')),
        findsNothing,
      );
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('more than the multisig holds is said under the amount', (tester) async {
      await _openPropose(tester);

      await _fill(tester, amount: '5000');

      expect(_inSheet(find.textContaining('4,800 QTC')), findsNWidgets(2));
      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('MAX is all the multisig holds, since its cost is paid elsewhere, and the field stays open', (
      tester,
    ) async {
      await _openPropose(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');

      await tester.tap(find.byKey(SendSheet.maxKey));
      await tester.pumpAndSettle();

      expect(_typed(tester, SendSheet.amountFieldKey), '4800');
      expect(tester.widget<EditableText>(_editable(SendSheet.amountFieldKey)).readOnly, isFalse);
      expect(_canPress(tester, SendSheet.reviewKey), isTrue);
    });

    testOnMac('the shares are of what the multisig holds', (tester) async {
      await _openPropose(tester);
      await _type(tester, SendSheet.addressFieldKey, 'qzPayee');

      await tester.tap(find.byKey(SendSheet.percentKey(50)));
      await tester.pumpAndSettle();

      expect(_typed(tester, SendSheet.amountFieldKey), '2400');
    });

    testOnMac('the multisig itself is refused as its own', (tester) async {
      await _openPropose(tester);

      await _fill(tester, recipient: 'qzTeam');

      expect(_canPress(tester, SendSheet.reviewKey), isFalse);
    });

    testOnMac('in the smallest window the form is whole, its buttons in reach', (tester) async {
      await _openPropose(tester, window: _smallestWindow);
      await _fill(tester);

      final sheet = tester.getRect(find.byType(ShellSheetView));
      expect(tester.takeException(), isNull);
      expect(sheet.bottom, lessThanOrEqualTo(_smallestWindow.height));
      expect(tester.getRect(find.byKey(SendSheet.reviewKey)).bottom, lessThan(sheet.bottom));
    });
  });

  group('the review', () {
    testOnMac('the multisig, who proposes and who pays show their addresses on hover', (tester) async {
      await _openPropose(tester);
      await _toReview(tester);

      final labels = [
        for (final within in [SendSummary, SendTotal])
          ...tester.widgetList<AccountLabel>(
            find.descendant(of: find.byType(within), matching: find.byType(AccountLabel)),
          ),
      ];
      expect(labels.map((label) => label.account.name), containsAll([teamMultisig.name, 'Main']));
      expect(labels.map((label) => label.revealsAddress), everyElement(isTrue));
    });

    testOnMac('says what the amount and each cost are worth, under its figure', (tester) async {
      await _openPropose(tester);

      await _toReview(tester);

      final hero = tester.getRect(_inSheet(find.text('250')));
      final heroWorth = tester.getRect(_inSheet(find.text(r'≈ $104.70')));
      expect(heroWorth.top, greaterThan(hero.bottom));
      expect(heroWorth.left, hero.left);
      for (final (figure, worth) in [
        ('0.0012 QTC', r'< $0.01'),
        ('0.5 QTC', r'≈ $0.21'),
        ('0.1 QTC', r'≈ $0.04'),
        ('0.6012 QTC', r'≈ $0.25'),
      ]) {
        final figureRect = tester.getRect(_inSheet(find.text(figure)));
        final worthRect = tester.getRect(_inSheet(find.text(worth)));
        expect(worthRect.top, greaterThan(figureRect.bottom), reason: figure);
        expect(worthRect.right, figureRect.right, reason: figure);
      }
    });

    testOnMac('each cost\'s worth leaves as much room before the next cost\'s line as any row before the next', (
      tester,
    ) async {
      await _openPropose(tester);

      await _toReview(tester);

      // A row's first line stands as far below the row before as the room a
      // row leaves above and below its first line.
      const roomBetweenRows = SummaryRow.height - SummaryRow.firstLine;
      for (final (worth, next) in [(r'< $0.01', '0.5 QTC'), (r'≈ $0.21', '0.1 QTC')]) {
        final worthRect = tester.getRect(_inSheet(find.text(worth)));
        final nextFirstLineTop = tester.getCenter(_inSheet(find.text(next))).dy - SummaryRow.firstLine / 2;
        expect(nextFirstLineTop - worthRect.bottom, moreOrLessEquals(roomBetweenRows, epsilon: 0.5), reason: worth);
      }
    });

    testOnMac('each label stands level with its value\'s first line, the total\'s too', (tester) async {
      await _openPropose(tester);

      await _toReview(tester);

      Finder inSummary(String text) => find.descendant(of: find.byType(SendSummary), matching: find.text(text)).first;
      Finder inTotal(String text) => find.descendant(of: find.byType(SendTotal), matching: find.text(text));
      double centre(Finder finder) => tester.getCenter(finder).dy;
      for (final (label, value) in [
        (inSummary('From'), inSummary('Team')),
        (inSummary('Proposed by'), inSummary('Main')),
        (inSummary('Approvals needed'), inSummary('2 of 3')),
        (inSummary('Expires'), inSummary('~Nov 20, 2026 · 10:14 PM')),
        (inSummary('Network fee'), inSummary('0.0012 QTC')),
        (inSummary('Deposit'), inSummary('0.5 QTC')),
        (_inSheet(find.byType(QuantusBadge)), inSummary('0.5 QTC')),
        (inSummary('Proposal fee'), inSummary('0.1 QTC')),
        (inTotal('pays'), inTotal('0.6012 QTC')),
        (inTotal('Main'), inTotal('0.6012 QTC')),
      ]) {
        expect(centre(label), moreOrLessEquals(centre(value), epsilon: 0.5), reason: '$label');
      }
    });

    testOnMac('the hairline before the costs has as much room above it as below', (tester) async {
      await _openPropose(tester);

      await _toReview(tester);

      Rect row(String label) =>
          tester.getRect(find.ancestor(of: _inSheet(find.text(label)), matching: find.byType(SummaryRow)).first);
      final expires = row('Expires');
      final fee = row('Network fee');
      final rule = [
        for (final rule in find.descendant(of: find.byType(SendSummary), matching: find.byType(MenuDivider)).evaluate())
          if (rule.renderObject case final RenderBox box) box.localToGlobal(Offset.zero) & box.size,
      ].singleWhere((rule) => rule.top >= expires.bottom && rule.bottom <= fee.top);
      expect(rule.top - expires.bottom, moreOrLessEquals(fee.top - rule.bottom, epsilon: 0.5));
    });

    testOnMac('what the member pays stands as far below the last cost as the buttons\' hairline below it', (
      tester,
    ) async {
      // Tall enough that no line scrolls under what is paid.
      await _openPropose(tester, window: const Size(1200, 1100));

      await _toReview(tester);

      final lastWorth = tester.getRect(_inSheet(find.text(r'≈ $0.04')));
      final totalRule = tester.getRect(find.descendant(of: find.byType(SendTotal), matching: find.byType(MenuDivider)));
      final totalWorth = tester.getRect(_inSheet(find.text(r'≈ $0.25')));
      final footerRule = tester.getRect(find.byKey(SheetScaffold.footerRuleKey));
      expect(totalRule.top - lastWorth.bottom, moreOrLessEquals(SheetScaffold.footerGap, epsilon: 0.5));
      expect(footerRule.top - totalWorth.bottom, moreOrLessEquals(SheetScaffold.footerGap, epsilon: 0.5));
    });

    testOnMac('shows the way back, the amount and who is paid in full', (tester) async {
      await _openPropose(tester);

      await _toReview(tester);

      expect(find.descendant(of: find.byKey(ShellSheetHeader.backKey), matching: find.text('Propose')), findsOneWidget);
      expect(_inSheet(find.text('Review')), findsOneWidget);
      expect(_inSheet(find.text('PROPOSING')), findsOneWidget);
      expect(_inSheet(find.text('250')), findsOneWidget);
      final address = tester.getRect(_inSheet(find.text('qzPayee')));
      final label = tester.getRect(_inSheet(find.text('CHECKPHRASE')));
      final phrase = tester.getRect(_inSheet(find.text('Phrase-qzPayee')));
      expect(label.top, greaterThan(address.bottom));
      expect(phrase.top, greaterThan(label.bottom));
      expect(phrase.left, address.left);
    });

    testOnMac('the info button beside CHECKPHRASE explains the phrase in Send\'s wording', (tester) async {
      await _openPropose(tester);

      await _toReview(tester);

      await expectSendCheckphraseInfo(tester, 'Phrase-qzPayee');
    });

    testOnMac('names the multisig the transfer leaves and the member who proposes, each by badge and name', (
      tester,
    ) async {
      await _openPropose(tester);

      await _toReview(tester);

      expect(_accountBeside(tester, 'From', 'Team'), findsOneWidget);
      expect(_accountBeside(tester, 'Proposed by', 'Main'), findsOneWidget);
    });

    testOnMac('its rows step down evenly, those with a badge as those without', (tester) async {
      // No price, so the costs' rows are plain lines, with no worth under them.
      await _openPropose(tester, swaps: FakeSwapService()..listedQuantus = null);

      await _toReview(tester);

      double centre(String label) => tester.getCenter(_inSheet(find.text(label))).dy;
      for (final (upper, lower) in [
        ('From', 'Proposed by'),
        ('Proposed by', 'Approvals needed'),
        ('Approvals needed', 'Expires'),
        ('Network fee', 'Deposit'),
        ('Deposit', 'Proposal fee'),
      ]) {
        expect(centre(lower) - centre(upper), moreOrLessEquals(34, epsilon: 0.5), reason: '$upper to $lower');
      }
    });

    testOnMac('draws the approvals needed as marks, none given yet, with how many of the signers', (tester) async {
      await _openPropose(tester);

      await _toReview(tester);

      expect(_inSheet(find.text('Approvals needed')), findsOneWidget);
      expect(_inSheet(find.text('2 of 3')), findsOneWidget);
      final marks = tester.widget<ApprovalMarks>(_inSheet(find.byType(ApprovalMarks)));
      expect((marks.approved, marks.needed), (0, 2));
    });

    testOnMac('says when the proposal expires, the block quieter after the date', (tester) async {
      await _openPropose(tester);

      await _toReview(tester);

      expect(_inSheet(find.text('Expires')), findsOneWidget);
      final date = _inSheet(find.text('~Nov 20, 2026 · 10:14 PM'));
      final block = _inSheet(find.text('Block 1284220'));
      expect(date, findsOneWidget);
      expect(block, findsOneWidget);
      expect(tester.getRect(block).left, greaterThan(tester.getRect(date).right));
      expect(tester.widget<Text>(block).style?.color, const AppColorsV3.dark().textMuted2);
    });

    testOnMac('lists what proposing costs, the deposit tagged as refundable, and what the member\'s account pays', (
      tester,
    ) async {
      await _openPropose(tester);

      await _toReview(tester);

      expect(_inSheet(find.text('Network fee')), findsOneWidget);
      expect(_inSheet(find.text('0.0012 QTC')), findsOneWidget);
      expect(_inSheet(find.text('Deposit')), findsOneWidget);
      expect(_inSheet(find.text('0.5 QTC')), findsOneWidget);
      final tag = _inSheet(find.byType(QuantusBadge));
      expect(tester.widget<QuantusBadge>(tag).label, 'refundable');
      expect(
        tester.getCenter(tag).dy,
        moreOrLessEquals(tester.getCenter(_inSheet(find.text('Deposit'))).dy, epsilon: 2),
      );
      expect(_inSheet(find.text('Proposal fee')), findsOneWidget);
      expect(_inSheet(find.text('0.1 QTC')), findsOneWidget);
      expect(_accountBeside(tester, 'pays', 'Main'), findsOneWidget);
      expect(_inSheet(find.text('0.6012 QTC')), findsOneWidget);
      // What is paid in all ends where the lines over it end, and its
      // account starts where they start.
      expect(
        tester.getRect(_inSheet(find.text('0.6012 QTC'))).right,
        tester.getRect(_inSheet(find.text('0.1 QTC'))).right,
      );
      expect(
        tester.getRect(_accountBeside(tester, 'pays', 'Main')).left,
        tester.getRect(_inSheet(find.text('Proposal fee'))).left,
      );
      // The phone's labels are not the desktop's.
      expect(_inSheet(find.text('You pay')), findsNothing);
      expect(_inSheet(find.text('THRESHOLD')), findsNothing);
    });

    testOnMac('Submit Proposal asks for approval, then submits what was reviewed, once', (tester) async {
      final approval = FakeUserApproval();
      final chain = await _openPropose(tester, approval: approval);
      await _toReview(tester);

      expect(_inSheet(find.text('Submit Proposal')), findsOneWidget);
      await _tap(tester, SendSheet.sendKey);

      expect(approval.reasons, ['Authenticate to propose transaction']);
      expect(chain.proposals, [
        (multisig: 'qzTeam', signer: 'qzMain', recipient: 'qzPayee', amount: _qtc(250), expiryBlock: 1284220),
      ]);
      expect(chain.transfers, isEmpty);
    });

    // The wallet lists a proposal as pending, holding its cost back from the
    // member's account, before it is broadcast (hand test, 2026-11-25).
    testOnMac('while the proposal goes out, nothing is said beside the buttons, though the cost it holds back '
        'leaves the member short; then the receipt', (tester) async {
      final broadcast = Completer<String>();
      final chain = FakeSendChain();
      chain.submit = () {
        final cost = FakeSendChain.usualProposalCost;
        ProviderScope.containerOf(tester.element(find.byType(ShellSheetView)))
            .read(pendingMultisigProposalsProvider.notifier)
            .add(
              PendingMultisigProposalEvent.create(
                msig: _team,
                proposerId: mainAccount.accountId,
                recipient: 'qzPayee',
                amount: _qtc(250),
                expiryBlock: cost.expiryBlock,
                fee: cost.networkFee,
                deposit: cost.deposit,
                palletFee: cost.creationFee,
              ),
            );
        return broadcast.future;
      };
      await _openPropose(tester, chain: chain, mainHolds: 1);
      await _toReview(tester);
      expect(find.byKey(SendSheet.costProblemKey), findsNothing);

      await tester.tap(find.byKey(SendSheet.sendKey));
      await tester.pump();
      await tester.pump();

      expect(_inSheet(find.text('Main does not hold enough to pay the proposal cost.')), findsNothing);
      expect(find.byKey(SendSheet.costProblemKey), findsNothing);

      broadcast.complete('0xhash');
      await tester.pumpAndSettle();

      expect(find.byKey(SendSheet.doneKey), findsOneWidget);
    });

    testOnMac('a declined approval submits nothing and says so beside the buttons', (tester) async {
      final chain = await _openPropose(
        tester,
        approval: FakeUserApproval()..answer = () async => ApprovalResult.declined,
      );
      await _toReview(tester);

      await _tap(tester, SendSheet.sendKey);

      expect(chain.proposals, isEmpty);
      expect(_inSheet(find.text('Authentication required')), findsOneWidget);
      expect(_inSheet(find.text('PROPOSING')), findsOneWidget);
    });

    testOnMac('a proposal the network refuses stays on the review, with why', (tester) async {
      final chain = FakeSendChain()..submit = () async => throw StateError('refused');
      await _openPropose(tester, chain: chain);
      await _toReview(tester);

      await _tap(tester, SendSheet.sendKey);

      expect(_inSheet(find.text('Failed to create proposal')), findsOneWidget);
      expect(_inSheet(find.text('PROPOSING')), findsOneWidget);
      expect(_canPress(tester, SendSheet.sendKey), isTrue);
    });

    testOnMac('when the member\'s account stops covering the cost, it says so by name and Submit Proposal is '
        'unavailable, until it covers the cost again', (tester) async {
      final chain = await _openPropose(tester, mainHolds: 1);
      await _toReview(tester);
      expect(_canPress(tester, SendSheet.sendKey), isTrue);

      await _setMainHolds(tester, 0.2);

      expect(
        tester.widget<Text>(find.byKey(SendSheet.costProblemKey)).data,
        'Main does not hold enough to pay the proposal cost.',
      );
      expect(_canPress(tester, SendSheet.sendKey), isFalse);
      await _tap(tester, SendSheet.sendKey);
      expect(chain.proposals, isEmpty);

      await _setMainHolds(tester, 1);

      expect(find.byKey(SendSheet.costProblemKey), findsNothing);
      expect(_canPress(tester, SendSheet.sendKey), isTrue);
    });

    testOnMac('a cost the member\'s account stops covering while approval is asked submits nothing, and the review '
        'says why', (tester) async {
      final approval = FakeUserApproval();
      final chain = await _openPropose(tester, approval: approval, mainHolds: 1);
      await _toReview(tester);
      approval.answer = () async {
        // The wallet has read the new balance by the time the approval is
        // given.
        _mainHolds = _qtc(0.2);
        final container = ProviderScope.containerOf(tester.element(find.byType(ShellSheetView)));
        container.invalidate(balanceProviderFamily('qzMain'));
        await container.read(balanceProviderFamily('qzMain').future);
        return ApprovalResult.approved;
      };

      await _tap(tester, SendSheet.sendKey);

      expect(approval.reasons, hasLength(1));
      expect(chain.proposals, isEmpty);
      expect(_inSheet(find.text('PROPOSING')), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(SendSheet.costProblemKey)).data,
        'Main does not hold enough to pay the proposal cost.',
      );
      expect(_canPress(tester, SendSheet.sendKey), isFalse);
    });

    testOnMac('in the smallest window the rows scroll and the buttons stay in reach', (tester) async {
      final chain = await _openPropose(tester, window: _smallestWindow);

      await _toReview(tester);

      final sheet = tester.getRect(find.byType(ShellSheetView));
      expect(tester.takeException(), isNull);
      expect(sheet.bottom, lessThanOrEqualTo(_smallestWindow.height));
      expect(tester.getRect(find.byKey(SendSheet.sendKey)).bottom, lessThan(sheet.bottom));

      // What the member pays stays in view over the buttons, whatever the
      // rows above it do.
      final submit = tester.getRect(find.byKey(SendSheet.sendKey));
      final scroll = tester.getRect(_inSheet(find.byType(SingleChildScrollView)));
      final total = tester.getRect(_inSheet(find.text('pays')));
      expect(total.top, greaterThanOrEqualTo(scroll.bottom));
      expect(total.bottom, lessThan(submit.top));

      // The last of the rows can be brought into view.
      await tester.ensureVisible(_inSheet(find.text('Proposal fee')));
      await tester.pumpAndSettle();
      expect(tester.getRect(_inSheet(find.text('Proposal fee'))).bottom, lessThanOrEqualTo(scroll.bottom));

      await _tap(tester, SendSheet.sendKey);
      expect(chain.proposals, hasLength(1));
    });
  });

  group('the receipt', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _openPropose(tester);
      await _toReceipt(tester);

      expectSheetFrame(tester);
    });
    testOnMac('its lines fade their edges', (tester) async {
      await _openPropose(tester);
      await _toReceipt(tester);

      expectScrollingFades(tester, find.byType(ShellSheetView));
    });

    testOnMac('until the network has created the proposal it says it is waiting, counts no approval and says '
        'nothing was paid', (tester) async {
      await _openPropose(tester);

      await _toReceipt(tester);

      expect(_inSheet(find.text('CONFIRMING')), findsOneWidget);
      expect(_inSheet(find.text('Proposing 250 QTC')), findsOneWidget);
      expect(_inSheet(find.text('Waiting for the network to create the proposal.')), findsOneWidget);
      expect(_inSheet(find.text('qzPayee')), findsOneWidget);
      expect(_inSheet(find.text('Approvals')), findsOneWidget);
      expect(_inSheet(find.text('0 of 2')), findsOneWidget);
      final marks = tester.widget<ApprovalMarks>(_inSheet(find.byType(ApprovalMarks)));
      expect((marks.approved, marks.needed), (0, 2));
      expect(_accountBeside(tester, 'pays', 'Main'), findsOneWidget);
      expect(_inSheet(find.text('0.6012 QTC')), findsOneWidget);
      for (final claim in ['SUBMITTED', '250 QTC proposed', '1 of 2', 'paid']) {
        expect(_inSheet(find.text(claim)), findsNothing, reason: claim);
      }
      // It can be left while it waits, and its transaction looked up.
      expect(_canPress(tester, SendSheet.doneKey), isTrue);
      expect(find.byKey(SendSheet.explorerKey), findsOneWidget);
    });

    testOnMac('a spinner turns while it waits, and nothing turns where the system asks for less motion', (
      tester,
    ) async {
      await _openPropose(tester);
      await _toReceipt(tester);
      expect(_spinnerFace(tester), isNull);

      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures();
      await tester.pump();
      await tester.pump(TerminalLine.busyTurn ~/ 2);
      final first = _spinnerFace(tester);
      await tester.pump(TerminalLine.busyTurn);

      expect(TerminalLine.busyFaces, contains(first));
      expect(_spinnerFace(tester), isNot(first));

      _settle(tester, SendConfirmation.confirmed);
      await tester.pump();
      expect(_spinnerFace(tester), isNull);
    });

    testOnMac('a proposal the network was not seen to create says so, and still counts no approval', (tester) async {
      await _openPropose(tester);
      await _toReceipt(tester);

      _settle(tester, SendConfirmation.unconfirmed);
      await tester.pumpAndSettle();

      expect(_inSheet(find.text('NOT CONFIRMED')), findsOneWidget);
      expect(_inSheet(find.text('Proposing 250 QTC')), findsOneWidget);
      final why = _inSheet(
        find.text('Proposal confirmation is taking longer than expected. Check the chain or try again.'),
      );
      expect(tester.widget<Text>(why).style?.color, const AppColorsV3.dark().semanticEmber);
      expect(_inSheet(find.text('0 of 2')), findsOneWidget);
      expect(_accountBeside(tester, 'pays', 'Main'), findsOneWidget);
      for (final claim in ['SUBMITTED', 'CONFIRMING', '250 QTC proposed', '1 of 2', 'paid']) {
        expect(_inSheet(find.text(claim)), findsNothing, reason: claim);
      }
      expect(_spinnerFace(tester), isNull);
      expect(find.byKey(SendSheet.explorerKey), findsOneWidget);
      expect(_canPress(tester, SendSheet.doneKey), isTrue);
    });

    testOnMac('the status line is as high whatever it says: the headline under it stays where it is', (tester) async {
      await _openPropose(tester);
      await _toReceipt(tester);
      final waiting = tester.getRect(_inSheet(find.text('Proposing 250 QTC'))).top;

      _settle(tester, SendConfirmation.unconfirmed);
      await tester.pumpAndSettle();
      expect(tester.getRect(_inSheet(find.text('Proposing 250 QTC'))).top, waiting);

      _settle(tester, SendConfirmation.confirmed);
      await tester.pumpAndSettle();
      expect(tester.getRect(_inSheet(find.text('250 QTC proposed'))).top, waiting);
    });

    testOnMac('once the network has created it, says what was proposed and that the other signers must approve', (
      tester,
    ) async {
      await _openPropose(tester);

      await _toCreatedReceipt(tester);

      expect(_inSheet(find.text('SUBMITTED')), findsOneWidget);
      expect(_inSheet(find.text('250 QTC proposed')), findsOneWidget);
      expect(
        _inSheet(find.text(r'≈ $104.70 · Co-signers must approve before the transfer can execute.')),
        findsOneWidget,
      );
      expect(_inSheet(find.text('CONFIRMING')), findsNothing);
      expect(_inSheet(find.text('qzPayee')), findsOneWidget);
      expect(_inSheet(find.text('Phrase-qzPayee')), findsOneWidget);
      expect(find.byKey(ShellSheetHeader.backKey), findsNothing);
    });

    testOnMac('once created, shows the proposer\'s approval as the first of those needed, the expiry, and what was '
        'paid', (tester) async {
      await _openPropose(tester);

      await _toCreatedReceipt(tester);

      expect(_accountBeside(tester, 'From', 'Team'), findsOneWidget);
      expect(_inSheet(find.text('Approvals')), findsOneWidget);
      expect(_inSheet(find.text('1 of 2')), findsOneWidget);
      final marks = tester.widget<ApprovalMarks>(_inSheet(find.byType(ApprovalMarks)));
      expect((marks.approved, marks.needed), (1, 2));
      expect(_inSheet(find.text('~Nov 20, 2026 · 10:14 PM')), findsOneWidget);
      expect(_accountBeside(tester, 'paid', 'Main'), findsOneWidget);
      expect(_inSheet(find.text('0.6012 QTC')), findsOneWidget);
      // The total names who paid; its parts and the proposer are the review's.
      for (final label in ['Proposed by', 'Network fee', 'Deposit', 'Proposal fee', 'Approvals needed']) {
        expect(_inSheet(find.text(label)), findsNothing, reason: label);
      }
    });

    testOnMac('View in Explorer opens the proposal\'s transaction, and Share hands its link to the share picker', (
      tester,
    ) async {
      await _openPropose(tester);
      await _toReceipt(tester);
      final page = '${AppConstants.explorerEndpoint}/multisig-proposal-created/0xhash';

      await _tap(tester, SendSheet.explorerKey);
      await _tap(tester, SendSheet.shareKey);

      expect(_opened, [Uri.parse(page)]);
      expect(_shared, [page]);
      expect(
        tester.getRect(find.byKey(SendSheet.shareKey)).left,
        greaterThan(tester.getRect(find.byKey(SendSheet.explorerKey)).right),
      );
    });

    testOnWindowsAndLinux('there is no Share where the system has no share picker', (tester) async {
      await _openPropose(tester);

      await _toReceipt(tester);

      expect(find.byKey(SendSheet.explorerKey), findsOneWidget);
      expect(find.byKey(SendSheet.shareKey), findsNothing);
    });

    testOnMac('in the smallest window nothing overflows and Done stays in the sheet, whatever became of the '
        'proposal', (tester) async {
      await _openPropose(tester, window: _smallestWindow);

      await _toReceipt(tester);

      void expectWhole(String when) {
        final sheet = tester.getRect(find.byType(ShellSheetView));
        expect(tester.takeException(), isNull, reason: when);
        expect(sheet.bottom, lessThanOrEqualTo(_smallestWindow.height), reason: when);
        expect(tester.getRect(find.byKey(SendSheet.doneKey)).bottom, lessThan(sheet.bottom), reason: when);
      }

      expectWhole('waiting');
      for (final outcome in [SendConfirmation.unconfirmed, SendConfirmation.confirmed]) {
        _settle(tester, outcome);
        await tester.pumpAndSettle();
        expectWhole(outcome.name);
      }
    });

    testOnMac('Done closes the sheet, and Propose opens empty again', (tester) async {
      await _openPropose(tester);
      await _toReceipt(tester);

      await _tap(tester, SendSheet.doneKey);
      expect(find.byType(ShellSheetView), findsNothing);

      await tester.tap(_toolbarPropose());
      await tester.pumpAndSettle();

      expect(_typed(tester, SendSheet.addressFieldKey), isEmpty);
      expect(_typed(tester, SendSheet.amountFieldKey), isEmpty);
      expect(_inSheet(find.byType(SendSummary)), findsNothing);
    });
  });

  group('what does not fit', () {
    /// The chain lets a multisig have a hundred signers.
    final crowd = MultisigAccount(
      name: 'Team',
      accountId: 'qzTeam',
      signers: ['qzMain', for (var i = 1; i < 100; i++) 'qzSigner$i'],
      threshold: 50,
      nonce: BigInt.zero,
      myMemberAccountId: 'qzMain',
    );

    /// Whether all of [finder] is inside the sheet.
    void expectInSheet(WidgetTester tester, Finder finder, String what) {
      final sheet = tester.getRect(find.byType(ShellSheetView));
      final rect = tester.getRect(finder);
      expect(rect.left, greaterThanOrEqualTo(sheet.left), reason: what);
      expect(rect.right, lessThanOrEqualTo(sheet.right), reason: what);
    }

    testOnMac('a multisig that needs fifty approvals draws them as a bar, its count whole, on the review and the '
        'receipt in the smallest window', (tester) async {
      await _openPropose(tester, window: _smallestWindow, multisig: crowd);

      await _toReview(tester);

      expect(tester.takeException(), isNull);
      expect(find.byKey(ApprovalMarks.barKey), findsOneWidget);
      expect(find.byKey(ApprovalMarks.barFillKey), findsNothing);
      expectInSheet(tester, _inSheet(find.text('50 of 100')), 'the count on the review');
      expect(
        tester.getRect(find.byKey(ApprovalMarks.barKey)).right,
        lessThan(tester.getRect(_inSheet(find.text('50 of 100'))).left),
      );

      await _tap(tester, SendSheet.sendKey);
      _settle(tester, SendConfirmation.confirmed);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(ApprovalMarks.barFillKey), findsOneWidget);
      expectInSheet(tester, _inSheet(find.text('1 of 50')), 'the count on the receipt');
    });

    testOnMac('a member\'s account with a very long name is cut short wherever it is named, and what it pays stays '
        'whole, in the smallest window', (tester) async {
      final name = 'Treasury' * 11;
      await _openPropose(
        tester,
        window: _smallestWindow,
        member: Account(walletIndex: 0, index: 0, name: name, accountId: 'qzMain'),
      );

      await _fill(tester);

      expect(tester.takeException(), isNull, reason: 'the form');
      expectInSheet(tester, _inSheet(find.text('0.6012 QTC')), 'the cost on the form');
      expectInSheet(tester, _inSheet(find.text(name)), 'the name on the form');

      await _tap(tester, SendSheet.reviewKey);

      expect(tester.takeException(), isNull, reason: 'the review');
      expectInSheet(tester, _inSheet(find.text('0.6012 QTC')), 'the total on the review');
      expectInSheet(tester, _inSheet(find.text('pays')), 'who pays on the review');

      await _tap(tester, SendSheet.sendKey);
      _settle(tester, SendConfirmation.confirmed);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull, reason: 'the receipt');
      expectInSheet(tester, _inSheet(find.text('0.6012 QTC')), 'the total on the receipt');
      expectInSheet(tester, _inSheet(find.text('paid')), 'who paid on the receipt');
    });

    testOnMac('with several signers here, a very long name is cut short in the picker and its menu, in the smallest '
        'window', (tester) async {
      final name = 'Treasury' * 11;
      await _openPropose(
        tester,
        window: _smallestWindow,
        member: Account(walletIndex: 0, index: 0, name: name, accountId: 'qzMain'),
        multisig: MultisigAccount(
          name: 'Team',
          accountId: 'qzTeam',
          signers: const ['qzMain', 'qzSavings'],
          threshold: 2,
          nonce: BigInt.zero,
          myMemberAccountId: 'qzMain',
        ),
      );

      await _fill(tester);

      expect(tester.takeException(), isNull, reason: 'the form');
      expectInSheet(tester, _inSheet(find.text('0.6012 QTC')), 'the cost on the form');
      expectInSheet(tester, _inSheet(find.byKey(SendSheet.proposerKey)), 'the picker on the form');

      // The form scrolls in the smallest window: the picker is under the fold.
      await tester.ensureVisible(find.byKey(SendSheet.proposerKey));
      await tester.pumpAndSettle();
      await _tap(tester, SendSheet.proposerKey);

      expect(tester.takeException(), isNull, reason: 'the open menu');
      final menu = tester.getRect(find.byKey(PopUpButton.menuKey));
      expect((menu.left >= 0, menu.right <= _smallestWindow.width), (true, true), reason: 'the menu in the window');
    });

    testOnMac('with more signers here than the smallest window holds, the picker\'s menu scrolls to the last, who can '
        'be chosen', (tester) async {
      final signers = [
        for (var i = 0; i < 30; i++) Account(walletIndex: 0, index: 2 + i, name: 'Signer $i', accountId: 'qzSigner$i'),
      ];
      final chain = await _openPropose(
        tester,
        window: _smallestWindow,
        extra: signers,
        multisig: MultisigAccount(
          name: 'Team',
          accountId: 'qzTeam',
          signers: ['qzMain', for (final signer in signers) signer.accountId],
          threshold: 2,
          nonce: BigInt.zero,
          myMemberAccountId: 'qzMain',
        ),
      );
      await _fill(tester);

      // The form scrolls in the smallest window: the picker is under the fold.
      await tester.ensureVisible(find.byKey(SendSheet.proposerKey));
      await tester.pumpAndSettle();
      await _tap(tester, SendSheet.proposerKey);

      expect(tester.takeException(), isNull, reason: 'the open menu');
      final menu = tester.getRect(find.byKey(PopUpButton.menuKey));
      expect((menu.top >= 0, menu.bottom <= _smallestWindow.height), (true, true), reason: 'the menu in the window');
      final last = find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text('Signer 29'));
      await tester.drag(
        find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text('Signer 5')),
        const Offset(0, -2000),
      );
      await tester.pumpAndSettle();
      await tester.tap(last.hitTestable());
      await tester.pumpAndSettle();

      expect(chain.proposalQuoteSigners.last, 'qzSigner29');
    });
  });

  group('the shortcut', () {
    testOnMac('Propose is ⌘P in the Account menu', (tester) async {
      await pumpShell(tester, overrides: _overrides(multisig: _team));

      final menu = tester.widget<PlatformMenuBar>(find.byType(PlatformMenuBar)).menus.cast<PlatformMenu>();
      final propose = [
        for (final entry in menu.singleWhere((m) => m.label == 'Account').menus)
          if (entry is PlatformMenuItemGroup) ...entry.members else entry,
      ].singleWhere((item) => item.label == 'Propose');
      final shortcut = propose.shortcut! as SingleActivator;
      expect(
        (shortcut.trigger, shortcut.meta, shortcut.control, shortcut.alt, shortcut.shift),
        (LogicalKeyboardKey.keyP, true, false, false, false),
      );
    });

    testOnWindowsAndLinux('Ctrl+P opens Propose on a multisig', (tester) async {
      await pumpShell(tester, overrides: _overrides(multisig: _team));

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(_inSheet(find.text('Propose')), findsOneWidget);
      expect(find.byKey(SendSheet.addressFieldKey), findsOneWidget);
    });

    testOnWindowsAndLinux('Ctrl+P pressed while the switch to the multisig is still being saved opens Propose on it', (
      tester,
    ) async {
      final settings = SlowSettingsService(
        activeAccount: const RegularAccount(mainAccount),
        multisigs: [_team],
        multisigsOpen: true,
      );
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount, savingsAccount],
          settings: settings,
          balances: {'qzTeam': _qtc(4800), 'qzMain': _qtc(1250), 'qzSavings': oneToken},
        ),
      );

      await tester.tap(find.descendant(of: find.byType(Sidebar), matching: find.text('Team')));
      await tester.pump();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await settings.finishWrites(tester);

      expect(_inSheet(find.text('Propose')), findsOneWidget);
      expect(find.descendant(of: find.byType(ShellSheetHeader), matching: find.text('Team')), findsOneWidget);
      expect(_inSheet(find.text('4,800 QTC')), findsOneWidget);
    });

    testOnWindowsAndLinux('Ctrl+P does nothing on an account that does not propose', (tester) async {
      await pumpShell(
        tester,
        overrides: shellOverrides(
          accounts: const [mainAccount],
          settings: FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
          balances: oneTokenEach,
        ),
      );

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pumpAndSettle();

      expect(find.byType(ShellSheetView), findsNothing);
    });
  });
}
