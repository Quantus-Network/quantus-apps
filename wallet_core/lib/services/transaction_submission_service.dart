// mobile-app/lib/services/transaction_submission_service.dart

import 'dart:async';
import 'dart:typed_data';

import 'package:convert/convert.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/notification_provider.dart';
import 'package:wallet_core/providers/multisig_providers.dart';
import 'package:wallet_core/providers/pending_multisig_approvals_provider.dart';
import 'package:wallet_core/providers/pending_multisig_cancellations_provider.dart';
import 'package:wallet_core/providers/pending_multisig_executions_provider.dart';
import 'package:wallet_core/providers/pending_multisig_proposals_provider.dart';
import 'package:wallet_core/providers/pending_transactions_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/multisig_approval_polling_service.dart';
import 'package:wallet_core/services/multisig_cancellation_polling_service.dart';
import 'package:wallet_core/services/multisig_execution_polling_service.dart';
import 'package:wallet_core/services/multisig_proposal_polling_service.dart';
import 'package:wallet_core/services/pending_transaction_polling_service.dart';
import 'package:wallet_core/services/telemetry.dart';
import 'package:wallet_core/services/wallet_session.dart';

/// Thrown by [TransactionSubmissionService.balanceTransfer] when its
/// `beforeSubmit` guard vetoes broadcast after signing (e.g. a swap quote
/// expired while the OS biometric prompt was open).
class TransferAbortedException implements Exception {
  const TransferAbortedException();
}

class TransactionSubmissionService {
  static final Object _beforeSubmitZoneKey = Object();

  /// Runs [action] with a post-signing, pre-broadcast check for
  /// [balanceTransfer] (used so swap quotes expiring while an OS biometric
  /// prompt is open abort cleanly without broadcasting).
  static Future<T> withBeforeSubmitGuard<T>(FutureOr<bool> Function() guard, Future<T> Function() action) =>
      runZoned(action, zoneValues: {_beforeSubmitZoneKey: guard});

  final Ref _ref;

  TransactionSubmissionService(this._ref);

  /// The shared poller, which a wallet reset stops.
  PendingTransactionPollingService get _poller => _ref.read(pendingTransactionPollingServiceProvider);

  /// Signs first so the pending record carries the extrinsic's own block
  /// number (the poller's search floor), then broadcasts the signed bytes.
  Future<String> balanceTransfer(
    Account account, {
    required RuntimeCall call,
    required String targetAddress,
    required BigInt amount,
    required BigInt fee,
  }) async {
    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    final substrate = _ref.read(substrateServiceProvider);
    final signed = await substrate.getExtrinsicPayload(account, call);
    if (!session.isCurrent(ticket)) throw StateError('The wallet was reset while this transfer was being signed');
    final beforeSubmit = Zone.current[_beforeSubmitZoneKey] as FutureOr<bool> Function()?;
    if (beforeSubmit != null && !await beforeSubmit()) {
      throw const TransferAbortedException();
    }
    final pendingTx = createPendingTransaction(
      from: account.accountId,
      to: targetAddress,
      amount: amount,
      fee: fee,
      blockHeight: signed.blockNumber,
    );
    _ref.read(pendingTransactionsProvider.notifier).add(pendingTx);

    _ref.read(telemetryProvider).sendEvent('send_transfer');

    return submitAndTrackTransaction(() => substrate.submitSignedExtrinsic(signed.payload), pendingTx);
  }

