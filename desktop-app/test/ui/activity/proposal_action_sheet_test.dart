import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/providers/approval_providers.dart';
import 'package:quantus_desktop_wallet/providers/proposal_action_providers.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/ui/activity/proposal_action_sheet.dart';
import 'package:quantus_desktop_wallet/ui/activity/proposal_detail.dart';
import 'package:quantus_desktop_wallet/ui/components/pop_up_button.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/send/send_summary.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/activity/decoded_call_headline.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/controllers/multisig_action_confirm_controller.dart';
import 'package:wallet_core/providers/multisig_action_confirmations_provider.dart';
import 'package:wallet_core/providers/pending_multisig_approvals_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/user_approval.dart';

import '../../fakes.dart';
import '../components/expect_scrolling_fades.dart';
import '../components/expect_sheet_frame.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));
final _now = DateTime.now();

/// Main and Savings sign for it, and so do the Keystone Vault and another
/// signer; two approvals are needed. This device's member is Main.
final _team = MultisigAccount(
  name: 'Team',
  accountId: 'qzTeam',
  signers: const ['qzMain', 'qzSavings', 'qzVault', 'qzOther'],
  threshold: 2,
  nonce: BigInt.zero,
  myMemberAccountId: 'qzMain',
);

/// The transfer the chain stores for a proposal unless told otherwise.
final _transfer = MultisigProposal.decodeProposalCall(corpusCall('Balances.transfer_allow_death'));
final _sent = _transfer.summary as TransferSummary;

MultisigProposal _proposal({
  MultisigProposalStatus status = MultisigProposalStatus.active,
  List<String> approvals = const ['qzOther'],
  String proposer = 'qzOther',
  List<int>? callRaw,
}) => MultisigProposal(
  entityId: 'proposal-1',
  id: 1,
  multisigAddress: _team.accountId,
  proposer: proposer,
  createdAt: _now.subtract(const Duration(hours: 5)),
  updatedAt: _now.subtract(const Duration(hours: 5)),
  pallet: 'Balances',
  call: 'transfer_allow_death',
  recipient: _sent.recipient ?? '',
  amount: _sent.amount,
  callRaw: Uint8List.fromList(callRaw ?? corpusCall('Balances.transfer_allow_death')),
  expiryBlock: 1284220,
  approvals: approvals,
  deposit: oneToken,
  status: status,
  threshold: _team.threshold,
  signerCount: _team.signers.length,
);

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));

Finder _inSheet(Finder finder) => find.descendant(of: find.byType(ProposalActionSheet), matching: finder);

String _money(WidgetTester tester, BigInt amount) {
  final formatting = _container(tester).read(numberFormattingServiceProvider);
  return _l10n.commonAmountBalance(formatting.formatBalance(amount), AppConstants.tokenSymbol);
}

typedef _Sheet = ({FakeSendChain chain, FakeUserApproval approval, List<Uri> opened});

/// Opens the sheet that does [kind] to [proposal], with [accounts] in the
/// wallet holding [balances], a token each unless given. Unless [settle], it
/// is left with what still moves, once it has slid in.
Future<_Sheet> _open(
  WidgetTester tester,
  MultisigActionKind kind,
  MultisigProposal proposal, {
  List<Account> accounts = const [mainAccount],
  FakeSendChain? chain,
  FakeUserApproval? approval,
  Map<String, BigInt>? balances,
  bool settle = true,
}) async {
  final sheet = (chain: chain ?? FakeSendChain(), approval: approval ?? FakeUserApproval(), opened: <Uri>[]);
  sheet.chain.openProposals = [proposal];
  await pumpShell(
    tester,
    overrides: [
      ...shellOverrides(
        accounts: accounts,
        settings: FakeSettingsService(activeAccount: MultisigDisplayAccount(_team), multisigs: [_team]),
        balances: balances ?? oneTokenEach,
        chain: sheet.chain,
        approval: sheet.approval,
      ),
      openExternalUrlProvider.overrideWithValue((url) async => sheet.opened.add(url)),
    ],
  );
  await _container(
    tester,
  ).read(proposalActionTargetProvider.notifier).open(ProposalActionTarget(kind: kind, msig: _team, proposal: proposal));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(seconds: 2));
  }
  return sheet;
}

