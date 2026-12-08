import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_auth/local_auth.dart';
import 'package:quantus_desktop_wallet/providers/password_prompt_provider.dart';
import 'package:quantus_desktop_wallet/providers/wallet_password_provider.dart';
import 'package:quantus_desktop_wallet/services/user_approval.dart';
import 'package:quantus_desktop_wallet/services/wallet_password_seal.dart';
import 'package:wallet_core/services/user_approval.dart';

import '../fakes.dart';

/// The system's authentication, answering as a test says.
class _FakeLocalAuthentication extends Fake implements LocalAuthentication {
  bool deviceSupported = true;

  /// What a request answers: a result, or an error to throw.
  Future<bool> Function() answer = () async => true;

  final requests = <({String reason, bool biometricOnly, bool sensitiveTransaction})>[];

  @override
  Future<bool> isDeviceSupported() async => deviceSupported;

  @override
  Future<bool> authenticate({
    required String localizedReason,
    // Wider than the plugin's own type, which the plugin does not export.
    Iterable<Object> authMessages = const [],
    bool biometricOnly = false,
    bool sensitiveTransaction = true,
    bool persistAcrossBackgrounding = false,
  }) {
    requests.add((reason: localizedReason, biometricOnly: biometricOnly, sensitiveTransaction: sensitiveTransaction));
    return answer();
  }
}

void main() {
  group('LocalAuthApproval', () {
    late _FakeLocalAuthentication auth;
    late LocalAuthApproval approval;

    setUp(() {
      auth = _FakeLocalAuthentication();
      approval = LocalAuthApproval(auth);
    });

    test('is available when the device can authenticate its owner, and not set up when it cannot', () async {
      expect(await approval.availability(), ApprovalAvailability.available);

      auth.deviceSupported = false;

      expect(await approval.availability(), ApprovalAvailability.notSetUp);
    });

    test('asks with the reason, accepting the password as well as biometrics, as a sensitive request', () async {
      expect(await approval.approve(reason: 'Authenticate to see recovery phrase'), ApprovalResult.approved);

      expect(auth.requests.single, (
        reason: 'Authenticate to see recovery phrase',
        biometricOnly: false,
        sensitiveTransaction: true,
      ));
    });

    test('a refused request is declined', () async {
      auth.answer = () async => false;

      expect(await approval.approve(reason: 'why'), ApprovalResult.declined);
    });

    for (final code in [
      LocalAuthExceptionCode.userCanceled,
      LocalAuthExceptionCode.timeout,
      LocalAuthExceptionCode.systemCanceled,
    ]) {
      test('a request ended by ${code.name} is declined', () async {
        auth.answer = () async => throw LocalAuthException(code: code);

        expect(await approval.approve(reason: 'why'), ApprovalResult.declined);
      });
    }

    test('a device with no credentials set is not set up', () async {
      auth.answer = () async => throw const LocalAuthException(code: LocalAuthExceptionCode.noCredentialsSet);

      expect(await approval.approve(reason: 'why'), ApprovalResult.notSetUp);
    });

    test('any other failure is not hidden', () async {
      auth.answer = () async => throw const LocalAuthException(code: LocalAuthExceptionCode.uiUnavailable);

      await expectLater(
        approval.approve(reason: 'why'),
        throwsA(isA<LocalAuthException>().having((e) => e.code, 'code', LocalAuthExceptionCode.uiUnavailable)),
      );
    });
  });

  group('PasswordApproval', () {
    late FakeWalletPasswordCheck walletPassword;
    late List<({String reason, WalletPasswordCheck check})> prompts;

    /// What the prompt answers; it may throw.
    late Future<bool> Function() promptAnswer;

    late PasswordApproval approval;

    setUp(() {
      walletPassword = FakeWalletPasswordCheck();
      prompts = [];
      promptAnswer = () async => true;
      approval = PasswordApproval(walletPassword.check, ({required reason, required check}) {
        prompts.add((reason: reason, check: check));
        return promptAnswer();
      });
    });

    test('is always available: the wallet password is there whenever the wallet is', () async {
      expect(await approval.availability(), ApprovalAvailability.available);
    });

    test('prompts with the reason and the wallet password check, and is approved when the prompt is', () async {
      expect(await approval.approve(reason: 'Authenticate to see recovery phrase'), ApprovalResult.approved);

      expect(prompts.single.reason, 'Authenticate to see recovery phrase');
      expect(await prompts.single.check('correct horse'), isTrue);
      expect(walletPassword.checked, ['correct horse']);
    });

    test('a cancelled prompt is declined', () async {
      promptAnswer = () async => false;

      expect(await approval.approve(reason: 'why'), ApprovalResult.declined);
    });

    test('a prompt that failed is not hidden', () async {
      promptAnswer = () async => throw StateError('The wallet password has not been typed in this run.');

      await expectLater(approval.approve(reason: 'why'), throwsStateError);
    });
  });

  group('systemApprovalProvider', () {
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      test('uses the system authentication on ${platform.name}', () {
        debugDefaultTargetPlatformOverride = platform;
        final container = ProviderContainer();
        addTearDown(container.dispose);

        expect(container.read(systemApprovalProvider), isA<LocalAuthApproval>());
      });
    }

    test('asks for the wallet password on Linux, in the app\'s own prompt, checked against the seal', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      final seal = WalletPasswordSeal(derive: fakeWalletKey);
      await seal.choose('correct horse');
      final container = ProviderContainer(overrides: [walletPasswordSealProvider.overrideWithValue(seal)]);
      addTearDown(container.dispose);

      final approval = container.read(systemApprovalProvider);
      expect(approval, isA<PasswordApproval>());

      final result = approval.approve(reason: 'Authenticate to see recovery phrase');
      final request = container.read(passwordPromptProvider)!;
      expect(request.reason, 'Authenticate to see recovery phrase');
      expect(await request.check('correct horse'), isTrue);
      expect(await request.check('wrong horse'), isFalse);

      container.read(passwordPromptProvider.notifier).finish(approved: true);
      expect(await result, ApprovalResult.approved);
    });
  });
}