  /// Broadcasts a transfer whose signature was produced off-device (e.g. by a
  /// Keystone hardware wallet). The [unsignedData] is rebuilt into an extrinsic
  /// using the externally provided [signatureWithPublicKey] (`signature ++ publicKey`).
  Future<String> submitExternallySignedTransfer({
    required Account account,
    required String targetAddress,
    required BigInt amount,
    required BigInt fee,
    required int blockHeight,
    required UnsignedTransactionData unsignedData,
    required Uint8List signatureWithPublicKey,
  }) async {
    final pendingTx = createPendingTransaction(
      from: account.accountId,
      to: targetAddress,
      amount: amount,
      fee: fee,
      blockHeight: blockHeight,
    );

    _ref.read(pendingTransactionsProvider.notifier).add(pendingTx);

    _ref.read(telemetryProvider).sendEvent('send_transfer_hardware');

    return submitAndTrackTransaction(
      () => SubstrateService().submitExtrinsicWithExternalSignature(unsignedData, signatureWithPublicKey),
      pendingTx,
    );
  }

  Future<void> scheduleReversibleTransferWithDelaySeconds({
    required Account account,
    required String recipientAddress,
    required BigInt amount,
    required int delaySeconds,
    required BigInt feeEstimate,
    required int blockHeight,
  }) async {
    final pending = createPendingTransaction(
      from: account.accountId,
      to: recipientAddress,
      amount: amount,
      fee: feeEstimate,
      delaySeconds: delaySeconds,
      isReversible: true,
      blockHeight: blockHeight,
    );

    // Add to pending transactions so UI can show it immediately
    _ref.read(pendingTransactionsProvider.notifier).add(pending);

    _ref.read(telemetryProvider).sendEvent('send_reversible');

    await submitAndTrackTransaction(
      () => ReversibleTransfersService().scheduleReversibleTransferWithDelaySeconds(
        account: account,
        recipientAddress: recipientAddress,
        amount: amount,
        delaySeconds: delaySeconds,
      ),
      pending,
    );
  }

  Future<void> scheduleTransfer({
    required Account account,
    required String recipientAddress,
    required BigInt amount,
    required BigInt fee,
    required int blockHeight,
  }) async {
    // A. Create the initial pending transaction event
    final pendingTx = PendingTransactionEvent(
      tempId: 'pending_${DateTime.now().millisecondsSinceEpoch}',
      from: account.accountId,
      to: recipientAddress,
      amount: amount,
      timestamp: DateTime.now(),
      transactionState: TransactionState.created,
      fee: fee,
      blockNumber: blockHeight,
      isReversible: true,
    );

    // B. Immediately add it to the state so the UI can update
    _ref.read(pendingTransactionsProvider.notifier).add(pendingTx);

    _ref.read(telemetryProvider).sendEvent('send_high_security_reversible');

    await submitAndTrackTransaction(
      () => ReversibleTransfersService().scheduleReversibleTransfer(
        account: account,
        recipientAddress: recipientAddress,
        amount: amount,
      ),
      pendingTx,
    );
  }

  /// Submits a multisig transfer proposal and tracks it optimistically.
  ///
  /// Awaits acceptance of the extrinsic by the chain before completing;
  /// indexer polling then continues in the background. Rethrows on submission
  /// failure so callers can surface the error instead of optimistically
  /// navigating away.
  Future<String> proposeTransfer({
    required MultisigAccount msig,
    required Account signer,
    required String recipient,
    required BigInt amount,
    required int expiryBlock,
    required ProposeFeeBreakdown feeBreakdown,
  }) {
    return _submitAndTrackProposal(
      msig: msig,
      proposerId: signer.accountId,
      recipient: recipient,
      amount: amount,
      expiryBlock: expiryBlock,
      feeBreakdown: feeBreakdown,
      telemetryEvent: 'multisig_propose',
      submit: () => _ref
          .read(multisigServiceProvider)
          .propose(msig: msig, signer: signer, recipient: recipient, amount: amount, expiryBlock: expiryBlock),
    );
  }

