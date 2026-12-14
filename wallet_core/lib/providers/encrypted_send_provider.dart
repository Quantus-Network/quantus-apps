import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/pending_encrypted_sends_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/recipient_rememberer.dart';

/// Where an encrypted send operation currently stands.
enum EncryptedSendPhase {
  /// No operation started yet.
  idle,

  /// Proving/submitting is in flight.
  running,

  /// Cancel requested; waiting for the operation to reach a safe stop.
  canceling,

  /// Stopped before completion. [EncryptedSendState.submittedRecipientToken]
  /// is non-zero when some batches had already paid out.
  cancelled,

  /// The plan's inputs were spent between review and confirm; nothing was
  /// submitted. The user must re-enter the amount.
  planStale,

  /// Failed with [EncryptedSendState.errorMessage]; some batches may have
  /// been submitted before the failure (the message says so).
  failed,

  /// All batches submitted.
  succeeded,
}

@immutable
class EncryptedSendState {
  final EncryptedSendPhase phase;
  final int currentStep;
  final Map<int, ClaimProgressItem> stepProgress;
  final String? errorMessage;

  /// Amount already paid to the recipient by batches submitted before a
  /// cancellation (zero for a clean cancel).
  final BigInt submittedRecipientToken;

  /// The hash of each transaction the send handed to the chain, in the order
  /// they went, each from the moment the chain took it: all of them once it
  /// succeeded, those before the stop when it was cancelled or failed part
  /// way. A send draws on its inputs in batches, one transaction each, and
  /// proves the next after handing over the one before.
  final List<String> txHashes;

  EncryptedSendState({
    required this.phase,
    this.currentStep = 0,
    this.stepProgress = const {},
    this.errorMessage,
    BigInt? submittedRecipientToken,
    this.txHashes = const [],
  }) : submittedRecipientToken = submittedRecipientToken ?? BigInt.zero;

  bool get isRunning => phase == EncryptedSendPhase.running || phase == EncryptedSendPhase.canceling;

  EncryptedSendState copyWith({
    EncryptedSendPhase? phase,
    int? currentStep,
    Map<int, ClaimProgressItem>? stepProgress,
    String? errorMessage,
    BigInt? submittedRecipientToken,
    List<String>? txHashes,
  }) => EncryptedSendState(
    phase: phase ?? this.phase,
    currentStep: currentStep ?? this.currentStep,
    stepProgress: stepProgress ?? this.stepProgress,
    errorMessage: errorMessage ?? this.errorMessage,
    submittedRecipientToken: submittedRecipientToken ?? this.submittedRecipientToken,
    txHashes: txHashes ?? this.txHashes,
  );
}

/// Owns one encrypted send operation end to end: plan revalidation, proving,
/// submission, cancellation and the resulting phase transitions. The progress
/// screen is a renderer over this state; the widget tree never holds the
/// operation itself, so navigation or session teardown cannot orphan it —
/// disposal cancels the underlying service operation.
class EncryptedSendController extends Notifier<EncryptedSendState> {
  /// A snapshot of [encryptedStateProvider] no older than this is trusted
  /// for the pre-flight check instead of rescanning: the poll refreshes it on
  /// the same period, and the plan was selected from it.
  static const Duration maxStateAge = Duration(minutes: 1);

  EncryptedAccountService? _service;

  /// Set by [cancel] and by disposal. The service can only stop an operation
  /// that exists, so a stop asked for before then is remembered here and
  /// keeps [start] from beginning one.
  bool _stopRequested = false;

  @override
  EncryptedSendState build() {
    ref.onDispose(() {
      _stopRequested = true;
      // Fire-and-forget: WormholeSendService.cancel() is a no-op when the
      // operation already finished, and EncryptedAccountService gates all
      // persistence behind its own lifecycle, so a late stop is safe.
      final service = _service;
      if (service != null) unawaited(service.cancel());
    });
    return EncryptedSendState(phase: EncryptedSendPhase.idle);
  }

