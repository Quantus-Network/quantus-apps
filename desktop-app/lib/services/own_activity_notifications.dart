import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/models/wallet_presence.dart';
import 'package:quantus_desktop_wallet/providers/background_mode_provider.dart';
import 'package:quantus_desktop_wallet/providers/wallet_presence_provider.dart';
import 'package:quantus_desktop_wallet/services/notification_delivery.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/models/notification_models.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/encrypted_send_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/multisig_action_confirmations_provider.dart';
import 'package:wallet_core/providers/multisig_proposal_confirmations_provider.dart';
import 'package:wallet_core/providers/multisig_providers.dart';
import 'package:wallet_core/providers/pending_multisig_approvals_provider.dart';
import 'package:wallet_core/providers/pending_multisig_cancellations_provider.dart';
import 'package:wallet_core/providers/pending_multisig_executions_provider.dart';
import 'package:wallet_core/providers/pending_multisig_proposals_provider.dart';
import 'package:wallet_core/providers/pending_transactions_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/send/send_strategy.dart';
import 'package:wallet_core/services/extrinsic_indexer_polling_service.dart';
import 'package:wallet_core/services/pending_transaction_polling_service.dart';
import 'package:wallet_core/services/telemetry.dart';
import 'package:wallet_core/services/wallet_session.dart';

/// An Encrypted send handed to the node: one transaction for each batch of
/// its inputs.
class _EncryptedSend {
  _EncryptedSend({required this.account, required this.amount, required List<String> hashes})
    : lastHash = hashes.last,
      unseen = {...hashes};

  final Account account;
  final BigInt amount;

  /// What the account's history knows the send by.
  final String lastHash;

  /// The transactions the chain has not shown yet.
  final Set<String> unseen;

  bool readFailureReported = false;
}

enum _ActionKind { approve, execute, cancel }

/// An approval, execution or cancellation broadcast from here, with the
/// proposal it was for.
typedef _SentAction = ({_ActionKind kind, String multisigAddress, BigInt amount, String recipient});

/// Notifies what this computer itself did, once the chain has had its say: a
/// Transparent or Encrypted send confirmed, failed or not seen in time, a
/// proposal made here created or not seen in time, and an approval, execution
/// or cancellation sent from here done, not seen in time, or beaten by
/// another signer's execution.
///
/// What happens elsewhere (funds received, what other signers do) is for
/// remote notifications.
class OwnActivityNotifications {
  OwnActivityNotifications(this._ref) {
    _ref.listen(pendingTransactionsProvider, (_, sends) => _onSends(sends));
    _ref.listen(pendingMultisigProposalsProvider, (_, proposals) => _onProposals(proposals));
    _ref.listen(
      multisigProposalConfirmationsProvider,
      (previous, settled) => _onSettled(previous ?? const {}, settled),
    );
    _ref.listen(pendingMultisigApprovalsProvider, (_, approvals) {
      for (final approval in approvals) {
        _rememberAction(approval.extrinsicHash, _ActionKind.approve, approval.multisigAddress, approval);
      }
    });
    _ref.listen(pendingMultisigExecutionsProvider, (_, executions) {
      for (final execution in executions) {
        _rememberAction(execution.extrinsicHash, _ActionKind.execute, execution.multisigAddress, execution);
      }
    });
    _ref.listen(pendingMultisigCancellationsProvider, (_, cancellations) {
      for (final cancellation in cancellations) {
        _rememberAction(cancellation.extrinsicHash, _ActionKind.cancel, cancellation.multisigAddress, cancellation);
      }
    });
    _ref.listen(
      multisigActionConfirmationsProvider,
      (previous, settled) => _onActionsSettled(previous ?? const {}, settled),
    );
    _ref.listen(walletPresenceProvider, (_, presence) {
      if (presence.value != WalletPresence.none) return;
      _stopWatchingEncryptedSends();
      _encryptedSendHashes.clear();
    });
    _ref.onDispose(() => _encryptedSendWatch.dispose());
  }

  final Ref _ref;

  NotificationDelivery get _delivery => _ref.read(notificationDeliveryProvider);

  /// The Encrypted sends handed to the node and not yet seen on the chain, by
  /// the hash of the last transaction of each.
  final _encryptedSends = <String, _EncryptedSend>{};