  /// Proposes a transfer using a signature produced off-device (Keystone).
  Future<String> proposeTransferWithExternalSignature({
    required MultisigAccount msig,
    required Account signer,
    required String recipient,
    required BigInt amount,
    required int expiryBlock,
    required ProposeFeeBreakdown feeBreakdown,
    required UnsignedTransactionData unsignedData,
    required Uint8List signatureWithPublicKey,
  }) {
    return _submitAndTrackProposal(
      msig: msig,
      proposerId: signer.accountId,
      recipient: recipient,
      amount: amount,
      expiryBlock: expiryBlock,
      feeBreakdown: feeBreakdown,
      telemetryEvent: 'multisig_propose_hardware',
      submit: () => SubstrateService().submitExtrinsicWithExternalSignature(unsignedData, signatureWithPublicKey),
    );
  }

  Future<String> _submitAndTrackProposal({
    required MultisigAccount msig,
    required String proposerId,
    required String recipient,
    required BigInt amount,
    required int expiryBlock,
    required ProposeFeeBreakdown feeBreakdown,
    required String telemetryEvent,
    required Future<Uint8List> Function() submit,
  }) async {
    final pending = PendingMultisigProposalEvent.create(
      msig: msig,
      proposerId: proposerId,
      recipient: recipient,
      amount: amount,
      expiryBlock: expiryBlock,
      fee: feeBreakdown.networkFee,
      deposit: feeBreakdown.deposit,
      palletFee: feeBreakdown.creationFee,
    );

    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    addPendingMultisigProposal(_ref, pending);
    _ref.read(telemetryProvider).sendEvent(telemetryEvent);

    try {
      final hashBytes = await submit();
      final extrinsicHash = '0x${hex.encode(hashBytes)}';
      quantusPrint('[Propose] submitted: $extrinsicHash');

      // It went out for a wallet a reset has wiped or is wiping. Its row goes
      // too: after a wipe that failed, nothing else would ever remove it.
      if (!session.stillCurrent(ticket, dropping: 'tracking proposal $extrinsicHash')) {
        removePendingMultisigProposal(_ref, pending.id);
        return extrinsicHash;
      }

      updatePendingMultisigProposal(_ref, pending.id, extrinsicHash: extrinsicHash);
      final updated = findPendingMultisigProposal(_ref, pending.id) ?? pending.copyWith(extrinsicHash: extrinsicHash);
      _ref.read(multisigProposalPollingServiceProvider).startPolling(msig, updated);
      return extrinsicHash;
    } catch (e, stackTrace) {
      // Retries live in SubstrateService.submitExtrinsic; avoid outer retries
      // here because each attempt fetches a fresh nonce and can duplicate
      // deposit-reserving proposals if a prior submit already landed.
      quantusPrint('[Propose] submit failed: $e\n$stackTrace');
      removePendingMultisigProposal(_ref, pending.id);
      rethrow;
    }
  }

  /// Submits a multisig proposal approval and tracks it optimistically.
  ///
  /// Awaits acceptance of the extrinsic by the chain before completing;
  /// indexer polling then continues in the background. Rethrows on submission
  /// failure so callers can surface the error.
  /// Approves a proposal, resubmitting its stored inner call.
  ///
  /// [callBytes] should be the bytes the confirmation sheet already read from
  /// chain storage, so the fee estimate and the submitted extrinsic cover the
  /// same call; omitting them makes the service fetch them itself.
  ///
  /// [fee] is the estimate the approver was shown: its row holds it back from
  /// what the approver can spend until the approval is indexed.
  Future<String> approveProposal({
    required MultisigAccount msig,
    required Account signer,
    required MultisigProposal proposal,
    List<int>? callBytes,
    BigInt? fee,
  }) async {
    return _submitAndTrackApproval(
      msig: msig,
      proposal: proposal,
      approverId: signer.accountId,
      fee: fee,
      telemetryEvent: 'multisig_approve',
      submit: () {
        final service = _ref.read(multisigServiceProvider);
        return service.submitApproveExtrinsic(
          msig: msig,
          signer: signer,
          proposalId: proposal.id,
          callBytes: callBytes,
        );
      },
    );
  }