/// Where the sheet's buttons stand.
Rect _buttons(WidgetTester tester) => tester.getRect(_inSheet(find.byKey(ProposalActionSheet.confirmKey)));

SheetButton _button(WidgetTester tester, Key key) => tester.widget<SheetButton>(_inSheet(find.byKey(key)));

bool _offered(WidgetTester tester, Key key) {
  final button = _button(tester, key);
  return !button.isDisabled;
}

/// The pop-up of who signs.
PopUpButton<String> _signers(WidgetTester tester) =>
    tester.widget<PopUpButton<String>>(_inSheet(find.byKey(ProposalActionSheet.signerKey)));

/// Chooses [name] in the pop-up of who signs; unless [settle], what moves
/// after it is left moving.
Future<void> _choose(WidgetTester tester, String name, {bool settle = true}) async {
  await tester.tap(_inSheet(find.byKey(ProposalActionSheet.signerKey)));
  await tester.pumpAndSettle();
  await tester.tap(find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text(name)));
  if (settle) await tester.pumpAndSettle();
}

Future<void> _confirm(WidgetTester tester) async {
  await tester.tap(_inSheet(find.byKey(ProposalActionSheet.confirmKey)));
  await tester.pumpAndSettle();
}

/// What the wallet learned of the action sent in [hash].
Future<void> _settle(WidgetTester tester, String hash, MultisigActionConfirmation outcome) async {
  _container(tester).read(multisigActionConfirmationsProvider.notifier).settle(hash, outcome);
  await tester.pumpAndSettle();
}