  /// The transactions of the Encrypted sends this computer handed to the node.
  final _encryptedSendHashes = <String>{};

  /// Whether [hash] is a transaction of an Encrypted send this computer
  /// handed to the node: what it paid an account of the wallet is the
  /// person's own send, not something received.
  bool isEncryptedSendFromHere(String hash) => _encryptedSendHashes.contains(hash);

  late final _encryptedSendWatch = ExtrinsicIndexerPollingService<_EncryptedSend, void>(
    _ref,
    ExtrinsicIndexerPollingConfig(
      logPrefix: '[EncryptedSendNotification]',
      getId: (send) => send.lastHash,
      getExtrinsicHash: (send) => send.lastHash,
      isStillPending: (_, id) => _encryptedSends.containsKey(id),
      removePending: (_, id) => _giveUpOnEncryptedSend(id),
      // The notification says so.
      showTimeoutToast: (_) {},
      confirmIfIndexed: (_, _, send) => _confirmEncryptedSend(send),
    ),
  );

  /// The broadcast sends being watched, by id, with when each was broadcast.
  final _sends = <String, ({PendingTransactionEvent send, DateTime broadcastAt})>{};

  /// The proposals broadcast from here, by the hash of the transaction each
  /// was sent in. Kept until their outcome is known: a created proposal
  /// leaves the pending proposals before that.
  final _proposals = <String, PendingMultisigProposalEvent>{};

  /// The approvals, executions and cancellations broadcast from here, by the
  /// hash of the transaction each was sent in. Kept until their outcome is
  /// known: one seen done leaves its pending list before that.
  final _actions = <String, _SentAction>{};

  void _onSends(List<PendingTransactionEvent> sends) {
    final now = clock.now();
    for (final send in sends) {
      final watched = _sends[send.id];
      switch (send.transactionState) {
        case TransactionState.pending when watched == null:
          _sends[send.id] = (send: send, broadcastAt: now);
        case TransactionState.inHistory when watched != null:
          _sends.remove(send.id);
          _delivery.holdWhile(_notifySent(send));
        case TransactionState.failed when watched != null:
          _sends.remove(send.id);
          // The amount it was recorded with: what it set out to send.
          _notifySend(
            send,
            amount: send.amount,
            title: (l10n, _) => l10n.desktopNotificationSendFailedTitle,
            body: (l10n, amount, account) => l10n.desktopNotificationSendFailedBody(amount, account),
          );
        default:
          break;
      }
    }
    final present = {for (final send in sends) send.id};
    for (final id in _sends.keys.where((id) => !present.contains(id)).toList()) {
      final (:send, :broadcastAt) = _sends.remove(id)!;
      // Gone unfound: the wallet gave up on it, which it does only once it
      // has watched for the whole time. A wipe empties the list at any time.
      if (now.difference(broadcastAt) < PendingTransactionPollingService.timeout) continue;
      _notifySend(
        send,
        amount: send.amount,
        title: (l10n, _) => l10n.desktopNotificationSendNotConfirmedTitle,
        body: (l10n, amount, account) => l10n.desktopNotificationSendNotConfirmedBody(amount, account),
      );
    }
  }

  /// Notifies [send] as sent, with the amount the chain moved: a Max send
  /// is recorded with an estimate, as the chain sizes it at inclusion, and
  /// its record is not corrected when it is found.
  Future<void> _notifySent(PendingTransactionEvent send) async {
    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    final TransactionEvent? indexed;
    try {
      final hash = send.extrinsicHash;
      if (hash == null) throw StateError('A broadcast send has no transaction hash: ${send.id}');
      indexed = await _ref
          .read(chainHistoryServiceProvider)
          .searchByExtrinsicHash(extrinsicHash: hash, isReversible: send.isReversible);
      if (indexed == null) throw StateError('The indexer does not hold the send it was found in: ${send.id}');
    } catch (e) {
      // Without the amount the chain moved there is nothing true to say.
      quantusPrint('Not notifying a confirmed send whose amount could not be read: $e');
      _ref.read(telemetryProvider).sendError('desktop_notification_sent_amount_unread', error: e);
      return;
    }
    if (!await session.survivesReset(ticket, dropping: 'notifying the send ${send.id}')) return;
    _notifySend(
      send,
      amount: indexed.amount,
      title: (l10n, amount) => l10n.desktopNotificationSentTitle(amount),
      body: (l10n, _, account) => l10n.desktopNotificationSentBody(account),
    );
  }