  /// Approves a proposal using a signature produced off-device (Keystone).
  Future<String> approveProposalWithExternalSignature({
    required MultisigAccount msig,
    required Account signer,
    required MultisigProposal proposal,
    required UnsignedTransactionData unsignedData,
    required Uint8List signatureWithPublicKey,
    BigInt? fee,
  }) async {
    return _submitAndTrackApproval(
      msig: msig,
      proposal: proposal,
      approverId: signer.accountId,
      fee: fee,
      telemetryEvent: 'multisig_approve_hardware',
      submit: () => _ref
          .read(substrateServiceProvider)
          .submitExtrinsicWithExternalSignature(unsignedData, signatureWithPublicKey),
    );
  }

  Future<String> _submitAndTrackApproval({
    required MultisigAccount msig,
    required MultisigProposal proposal,
    required String approverId,
    required BigInt? fee,
    required String telemetryEvent,
    required Future<Uint8List> Function() submit,
  }) async {
    final pending = PendingMultisigApprovalEvent.fromProposal(
      msig: msig,
      proposal: proposal,
      approverId: approverId,
      fee: fee,
    );

    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    addPendingMultisigApproval(_ref, pending);
    _ref.read(telemetryProvider).sendEvent(telemetryEvent);

    try {
      final hashBytes = await submit();
      final extrinsicHash = '0x${hex.encode(hashBytes)}';
      quantusPrint('[Approve] submitted: $extrinsicHash');

      // It went out for a wallet a reset has wiped or is wiping. Its row goes
      // too: after a wipe that failed, nothing else would ever remove it.
      if (!session.stillCurrent(ticket, dropping: 'tracking approval $extrinsicHash')) {
        removePendingMultisigApproval(_ref, pending.id);
        return extrinsicHash;
      }

      updatePendingMultisigApproval(_ref, pending.id, extrinsicHash: extrinsicHash);
      final updated = findPendingMultisigApproval(_ref, pending.id) ?? pending.copyWith(extrinsicHash: extrinsicHash);
      _ref.read(multisigApprovalPollingServiceProvider).startPolling(msig, updated);
      return extrinsicHash;
    } catch (e, stackTrace) {
      quantusPrint('[Approve] submit failed: $e\n$stackTrace');
      removePendingMultisigApproval(_ref, pending.id);
      rethrow;
    }
  }

  /// Submits a multisig proposal execution and tracks it optimistically.
  ///
  /// Awaits acceptance of the extrinsic by the chain before completing;
  /// indexer polling then continues in the background. Rethrows on submission
  /// failure so callers can surface the error.
  Future<String> executeProposal({
    required MultisigAccount msig,
    required Account signer,
    required MultisigProposal proposal,
    List<int>? callBytes,
    BigInt? fee,
  }) async {
    return _submitAndTrackExecution(
      msig: msig,
      proposal: proposal,
      executorId: signer.accountId,
      fee: fee,
      telemetryEvent: 'multisig_execute',
      submit: () => _ref
          .read(multisigServiceProvider)
          .submitExecuteExtrinsic(msig: msig, signer: signer, proposalId: proposal.id, callBytes: callBytes),
    );
  }

  /// Executes a proposal using a signature produced off-device (Keystone).
  Future<String> executeProposalWithExternalSignature({
    required MultisigAccount msig,
    required Account signer,
    required MultisigProposal proposal,
    required UnsignedTransactionData unsignedData,
    required Uint8List signatureWithPublicKey,
    BigInt? fee,
  }) {
    return _submitAndTrackExecution(
      msig: msig,
      proposal: proposal,
      executorId: signer.accountId,
      fee: fee,
      telemetryEvent: 'multisig_execute_hardware',
      submit: () => _ref
          .read(substrateServiceProvider)
          .submitExtrinsicWithExternalSignature(unsignedData, signatureWithPublicKey),
    );
  }