  /// Starts the send. Call exactly once per controller lifetime.
  Future<void> start({
    ZkExchange? exchange,
    required Account account,
    required WormholeSpendPlan plan,
    required BigInt amount,
    required String recipientAddress,
  }) async {
    if (state.phase != EncryptedSendPhase.idle) return;
    state = state.copyWith(phase: EncryptedSendPhase.running);

    final walletIndex = account.walletIndex;
    final service = ref.read(encryptedAccountServiceProvider(walletIndex));
    _service = service;
    final rememberRecipient = recipientRememberer(ref.read);

    // The send is in its account's activity from now until the history holds
    // it. Its row follows the operation even past this controller's end.
    final rows = ref.read(pendingEncryptedSendsProvider.notifier);
    final row = rows.add(
      walletIndex: walletIndex,
      accountId: account.accountId,
      recipient: recipientAddress,
      amount: amount,
      fee: plan.feeToken,
    );
    final submitted = <String>[];

    /// Ends the row with what the first [count] batches paid.
    void endRowAfter(int count, List<String> txHashes) {
      final (paid, fee) = _paidBy(plan, count);
      rows.end(row, txHashes: txHashes, amount: paid, fee: fee);
    }

    try {
      // The plan pays exactly its own amountToken — refuse to prove a plan
      // that doesn't match the amount the user confirmed at review.
      if (plan.amountToken != amount) {
        throw StateError('Encrypted send plan amount ${plan.amountToken} does not match confirmed amount $amount');
      }

      // The plan was frozen at fee-estimate time; UTXO spendability can have
      // changed while the user dwelled on review. Verify every planned input
      // is still unspent against a recent snapshot so a stale plan fails fast
      // here instead of after minutes of proving.
      final fresh = await _recentState(walletIndex);
      if (_stopRequested) throw const ClaimCancelled();
      if (!fresh.canSpend(plan)) {
        endRowAfter(0, const []);
        if (!ref.mounted) return;
        state = state.copyWith(phase: EncryptedSendPhase.planStale);
        return;
      }

      if (account.coldBacked && exchange == null) {
        throw StateError('Offline QR exchange is required for cold-backed encrypted accounts');
      }

      final circuitDir = await CircuitManager.getCircuitDirectory();
      void handedOver(String txHash) {
        submitted.add(txHash);
        rows.handedOver(row, txHash);
        if (!ref.mounted) return;
        state = state.copyWith(txHashes: [...state.txHashes, txHash]);
      }

      void report(ClaimProgressItem progress) {
        if (!ref.mounted) return;
        state = state.copyWith(
          currentStep: progress.step,
          stepProgress: {...state.stepProgress, progress.step: progress},
        );
      }

      final ClaimResult result = account.coldBacked
          ? await service.sendOffline(
              plan: plan,
              recipientAddress: recipientAddress,
              circuitBinsDir: circuitDir,
              isCancelled: () => _stopRequested,
              exchange: exchange!,
              onTransactionSubmitted: handedOver,
              onProgress: report,
            )
          : await service.send(
              plan: plan,
              recipientAddress: recipientAddress,
              circuitBinsDir: circuitDir,
              isCancelled: () => _stopRequested,
              onTransactionSubmitted: handedOver,
              onProgress: report,
            );

      if (result.cancelled) {
        endRowAfter(result.txHashes.length, result.txHashes);
      } else {
        rows.end(row, txHashes: result.txHashes, amount: amount, fee: plan.feeToken);
      }
      if (!ref.mounted) return;
      ref.invalidate(encryptedStateProvider(walletIndex));
      if (result.cancelled) {
        // Cancelled after some batches had already paid out: report the
        // partial outcome, never a clean "cancelled".
        state = state.copyWith(
          phase: EncryptedSendPhase.cancelled,
          submittedRecipientToken: result.totalWithdrawn,
          txHashes: result.txHashes,
        );
        return;
      }

      rememberRecipient(recipientAddress);
      state = state.copyWith(phase: EncryptedSendPhase.succeeded, txHashes: result.txHashes);
    } on ClaimCancelled {
      // Nothing was submitted.
      endRowAfter(submitted.length, submitted);
      if (!ref.mounted) return;
      ref.invalidate(encryptedStateProvider(walletIndex));
      state = state.copyWith(phase: EncryptedSendPhase.cancelled);
    } catch (e) {
      quantusPrint('[EncryptedSend] Send failed (${e.runtimeType})');
      // Some batches may have paid out before the failure.
      endRowAfter(submitted.length, submitted);
      if (!ref.mounted) return;
      ref.invalidate(encryptedStateProvider(walletIndex));
      state = state.copyWith(phase: EncryptedSendPhase.failed, errorMessage: e.toString());
    }
  }

  /// What the first [count] batches of [plan] pay the recipient, and the fee
  /// they cost: their inputs less what they pay and return as change.
  static (BigInt, BigInt) _paidBy(WormholeSpendPlan plan, int count) {
    if (count > plan.batches.length) {
      throw StateError('$count transactions were handed over for a plan of ${plan.batches.length} batches');
    }
    final assignments = plan.batches.take(count).expand((batch) => batch);
    final paid = wormholeTokenFromScaled(assignments.fold(0, (sum, a) => sum + a.recipientScaled));
    final change = wormholeTokenFromScaled(assignments.fold(0, (sum, a) => sum + a.changeScaled));
    final inputs = assignments.fold(BigInt.zero, (sum, a) => sum + a.utxo.amount);
    return (paid, inputs - paid - change);
  }

  /// The provider's snapshot when it is younger than [maxStateAge], the
  /// reload already running when there is one, otherwise a fresh scan — each
  /// through the provider, so the UI and the pre-flight check never run two
  /// scans for the same wallet.
  Future<EncryptedAccountState> _recentState(int walletIndex) {
    final provider = encryptedStateProvider(walletIndex);
    final current = ref.read(provider);
    final snapshot = current.value;
    if (snapshot != null && !current.isLoading && DateTime.now().difference(snapshot.loadedAt) <= maxStateAge) {
      return Future.value(snapshot);
    }
    if (current.isLoading) return ref.read(provider.future);
    return ref.refresh(provider.future);
  }

  /// Requests cancellation and, when the operation has started, waits for it
  /// to actually stop; a cancel before then keeps [start] from beginning it.
  /// The terminal phase (clean cancel, partial, or even success when the
  /// cancel arrived too late) is set by [start] from the operation's true
  /// outcome.
  Future<void> cancel() async {
    if (state.phase != EncryptedSendPhase.running) return;
    _stopRequested = true;
    state = state.copyWith(phase: EncryptedSendPhase.canceling);
    await _service?.cancel();
  }
}

/// Auto-disposed: state lives exactly as long as a progress screen (or any
/// other listener) is watching it, and disposal cancels the operation.
final encryptedSendControllerProvider = NotifierProvider.autoDispose<EncryptedSendController, EncryptedSendState>(
  EncryptedSendController.new,
);