  /// Takes in the transactions an Encrypted send has handed to the chain so
  /// far, from the sheet that runs it. A send of several batches pays with
  /// the first while it still proves the next, and one that fails later has
  /// paid them all the same: what they pay one of the wallet's own accounts
  /// is this send, never something received.
  void onEncryptedSendSubmitted(Iterable<String> hashes) => _encryptedSendHashes.addAll(hashes);

  /// Takes in how an Encrypted send's proving ended, from the sheet that runs
  /// it: listening to the proving from here would keep it alive after the
  /// sheet has gone.
  ///
  /// A send handed over is only in the node's pool, so it is notified once
  /// the chain holds every one of its transactions. One the person cancelled
  /// is not notified: the sheet in front of them says what became of it.
  void onEncryptedSendEnded({required Account account, required BigInt amount, required EncryptedSendState send}) {
    onEncryptedSendSubmitted(send.txHashes);
    switch (send.phase) {
      case EncryptedSendPhase.succeeded:
        if (send.txHashes.isEmpty) {
          final error = StateError('An Encrypted send was handed over with no transaction');
          quantusPrint('Not notifying: $error');
          _ref.read(telemetryProvider).sendError('desktop_notification_encrypted_send_no_hash', error: error);
          return;
        }
        final watched = _EncryptedSend(account: account, amount: amount, hashes: send.txHashes);
        _encryptedSends[watched.lastHash] = watched;
        // Work under way until its notification is on its way.
        _ref.read(workHoldsProvider.notifier).hold(watched);
        _encryptedSendWatch.startPolling(null, watched);
      case EncryptedSendPhase.failed:
        // Some of its batches may have paid before it failed; only the
        // error's text says.
        _notifyFrom(
          account.accountId,
          id: 'encrypted_${clock.now().microsecondsSinceEpoch}',
          extrinsicHash: null,
          amount: amount,
          title: (l10n, _) => l10n.desktopNotificationSendFailedTitle,
          body: (l10n, amount, account) => l10n.desktopNotificationEncryptedSendFailedBody(amount, account),
        );
      case EncryptedSendPhase.planStale:
        _notifyFrom(
          account.accountId,
          id: 'encrypted_${clock.now().microsecondsSinceEpoch}',
          extrinsicHash: null,
          amount: amount,
          title: (l10n, _) => l10n.desktopNotificationSendFailedTitle,
          body: (l10n, amount, account) => l10n.desktopNotificationSendFailedBody(amount, account),
        );
      case EncryptedSendPhase.idle ||
          EncryptedSendPhase.running ||
          EncryptedSendPhase.canceling ||
          EncryptedSendPhase.cancelled:
        break;
    }
  }

  /// Whether the chain holds all of [send] by now, in which case it is
  /// notified. Answers true too for a send no longer watched.
  Future<bool> _confirmEncryptedSend(_EncryptedSend send) async {
    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    final history = _ref.read(chainHistoryServiceProvider);
    try {
      for (final hash in send.unseen.toList()) {
        if (!_encryptedSends.containsKey(send.lastHash)) return true;
        if (await history.searchByExtrinsicHash(extrinsicHash: hash, isReversible: false) == null) return false;
        send.unseen.remove(hash);
      }
    } catch (e) {
      quantusPrint('Reading an Encrypted send from the indexer failed: $e');
      if (!send.readFailureReported && _ref.mounted) {
        send.readFailureReported = true;
        _ref.read(telemetryProvider).sendError('desktop_notification_encrypted_send_unread', error: e);
      }
      return false;
    }
    if (!await session.survivesReset(ticket, dropping: 'the Encrypted send ${send.lastHash}')) return true;
    if (_encryptedSends.remove(send.lastHash) == null || !_ref.mounted) return true;
    try {
      await _reloadEncryptedState(send.account.walletIndex);
      if (!await session.survivesReset(ticket, dropping: 'notifying the Encrypted send ${send.lastHash}')) return true;
      if (!_ref.mounted) return true;
      _notifyFrom(
        send.account.accountId,
        id: send.lastHash,
        extrinsicHash: send.lastHash,
        amount: send.amount,
        title: (l10n, amount) => l10n.desktopNotificationSentTitle(amount),
        body: (l10n, _, account) => l10n.desktopNotificationSentBody(account),
      );
    } finally {
      _releaseEncryptedSend(send);
    }
    return true;
  }