  Future<String> _submitAndTrackExecution({
    required MultisigAccount msig,
    required MultisigProposal proposal,
    required String executorId,
    required BigInt? fee,
    required String telemetryEvent,
    required Future<Uint8List> Function() submit,
  }) async {
    final pending = PendingMultisigExecutionEvent.fromProposal(
      msig: msig,
      proposal: proposal,
      executorId: executorId,
      fee: fee,
    );

    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    addPendingMultisigExecution(_ref, pending);
    _ref.read(telemetryProvider).sendEvent(telemetryEvent);

    try {
      final hashBytes = await submit();
      final extrinsicHash = '0x${hex.encode(hashBytes)}';
      quantusPrint('[Execute] submitted: $extrinsicHash');

      // It went out for a wallet a reset has wiped or is wiping. Its row goes
      // too: after a wipe that failed, nothing else would ever remove it.
      if (!session.stillCurrent(ticket, dropping: 'tracking execution $extrinsicHash')) {
        removePendingMultisigExecution(_ref, pending.id);
        return extrinsicHash;
      }

      updatePendingMultisigExecution(_ref, pending.id, extrinsicHash: extrinsicHash);
      final updated = findPendingMultisigExecution(_ref, pending.id) ?? pending.copyWith(extrinsicHash: extrinsicHash);
      _ref.read(multisigExecutionPollingServiceProvider).startPolling(msig, updated);
      return extrinsicHash;
    } catch (e, stackTrace) {
      quantusPrint('[Execute] submit failed: $e\n$stackTrace');
      removePendingMultisigExecution(_ref, pending.id);
      rethrow;
    }
  }

  /// Submits a multisig proposal cancellation and tracks it optimistically.
  ///
  /// Awaits acceptance of the extrinsic by the chain before completing;
  /// indexer polling then continues in the background. Rethrows on submission
  /// failure so callers can surface the error.
  Future<String> cancelProposal({
    required MultisigAccount msig,
    required Account proposer,
    required MultisigProposal proposal,
    BigInt? fee,
  }) async {
    return _submitAndTrackCancellation(
      msig: msig,
      proposal: proposal,
      proposerId: proposer.accountId,
      fee: fee,
      telemetryEvent: 'multisig_cancel',
      submit: () => _ref
          .read(multisigServiceProvider)
          .submitCancelExtrinsic(msig: msig, signer: proposer, proposalId: proposal.id),
    );
  }

  /// Cancels a proposal using a signature produced off-device (Keystone).
  Future<String> cancelProposalWithExternalSignature({
    required MultisigAccount msig,
    required Account proposer,
    required MultisigProposal proposal,
    required UnsignedTransactionData unsignedData,
    required Uint8List signatureWithPublicKey,
    BigInt? fee,
  }) {
    return _submitAndTrackCancellation(
      msig: msig,
      proposal: proposal,
      proposerId: proposer.accountId,
      fee: fee,
      telemetryEvent: 'multisig_cancel_hardware',
      submit: () => _ref
          .read(substrateServiceProvider)
          .submitExtrinsicWithExternalSignature(unsignedData, signatureWithPublicKey),
    );
  }

  Future<String> _submitAndTrackCancellation({
    required MultisigAccount msig,
    required MultisigProposal proposal,
    required String proposerId,
    required BigInt? fee,
    required String telemetryEvent,
    required Future<Uint8List> Function() submit,
  }) async {
    final pending = PendingMultisigCancellationEvent.fromProposal(
      msig: msig,
      proposal: proposal,
      proposerId: proposerId,
      fee: fee,
    );

    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    addPendingMultisigCancellation(_ref, pending);
    _ref.read(telemetryProvider).sendEvent(telemetryEvent);

    try {
      final hashBytes = await submit();
      final extrinsicHash = '0x${hex.encode(hashBytes)}';
      quantusPrint('[Cancel] submitted: $extrinsicHash');

      // It went out for a wallet a reset has wiped or is wiping. Its row goes
      // too: after a wipe that failed, nothing else would ever remove it.
      if (!session.stillCurrent(ticket, dropping: 'tracking cancellation $extrinsicHash')) {
        removePendingMultisigCancellation(_ref, pending.id);
        return extrinsicHash;
      }

      updatePendingMultisigCancellation(_ref, pending.id, extrinsicHash: extrinsicHash);
      final updated =
          findPendingMultisigCancellation(_ref, pending.id) ?? pending.copyWith(extrinsicHash: extrinsicHash);
      _ref.read(multisigCancellationPollingServiceProvider).startPolling(msig, updated);
      return extrinsicHash;
    } catch (e, stackTrace) {
      quantusPrint('[Cancel] submit failed: $e\n$stackTrace');
      removePendingMultisigCancellation(_ref, pending.id);
      rethrow;
    }
  }

