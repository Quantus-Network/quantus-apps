import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:local_auth/local_auth.dart';
import 'package:quantus_desktop_wallet/providers/password_prompt_provider.dart';
import 'package:quantus_desktop_wallet/providers/wallet_password_provider.dart';
import 'package:wallet_core/services/user_approval.dart';

/// Approval through the system's own prompt: Touch ID or the login password
/// on macOS, Windows Hello on Windows.
class LocalAuthApproval implements UserApproval {
  const LocalAuthApproval(this._auth);

  final LocalAuthentication _auth;

  @override
  Future<ApprovalAvailability> availability() async =>
      await _auth.isDeviceSupported() ? ApprovalAvailability.available : ApprovalAvailability.notSetUp;

  @override
  Future<ApprovalResult> approve({required String reason}) async {
    try {
      final approved = await _auth.authenticate(
        localizedReason: reason,
        // The password is as good a proof as a fingerprint.
        biometricOnly: false,
        sensitiveTransaction: true,
      );
      return approved ? ApprovalResult.approved : ApprovalResult.declined;
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.userCanceled ||
            LocalAuthExceptionCode.timeout ||
            LocalAuthExceptionCode.systemCanceled:
          return ApprovalResult.declined;
        case LocalAuthExceptionCode.noCredentialsSet:
          return ApprovalResult.notSetUp;
        default:
          rethrow;
      }
    }
  }
}

/// Shows the app's own prompt for the wallet password, telling the person
/// [reason], and answers whether a password they typed passed [check]: false
/// if they gave up.
typedef PasswordPrompt = Future<bool> Function({required String reason, required WalletPasswordCheck check});

/// Approval through the wallet password, asked for in the app's own prompt
/// and checked by [_check]: Linux, which has no prompt of its own to ask with.
/// The wallet password is there whenever a wallet is, so it is always
/// available.
class PasswordApproval implements UserApproval {
  const PasswordApproval(this._check, this._prompt);

  final WalletPasswordCheck _check;
  final PasswordPrompt _prompt;

  @override
  Future<ApprovalAvailability> availability() async => ApprovalAvailability.available;

  @override
  Future<ApprovalResult> approve({required String reason}) async =>
      await _prompt(reason: reason, check: _check) ? ApprovalResult.approved : ApprovalResult.declined;
}

/// How this computer asks for approval, which the app binds wallet_core's
/// `userApprovalProvider` to. Nothing is let through unasked: a system that
/// cannot ask says so, and the action stays unavailable.
final systemApprovalProvider = Provider<UserApproval>(
  (ref) => switch (defaultTargetPlatform) {
    TargetPlatform.macOS || TargetPlatform.windows => LocalAuthApproval(LocalAuthentication()),
    TargetPlatform.linux => PasswordApproval(
      ref.watch(walletPasswordCheckProvider),
      ref.watch(passwordPromptProvider.notifier).ask,
    ),
    final platform => throw UnsupportedError('The desktop app does not run on ${platform.name}.'),
  },
);