  void _releaseEncryptedSend(_EncryptedSend send) {
    if (_ref.mounted) _ref.read(workHoldsProvider.notifier).release(send);
  }

  /// Reads the account's state again, for a click on the notification to find
  /// the send in its history. A read that fails does not undo the send.
  Future<void> _reloadEncryptedState(int walletIndex) async {
    final state = encryptedStateProvider(walletIndex);
    _ref.invalidate(state);
    try {
      await _ref.read(state.future);
    } catch (e) {
      quantusPrint('Reading the Encrypted account after its send failed: $e');
      if (_ref.mounted) {
        _ref.read(telemetryProvider).sendError('desktop_notification_encrypted_reload_failed', error: e);
      }
    }
  }

  void _giveUpOnEncryptedSend(String id) {
    final send = _encryptedSends.remove(id);
    if (send == null) return;
    try {
      _notifyFrom(
        send.account.accountId,
        id: send.lastHash,
        extrinsicHash: send.lastHash,
        amount: send.amount,
        title: (l10n, _) => l10n.desktopNotificationSendNotConfirmedTitle,
        body: (l10n, amount, account) => l10n.desktopNotificationSendNotConfirmedBody(amount, account),
      );
    } finally {
      _releaseEncryptedSend(send);
    }
  }

  void _stopWatchingEncryptedSends() {
    _encryptedSendWatch.stopAll();
    _encryptedSends.values.forEach(_releaseEncryptedSend);
    _encryptedSends.clear();
  }

  void _onProposals(List<PendingMultisigProposalEvent> proposals) {
    for (final proposal in proposals) {
      final hash = proposal.extrinsicHash;
      if (hash != null) _proposals[hash] = proposal;
    }
  }

  void _onSettled(Map<String, SendConfirmation> previous, Map<String, SendConfirmation> settled) {
    for (final MapEntry(key: hash, value: outcome) in settled.entries) {
      if (previous.containsKey(hash)) continue;
      final proposal = _proposals.remove(hash);
      if (proposal == null) {
        quantusPrint('A proposal settled that was never seen broadcast: $hash');
        continue;
      }
      final multisig = _ref
          .read(multisigAccountsProvider)
          .value
          ?.where((msig) => msig.accountId == proposal.multisigAddress)
          .firstOrNull;
      if (multisig == null) {
        quantusPrint('Not notifying about a proposal in a multisig no longer in the wallet: $hash');
        continue;
      }
      final l10n = _ref.read(l10nProvider);
      final amount = _delivery.amountText(proposal.amount);
      switch (outcome) {
        case SendConfirmation.confirmed:
          _delivery.show(
            id: 'proposal_created_$hash',
            accountId: multisig.accountId,
            accountName: multisig.name,
            extrinsicHash: hash,
            intent: NotificationIntent.others,
            title: l10n.desktopNotificationProposalCreatedTitle,
            body: l10n.desktopNotificationProposalCreatedBody(amount, multisig.name),
          );
        case SendConfirmation.unconfirmed:
          _delivery.show(
            id: 'proposal_not_confirmed_$hash',
            accountId: multisig.accountId,
            accountName: multisig.name,
            extrinsicHash: hash,
            intent: NotificationIntent.others,
            title: l10n.desktopNotificationProposalNotConfirmedTitle,
            body: l10n.desktopNotificationProposalNotConfirmedBody(amount, multisig.name),
          );
        case SendConfirmation.pending:
          throw StateError('A proposal is settled as still pending: $hash');
      }
    }
  }

  /// Remembers an action broadcast in [hash], once it has one, with the
  /// proposal [action] was for.
  void _rememberAction(String? hash, _ActionKind kind, String multisigAddress, TransactionEvent action) {
    if (hash == null) return;
    _actions[hash] = (kind: kind, multisigAddress: multisigAddress, amount: action.amount, recipient: action.to);
  }