  PendingTransactionEvent createPendingTransaction({
    required String from,
    required String to,
    required BigInt amount,
    required int blockHeight,
    int delaySeconds = 0,
    bool isOutgoing = true,
    bool isReversible = false,
    required BigInt fee,
  }) {
    final tempId = 'pending_${DateTime.now().millisecondsSinceEpoch}';
    final pending = PendingTransactionEvent(
      tempId: tempId,
      from: from,
      to: to,
      amount: amount,
      timestamp: DateTime.now(),
      isReversible: isReversible,
      fee: fee,
      delaySeconds: delaySeconds,
      blockNumber: blockHeight,
    );
    return pending;
  }

  /// Submits a transaction, awaiting the network's acceptance and the returned
  /// extrinsic hash before completing. Tracking/polling then continues in the
  /// background. Rethrows on submission failure so callers can surface the
  /// error instead of optimistically navigating away.
  ///
  /// Retries live in SubstrateService.submitExtrinsic, which resubmits the
  /// same signed bytes. Outer retries would re-sign with a fresh nonce and can
  /// double spend if a prior submit already reached the network.
  Future<String> submitAndTrackTransaction(
    Future<Uint8List> Function() submit,
    PendingTransactionEvent pendingTx,
  ) async {
    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    try {
      quantusPrint('Submitting transaction: ${pendingTx.id}');

      final extrinsicHashBytes = await submit();
      final extrinsicHash = '0x${hex.encode(extrinsicHashBytes)}';
      quantusPrint('submission hash: $extrinsicHash');

      // It went out for a wallet a reset has wiped or is wiping. Its row goes
      // too: after a wipe that failed, nothing else would remove it in time.
      if (!session.stillCurrent(ticket, dropping: 'tracking send $extrinsicHash')) {
        _ref.read(pendingTransactionsProvider.notifier).remove(pendingTx.id);
        return extrinsicHash;
      }

      _ref
          .read(pendingTransactionsProvider.notifier)
          .updateState(pendingTx.id, TransactionState.pending, error: pendingTx.error, extrinsicHash: extrinsicHash);

      _startPollingForTransaction(pendingTx.copyWith(extrinsicHash: extrinsicHash));
      return extrinsicHash;
    } catch (e, stackTrace) {
      quantusPrint('Failed to submit transaction ${pendingTx.id}: $e');
      quantusPrint('Stack trace: $stackTrace');

      _ref.read(pendingTransactionsProvider.notifier).remove(pendingTx.id);
      rethrow;
    }
  }

  void _startPollingForTransaction(PendingTransactionEvent pendingTx) {
    _poller.startPolling(
      pendingTx,
      onFound: (result) {
        final account = _ref.read(accountsProvider.notifier).getAccountWithId(pendingTx.from);
        if (result is TransferEvent) {
          _ref.read(notificationProvider.notifier).addTokenSent(account: account, transactionData: result);
        } else if (result is ReversibleTransferEvent) {
          _ref
              .read(notificationProvider.notifier)
              .addReversibleTransactionReminder(account: account, transactionData: result);
        }
      },
    );
  }
}

// Provider for the service
final transactionSubmissionServiceProvider = Provider<TransactionSubmissionService>(TransactionSubmissionService.new);
