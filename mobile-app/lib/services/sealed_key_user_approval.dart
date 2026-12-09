import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/services/user_approval.dart';

/// [UserApproval] for mobile-app when [SealedWalletKeyStore] is active.
///
/// The hardware-enforced OS biometric/passcode prompt happens directly inside
/// Rust when the sealed key signs or proves, so this seam only verifies device
/// lock availability and avoids showing a redundant app-level pre-prompt.
class SealedKeyUserApproval implements UserApproval {
  const SealedKeyUserApproval(this._store);

  final SealedWalletKeyStore _store;

  @override
  Future<ApprovalAvailability> availability() async {
    try {
      return await _store.isAvailable() ? ApprovalAvailability.available : ApprovalAvailability.notSetUp;
    } catch (e) {
      quantusPrint('[SealedKeyUserApproval] availability check failed: $e');
      return ApprovalAvailability.notSetUp;
    }
  }

  @override
  Future<ApprovalResult> approve({required String reason}) async {
    try {
      return await _store.isAvailable() ? ApprovalResult.approved : ApprovalResult.notSetUp;
    } catch (e) {
      quantusPrint('[SealedKeyUserApproval] approve availability check failed: $e');
      return ApprovalResult.declined;
    }
  }
}