void main() {
  group('the review', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());

      expectSheetFrame(tester);
    });
    testOnMac('its lines fade their edges', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());

      expectScrollingFades(tester, find.byType(ProposalActionSheet));
    });

    testOnMac('approve: what it approves, to whom, who signs, how far it gets, and who pays the fee', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());

      expect(_inSheet(find.text(_l10n.desktopProposalApproving.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_sent.recipient!)), findsOne);
      for (final label in [_l10n.desktopProposalSignsAs, _l10n.swapReviewNetworkFee]) {
        expect(_inSheet(find.text(label)), findsOne, reason: label);
      }
      // The sheet's header names the multisig: no line repeats it.
      expect(_inSheet(find.text(_l10n.activityTxMultisigLabel)), findsNothing);
      expect(_inSheet(find.text(mainAccount.name)), findsWidgets);
      expect(
        _inSheet(
          find.text(
            _l10n.desktopProposalApprovalsChange(_l10n.desktopProposeCountOf(1, 2), _l10n.desktopProposeCountOf(2, 2)),
          ),
        ),
        findsOne,
      );
      expect(_inSheet(find.text(_l10n.desktopProposePays)), findsOne);
      expect(_inSheet(find.text(_money(tester, FakeSendChain.usualFee))), findsNWidgets(2));
      expect(_button(tester, ProposalActionSheet.confirmKey).label, _l10n.multisigApproveButton);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
    });

    testOnMac('a call that moves nothing: its name and fields stand where the amount would', (tester) async {
      final bytes = corpusCall('ReversibleTransfers.set_high_security');
      final chain = FakeSendChain()..proposalCall = (_) async => bytes;
      await _open(tester, MultisigActionKind.approve, _proposal(callRaw: bytes), chain: chain);

      final call = MultisigProposal.decodeProposalCall(bytes);
      final name = DecodedCallHeadline.of(call, amountText: (_) => throw StateError('moves nothing')).primary;
      expect(_inSheet(find.text(name)), findsOne);
      expect(_inSheet(find.byType(ProposalCallFields)), findsOne);
    });

    testOnMac('while the call is read from the chain: no line says so, the fee and what is paid turn, '
        'and Approve waits for it where it will stand', (tester) async {
      final held = Completer<List<int>>();
      final chain = FakeSendChain()..proposalCall = (_) => held.future;
      await _open(tester, MultisigActionKind.approve, _proposal(), chain: chain, settle: false);

      expect(_inSheet(find.text(_l10n.multisigProposalCallLoading)), findsNothing);
      expect(_inSheet(find.byType(Loader)), findsNWidgets(2));
      expect(_inSheet(find.text(_l10n.desktopProposePays)), findsOne);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse);
      expect(chain.actionQuotes, isEmpty, reason: 'the fee waits for the call');
      final before = _buttons(tester);

      held.complete(corpusCall('Balances.transfer_allow_death'));
      await tester.pumpAndSettle();

      expect(_inSheet(find.byType(Loader)), findsNothing);
      expect(_inSheet(find.text(_money(tester, FakeSendChain.usualFee))), findsNWidgets(2));
      expect(_buttons(tester), before, reason: 'the buttons stay where they stood');
      expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
    });

    for (final (kind, proposal) in [
      (MultisigActionKind.approve, _proposal()),
      (
        MultisigActionKind.execute,
        _proposal(status: MultisigProposalStatus.approved, approvals: const ['qzOther', 'qzSavings']),
      ),
    ]) {
      testOnMac('${kind.name}, choosing another signer: the call is not read again, no line says so, the fee '
          'and what is paid stand, turning beside them, and it waits until the new fee is known', (tester) async {
        var reads = 0;
        final chain = FakeSendChain()
          ..proposalCall = (_) async {
            reads++;
            return corpusCall('Balances.transfer_allow_death');
          };
        await _open(tester, kind, proposal, chain: chain, accounts: const [mainAccount, savingsAccount]);
        expect(reads, 1);
        final before = _buttons(tester);
        final newFee = Completer<BigInt>();
        chain.actionFee = () => newFee.future;

        await _choose(tester, savingsAccount.name, settle: false);
        await tester.pump();
        await tester.pump();

        expect(reads, 1, reason: 'the call is the one already read');
        expect(_inSheet(find.text(_l10n.multisigProposalCallLoading)), findsNothing);
        expect(_inSheet(find.text(_money(tester, FakeSendChain.usualFee))), findsNWidgets(2));
        // The user's pick (hand test, 2026-11-25): the fee before stands, a
        // spinner beside it, in place of #827's still figure.
        expect(_inSheet(find.byType(Loader)), findsNWidgets(2));
        expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse, reason: 'its fee is not known yet');
        expect(_buttons(tester), before);

        newFee.complete(FakeSendChain.usualFee * BigInt.two);
        await tester.pumpAndSettle();

        expect(_inSheet(find.text(_money(tester, FakeSendChain.usualFee * BigInt.two))), findsNWidgets(2));
        expect(_inSheet(find.byType(Loader)), findsNothing);
        expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
        expect(_buttons(tester), before);
      });

      testOnMac('${kind.name}, choosing a signer that cannot pay: never offered, before its fee is known or after', (
        tester,
      ) async {
        final chain = FakeSendChain();
        await _open(
          tester,
          kind,
          proposal,
          chain: chain,
          accounts: const [mainAccount, savingsAccount],
          balances: {...oneTokenEach, savingsAccount.accountId: BigInt.one},
        );
        final newFee = Completer<BigInt>();
        chain.actionFee = () => newFee.future;

        await _choose(tester, savingsAccount.name, settle: false);
        await tester.pump();
        await tester.pump();

        expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse);

        newFee.complete(FakeSendChain.usualFee);
        await tester.pumpAndSettle();

        expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse);
        expect(_inSheet(find.text(_l10n.multisigProposeFeePayerInsufficient)), findsOne);
      });
    }

    for (final (kind, proposal) in [
      (MultisigActionKind.approve, _proposal()),
      (
        MultisigActionKind.execute,
        _proposal(status: MultisigProposalStatus.approved, approvals: const ['qzOther', 'qzSavings']),
      ),
      (MultisigActionKind.cancel, _proposal(proposer: 'qzMain')),
    ]) {
      testOnMac('${kind.name}: while its first fee is estimated, the fee and what is paid turn and it waits', (
        tester,
      ) async {
        final fee = Completer<BigInt>();
        final chain = FakeSendChain()..actionFee = () => fee.future;
        await _open(tester, kind, proposal, chain: chain, settle: false);

        expect(_inSheet(find.byType(Loader)), findsNWidgets(2));
        expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse);

        fee.complete(FakeSendChain.usualFee);
        await tester.pumpAndSettle();

        expect(_inSheet(find.byType(Loader)), findsNothing);
        expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
      });
    }

    testOnMac('a reversible transfer: what it is and its window, beside the amount and to whom', (tester) async {
      final bytes = corpusCall('ReversibleTransfers.schedule_transfer_with_delay');
      final chain = FakeSendChain()..proposalCall = (_) async => bytes;
      await _open(tester, MultisigActionKind.approve, _proposal(callRaw: bytes), chain: chain);

      final call = MultisigProposal.decodeProposalCall(bytes);
      expect(call.summary?.reversible, isTrue, reason: 'the sample is a reversible transfer');
      expect(_inSheet(find.text(call.displayTitle)), findsOne);
      expect(_inSheet(find.text('Reversible for')), findsOne);
      expect(_inSheet(find.text('Destination')), findsNothing, reason: 'the recipient is already said');
      expect(_inSheet(find.text('Amount')), findsNothing, reason: 'the amount is already said');
    });

    testOnMac('a call that cannot be read: said in ember, and Approve unavailable', (tester) async {
      final chain = FakeSendChain()..proposalCall = (_) async => throw StateError('not on chain');
      await _open(tester, MultisigActionKind.approve, _proposal(), chain: chain);

      expect(_inSheet(find.text(_l10n.multisigProposalCallUnavailable)), findsOne);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse);
    });

    testOnMac('a fee that cannot be estimated: said, and Approve still offered', (tester) async {
      final chain = FakeSendChain()..actionFee = () async => throw StateError('no fee');
      await _open(tester, MultisigActionKind.approve, _proposal(), chain: chain);

      expect(_inSheet(find.text(_l10n.multisigFeeEstimateUnavailable)), findsOne);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
    });

    testOnMac('two accounts here can approve: a choice, the first chosen; the other is priced and approves', (
      tester,
    ) async {
      final sheet = await _open(
        tester,
        MultisigActionKind.approve,
        _proposal(),
        accounts: const [mainAccount, savingsAccount],
      );

      expect(_signers(tester).items.map((item) => item.label), [mainAccount.name, savingsAccount.name]);
      expect(_signers(tester).value, mainAccount.accountId);
      expect(sheet.chain.actionQuotes.map((quote) => quote.$2), ['qzMain']);

      await _choose(tester, savingsAccount.name);
      expect(sheet.chain.actionQuotes.map((quote) => quote.$2), ['qzMain', 'qzSavings']);

      await _confirm(tester);

      expect(sheet.chain.actions.map((action) => (action.$1, action.$2)), [('approve', 'qzSavings')]);
    });

    testOnMac('a cold wallet account beside one whose key is here: both a choice, the first chosen', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal(), accounts: const [mainAccount, vaultAccount]);

      expect(_signers(tester).items.map((item) => item.label), [mainAccount.name, vaultAccount.name]);
      expect(_signers(tester).value, mainAccount.accountId);
    });

    testOnMac('choosing the cold wallet account prices its fee', (tester) async {
      final sheet = await _open(
        tester,
        MultisigActionKind.approve,
        _proposal(),
        accounts: const [mainAccount, vaultAccount],
      );

      await _choose(tester, vaultAccount.name);

      expect(sheet.chain.actionQuotes.map((quote) => quote.$2), ['qzMain', 'qzVault']);
      expect(_signers(tester).value, vaultAccount.accountId);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
    });

    testOnMac('one account here can approve: it is named, with nothing to choose', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());

      expect(_inSheet(find.byKey(ProposalActionSheet.signerKey)), findsNothing);
      expect(_inSheet(find.text(_l10n.desktopProposalSignsAs)), findsOne);
      expect(_inSheet(find.text(mainAccount.name)), findsWidgets);
    });

    testOnMac('execute: every approval it needs, and Execute', (tester) async {
      await _open(
        tester,
        MultisigActionKind.execute,
        _proposal(status: MultisigProposalStatus.approved, approvals: const ['qzOther', 'qzSavings']),
      );

      expect(_inSheet(find.text(_l10n.desktopProposalExecuting.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposeCountOf(2, 2))), findsOne);
      expect(_button(tester, ProposalActionSheet.confirmKey).label, _l10n.multisigExecuteButton);
    });

    testOnMac('execute, with two accounts here: a choice, the member first; the other is priced and executes', (
      tester,
    ) async {
      final sheet = await _open(
        tester,
        MultisigActionKind.execute,
        _proposal(status: MultisigProposalStatus.approved, approvals: const ['qzOther', 'qzSavings']),
        accounts: const [savingsAccount, mainAccount],
      );

      expect(_signers(tester).items.map((item) => item.label), [mainAccount.name, savingsAccount.name]);
      expect(_signers(tester).value, mainAccount.accountId);
      expect(sheet.chain.actionQuotes.map((quote) => quote.$2), ['qzMain']);

      await _choose(tester, savingsAccount.name);
      expect(sheet.chain.actionQuotes.map((quote) => quote.$2), ['qzMain', 'qzSavings']);

      await _confirm(tester);

      expect(sheet.chain.actions.map((action) => (action.$1, action.$2)), [('execute', 'qzSavings')]);
    });

    for (final (kind, proposal) in [
      (MultisigActionKind.approve, _proposal()),
      (
        MultisigActionKind.execute,
        _proposal(status: MultisigProposalStatus.approved, approvals: const ['qzOther', 'qzSavings']),
      ),
      (MultisigActionKind.cancel, _proposal(proposer: 'qzMain')),
    ]) {
      testOnMac('${kind.name}: the header names the multisig, and no line repeats it', (tester) async {
        await _open(tester, kind, proposal);

        expect(_inSheet(find.text(_team.name)), findsOne);
        expect(_inSheet(find.text(_l10n.activityTxMultisigLabel)), findsNothing);
      });
    }

    testOnMac('cancel: in ember, the phone\'s sentence, the deposit refunded, Keep or Cancel Proposal', (tester) async {
      await _open(tester, MultisigActionKind.cancel, _proposal(proposer: 'qzMain'));

      expect(_inSheet(find.text(_l10n.desktopProposalCancelling.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.multisigCancelConfirmBody)), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposalDepositRefunded)), findsOne);
      expect(_button(tester, ProposalActionSheet.dismissKey).label, _l10n.multisigCancelConfirmKeep);
      final confirm = _button(tester, ProposalActionSheet.confirmKey);
      expect(confirm.label, _l10n.multisigCancelProposalButton);
      expect(confirm.kind, SheetButtonKind.destructive);
    });

    testOnMac('cancel, proposed by another account here: it signs, is priced, and cancels', (tester) async {
      final sheet = await _open(
        tester,
        MultisigActionKind.cancel,
        _proposal(proposer: 'qzSavings'),
        accounts: const [mainAccount, savingsAccount],
      );

      expect(_inSheet(find.text(savingsAccount.name)), findsWidgets);
      expect(sheet.chain.actionQuotes.map((quote) => quote.$2), ['qzSavings']);

      await _confirm(tester);

      expect(sheet.chain.actions.map((action) => (action.$1, action.$2)), [('cancel', 'qzSavings')]);
    });
  });

  group('what the signer holds', () {
    testOnMac('less than the fee: said beside the buttons, and Confirm unavailable', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal(), balances: {...oneTokenEach, 'qzMain': BigInt.one});

      expect(_inSheet(find.text(_l10n.multisigProposeFeePayerInsufficient)), findsOne);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse);
    });

    testOnMac('the first choice cannot pay: choosing one that can clears it, and that one approves', (tester) async {
      final sheet = await _open(
        tester,
        MultisigActionKind.approve,
        _proposal(),
        accounts: const [mainAccount, savingsAccount],
        balances: {...oneTokenEach, 'qzMain': BigInt.one},
      );
      expect(_inSheet(find.text(_l10n.multisigProposeFeePayerInsufficient)), findsOne);

      await _choose(tester, savingsAccount.name);

      expect(_inSheet(find.text(_l10n.multisigProposeFeePayerInsufficient)), findsNothing);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
      await _confirm(tester);
      expect(sheet.chain.actions.map((action) => (action.$1, action.$2)), [('approve', 'qzSavings')]);
    });
  });

  group('confirming', () {
    testOnMac('a declined approval: still the review, approval required, nothing sent', (tester) async {
      final approval = FakeUserApproval()..answer = () async => ApprovalResult.declined;
      final sheet = await _open(tester, MultisigActionKind.approve, _proposal(), approval: approval);

      await _confirm(tester);

      expect(approval.reasons, [_l10n.multisigApproveAuthReason]);
      expect(_inSheet(find.text(_l10n.multisigAuthRequired)), findsOne);
      expect(sheet.chain.actions, isEmpty);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);
    });

    testOnMac('no login password set up: Approve unavailable, with the note to set one', (tester) async {
      await _open(
        tester,
        MultisigActionKind.approve,
        _proposal(),
        approval: FakeUserApproval()..availabilityAnswer = ApprovalAvailability.notSetUp,
      );

      expect(_offered(tester, ProposalActionSheet.confirmKey), isFalse);
      expect(_inSheet(find.text(approvalNotSetUpNote(_l10n))), findsOne);
    });

    testOnMac('an approval prompt that fails: said beside the buttons, nothing sent, and the sheet can be closed', (
      tester,
    ) async {
      final approval = FakeUserApproval()..answer = () async => throw StateError('the prompt could not be shown');
      final sheet = await _open(tester, MultisigActionKind.approve, _proposal(), approval: approval);

      await _confirm(tester);

      expect(_inSheet(find.text(_l10n.multisigApproveFailed)), findsOne);
      expect(sheet.chain.actions, isEmpty);
      expect(_offered(tester, ProposalActionSheet.dismissKey), isTrue);
      await tester.tap(_inSheet(find.byKey(ProposalActionSheet.dismissKey)));
      await tester.pumpAndSettle();
      expect(find.byType(ProposalActionSheet), findsNothing);
    });

    testOnMac('a failed submission: said beside the buttons, and trying again sends it', (tester) async {
      final chain = FakeSendChain()..submitAction = () async => throw StateError('rejected');
      await _open(tester, MultisigActionKind.approve, _proposal(), chain: chain);

      await _confirm(tester);
      expect(_inSheet(find.text(_l10n.multisigApproveFailed)), findsOne);
      expect(chain.actions, isEmpty);

      chain.submitAction = () async => '0xaction';
      await _confirm(tester);

      expect(chain.actions.map((action) => action.$1), ['approve']);
      expect(_inSheet(find.text(_l10n.desktopProposeConfirming.toUpperCase())), findsOne);
    });

    // The wallet lists an approval as pending before it is broadcast, which
    // holds its fee back from the account that signs it.
    testOnMac('while it is sent, the sheet does not say its signer cannot pay the fee the approval itself holds '
        'back; then the receipt', (tester) async {
      final held = Completer<String>();
      final proposal = _proposal();
      final chain = FakeSendChain();
      chain.submitAction = () {
        _container(tester)
            .read(pendingMultisigApprovalsProvider.notifier)
            .add(
              PendingMultisigApprovalEvent.fromProposal(
                msig: _team,
                proposal: proposal,
                approverId: mainAccount.accountId,
                fee: FakeSendChain.usualFee,
              ),
            );
        return held.future;
      };
      // Main holds the fee, and less than two of it.
      await _open(
        tester,
        MultisigActionKind.approve,
        proposal,
        chain: chain,
        balances: {...oneTokenEach, mainAccount.accountId: FakeSendChain.usualFee + BigInt.one},
      );
      expect(_inSheet(find.text(_l10n.multisigProposeFeePayerInsufficient)), findsNothing);
      expect(_offered(tester, ProposalActionSheet.confirmKey), isTrue);

      await tester.tap(_inSheet(find.byKey(ProposalActionSheet.confirmKey)));
      await tester.pump();
      await tester.pump();

      expect(_button(tester, ProposalActionSheet.confirmKey).isLoading, isTrue);
      expect(
        _container(tester).read(effectiveBalanceProviderFamily(mainAccount.accountId)).value,
        BigInt.one,
        reason: 'the fee is held back',
      );
      expect(_inSheet(find.text(_l10n.multisigProposeFeePayerInsufficient)), findsNothing);

      held.complete('0xaction');
      await tester.pumpAndSettle();

      expect(_inSheet(find.text(_l10n.desktopProposeConfirming.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.multisigProposeFeePayerInsufficient)), findsNothing);
    });

    testOnMac('while it is sent, the sheet cannot be closed', (tester) async {
      final held = Completer<String>();
      final chain = FakeSendChain()..submitAction = () => held.future;
      await _open(tester, MultisigActionKind.approve, _proposal(), chain: chain);

      await tester.tap(_inSheet(find.byKey(ProposalActionSheet.confirmKey)));
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();

      expect(find.byType(ProposalActionSheet), findsOne);
      held.complete('0xaction');
      await tester.pumpAndSettle();

      // Once it has gone out, Escape closes the sheet as it closes any.
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ProposalActionSheet), findsNothing);
    });
  });

  group('the receipt follows what became of it', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());
      await _confirm(tester);

      expectSheetFrame(tester);
    });
    testOnMac('its lines fade their edges', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());
      await _confirm(tester);

      expectScrollingFades(tester, find.byType(ProposalActionSheet));
    });

    testOnMac('approve: Confirming, then Approved, and it can be executed', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());
      await _confirm(tester);
      final what = _money(tester, _sent.amount);

      expect(_inSheet(find.text(_l10n.desktopProposeConfirming.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposalApprovingTitle(what))), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposalApprovalWaiting)), findsOne);

      await _settle(tester, '0xaction', MultisigActionConfirmation.confirmed);

      expect(_inSheet(find.text(_l10n.desktopProposalApproved.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposalApprovedTitle(what))), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposalReadyToExecute)), findsOne);
      expect(_inSheet(find.text(_l10n.activityTxMultisigLabel)), findsNothing);
      expect(_inSheet(find.text(_l10n.desktopProposalSignedAs)), findsOne);
    });

    testOnMac('approve, short of what it needs: how many more approvals', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal(approvals: const []));
      await _confirm(tester);
      await _settle(tester, '0xaction', MultisigActionConfirmation.confirmed);

      expect(_inSheet(find.text(_l10n.desktopProposalApprovalsNeeded(1))), findsOne);
    });

    testOnMac('execute, done by another signer first: said in sand, with what it cost', (tester) async {
      await _open(
        tester,
        MultisigActionKind.execute,
        _proposal(status: MultisigProposalStatus.approved, approvals: const ['qzOther', 'qzSavings']),
      );
      await _confirm(tester);
      await _settle(tester, '0xaction', MultisigActionConfirmation.executedByAnother);

      expect(_inSheet(find.text(_l10n.desktopProposalExecutedByAnother.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposalExecutedTitle(_money(tester, _sent.amount)))), findsOne);
      expect(_inSheet(find.text(_l10n.desktopProposalExecutedByAnotherBody)), findsOne);
    });

    testOnMac('execute, its call failed on the chain: said in ember, nothing went through, the fee was paid', (
      tester,
    ) async {
      await _open(
        tester,
        MultisigActionKind.execute,
        _proposal(status: MultisigProposalStatus.approved, approvals: const ['qzOther', 'qzSavings']),
      );
      await _confirm(tester);
      await _settle(tester, '0xaction', MultisigActionConfirmation.callFailed);

      final ember = tester.element(find.byType(ProposalActionSheet)).colorsV3.semanticEmber;
      expect(_inSheet(find.text(_l10n.desktopProposalExecutionFailed.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.multisigStatusExecuted.toUpperCase())), findsNothing);
      expect(_inSheet(find.text(_l10n.desktopProposalExecutionFailedTitle(_money(tester, _sent.amount)))), findsOne);
      final body = tester.widget<Text>(_inSheet(find.text(_l10n.desktopProposalExecutionFailedBody)));
      expect(body.style?.color, ember);
      expect(tester.widget<SendTotal>(_inSheet(find.byType(SendTotal))).label, _l10n.desktopProposePaid);
    });

    testOnMac('not confirmed: said in ember, with the phone\'s sentence', (tester) async {
      await _open(tester, MultisigActionKind.approve, _proposal());
      await _confirm(tester);
      await _settle(tester, '0xaction', MultisigActionConfirmation.unconfirmed);

      expect(_inSheet(find.text(_l10n.desktopProposeNotConfirmed.toUpperCase())), findsOne);
      expect(_inSheet(find.text(_l10n.multisigApprovalTimeoutToast)), findsOne);
    });

    testOnMac('View in Explorer opens the proposal\'s page; Done closes the sheet', (tester) async {
      final proposal = _proposal();
      final sheet = await _open(tester, MultisigActionKind.approve, proposal);
      await _confirm(tester);

      await tester.tap(_inSheet(find.byKey(ProposalActionSheet.explorerKey)));
      await tester.pumpAndSettle();
      expect(sheet.opened, [
        Uri.parse('${AppConstants.explorerEndpoint}/multisig-proposals/${proposal.explorerProposalId}'),
      ]);

      await tester.tap(_inSheet(find.byKey(ProposalActionSheet.doneKey)));
      await tester.pumpAndSettle();
      expect(find.byType(ProposalActionSheet), findsNothing);
      expect(_container(tester).read(shellSheetProvider), isNull);
    });
  });
}