  void _onActionsSettled(
    Map<String, MultisigActionConfirmation> previous,
    Map<String, MultisigActionConfirmation> settled,
  ) {
    for (final MapEntry(key: hash, value: outcome) in settled.entries) {
      if (previous.containsKey(hash)) continue;
      final action = _actions.remove(hash);
      if (action == null) {
        quantusPrint('A multisig action settled that was never seen broadcast: $hash');
        continue;
      }
      final multisig = _ref
          .read(multisigAccountsProvider)
          .value
          ?.where((msig) => msig.accountId == action.multisigAddress)
          .firstOrNull;
      if (multisig == null) {
        quantusPrint('Not notifying about an action in a multisig no longer in the wallet: $hash');
        continue;
      }
      final l10n = _ref.read(l10nProvider);
      final name = multisig.name;
      // A proposal that is not a transfer has no recipient and no amount.
      final proposal = action.recipient.isEmpty
          ? l10n.desktopNotificationProposalOtherBody(name)
          : l10n.desktopNotificationProposalCreatedBody(_delivery.amountText(action.amount), name);
      final (String title, String body) = switch (outcome) {
        MultisigActionConfirmation.confirmed => (
          switch (action.kind) {
            _ActionKind.approve => l10n.desktopNotificationOwnActionApprovedTitle,
            _ActionKind.execute => l10n.desktopNotificationProposalExecutedTitle,
            _ActionKind.cancel => l10n.desktopNotificationProposalCancelledTitle,
          },
          proposal,
        ),
        MultisigActionConfirmation.callFailed => (l10n.desktopNotificationProposalFailedTitle, proposal),
        MultisigActionConfirmation.unconfirmed => switch (action.kind) {
          _ActionKind.approve => (
            l10n.desktopNotificationOwnActionApprovalNotConfirmedTitle,
            l10n.desktopNotificationOwnActionApprovalNotConfirmedBody(name),
          ),
          _ActionKind.execute => (
            l10n.desktopNotificationOwnActionExecutionNotConfirmedTitle,
            l10n.desktopNotificationOwnActionExecutionNotConfirmedBody(name),
          ),
          _ActionKind.cancel => (
            l10n.desktopNotificationOwnActionCancellationNotConfirmedTitle,
            l10n.desktopNotificationOwnActionCancellationNotConfirmedBody(name),
          ),
        },
        MultisigActionConfirmation.executedByAnother => (
          l10n.desktopNotificationOwnActionExecutedByAnotherTitle,
          l10n.desktopNotificationOwnActionExecutedByAnotherBody(name),
        ),
        MultisigActionConfirmation.pending => throw StateError('A multisig action is settled as still pending: $hash'),
      };
      _delivery.show(
        id: 'proposal_action_${outcome.name}_$hash',
        accountId: multisig.accountId,
        accountName: name,
        extrinsicHash: hash,
        intent: NotificationIntent.others,
        title: title,
        body: body,
      );
    }
  }

  /// Notifies about [send], of [amount].
  void _notifySend(
    PendingTransactionEvent send, {
    required BigInt amount,
    required String Function(AppLocalizations l10n, String amount) title,
    required String Function(AppLocalizations l10n, String amount, String account) body,
  }) =>
      _notifyFrom(send.from, id: send.id, extrinsicHash: send.extrinsicHash, amount: amount, title: title, body: body);

  /// Notifies about the send [id] from the account [from], when that account
  /// is still in the wallet.
  void _notifyFrom(
    String from, {
    required String id,
    required String? extrinsicHash,
    required BigInt amount,
    required String Function(AppLocalizations l10n, String amount) title,
    required String Function(AppLocalizations l10n, String amount, String account) body,
  }) {
    final account = _ref.read(accountsProvider).value?.where((a) => a.accountId == from).firstOrNull;
    if (account == null) {
      quantusPrint('Not notifying about a send from an account no longer in the wallet: $id');
      return;
    }
    final l10n = _ref.read(l10nProvider);
    final amountText = _delivery.amountText(amount);
    _delivery.show(
      id: 'send_$id',
      accountId: account.accountId,
      accountName: account.name,
      extrinsicHash: extrinsicHash,
      intent: NotificationIntent.sentTokens,
      title: title(l10n, amountText),
      body: body(l10n, amountText, account.name),
    );
  }
}

final ownActivityNotificationsProvider = Provider<OwnActivityNotifications>(OwnActivityNotifications.new);
