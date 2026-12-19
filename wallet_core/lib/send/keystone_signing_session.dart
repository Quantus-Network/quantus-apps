import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/keystone_sign_cache.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// Callback that broadcasts an extrinsic after a hardware device has signed it.
///
/// Implementations should create pending UI state, submit via
/// [SubstrateService.submitExtrinsicWithExternalSignature], and start any
/// indexer polling. Returns the extrinsic hash hex (`0x…`).
typedef KeystoneSignatureSubmitter =
    Future<String> Function(
      WidgetRef ref, {
      required UnsignedTransactionData unsignedData,
      required Uint8List signatureWithPublicKey,
    });

/// Describes one Keystone hardware-signing flow.
///
/// Transfers, multisig actions, and future runtime calls configure this session
/// and share the same QR display and signature scanner screens.
///
/// [primaryLabel] and [secondaryLabel] caption the details on the sign and
/// verify screens; they default to the transfer labels (amount / to).
class KeystoneSigningSession {
  final Account account;
  final RuntimeCall Function() buildCall;
  final String? primaryLabel;
  final String? primaryDetail;

  /// [primaryDetail] is an amount, not words such as an action's name.
  final bool primaryIsAmount;
  final String? secondaryLabel;
  final String? secondaryDetail;

  /// [secondaryDetail] is a full address: shown shortened, with its checkphrase.
  final bool secondaryIsAddress;
  final KeystoneSignCacheKey? cacheKey;
  final KeystoneSignatureSubmitter submitSigned;
  final String telemetryPrefix;

  const KeystoneSigningSession({
    required this.account,
    required this.buildCall,
    required this.submitSigned,
    this.primaryLabel,
    this.primaryDetail,
    this.primaryIsAmount = false,
    this.secondaryLabel,
    this.secondaryDetail,
    this.secondaryIsAddress = false,
    this.cacheKey,
    this.telemetryPrefix = 'keystone_signing',
  });

  /// Checks a scanned signature and hands it to the network. Returns the
  /// extrinsic hash.
  ///
  /// A scan that is not a signature throws [FormatException] and a payload
  /// past its era [KeystoneEraExpiredException]. Any other failure throws
  /// [KeystoneSubmitException]: the scan was fine, the submission was not.
  Future<String> submitScanned(
    WidgetRef ref, {
    required UnsignedTransactionData unsignedData,
    required Uint8List signatureWithPublicKey,
  }) async {
    DilithiumSchemeExtension.forSignatureWithPublicKeyLength(signatureWithPublicKey.length);
    try {
      await ensureKeystoneEraNotExpired(
        unsignedData.payloadToSign,
        currentBlock: ref.read(substrateServiceProvider).getCurrentBlockNumber,
      );
      return await submitSigned(ref, unsignedData: unsignedData, signatureWithPublicKey: signatureWithPublicKey);
    } on KeystoneEraExpiredException {
      rethrow;
    } catch (error, stackTrace) {
      Error.throwWithStackTrace(KeystoneSubmitException(error), stackTrace);
    }
  }
}

/// Thrown when a scanned signature was read but could not be submitted. The
/// request may still have reached the network.
class KeystoneSubmitException implements Exception {
  final Object cause;

  const KeystoneSubmitException(this.cause);

  /// What made [error] happen: the error to report.
  static Object causeOf(Object error) => error is KeystoneSubmitException ? error.cause : error;

  @override
  String toString() => 'Keystone signature submission failed: $cause';
}

/// What the signature scan says after [error]: the transaction expired, its
/// submission failed, or the scan itself could not be read.
String keystoneScanFailureMessage(AppLocalizations l10n, Object error) => switch (error) {
  KeystoneEraExpiredException() => l10n.keystoneScanExpired,
  KeystoneSubmitException() => l10n.sendReviewSubmitFailed,
  _ => l10n.keystoneScanError,
};
