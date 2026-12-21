import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/keystone_sign_cache.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/send/keystone_signing_session.dart';

import '../fakes.dart';

/// [makeUnsignedTransactionData]'s transaction is built at block 42 for
/// [AppConstants.coldWalletTxMortalEraPeriodBlocks] (256) blocks, so it ends at block 298.
class _Substrate extends FakeSubstrateService {
  _Substrate() : super(mnemonic: '');

  Future<int> Function() currentBlock = () async => 50;

  @override
  Future<int> getCurrentBlockNumber() => currentBlock();
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final signature = Uint8List(DilithiumScheme.mlDsa87.signatureWithPublicKeyBytes);

  late _Substrate substrate;
  late List<Uint8List> submitted;
  late Future<String> Function() submit;

  setUp(() {
    substrate = _Substrate();
    submitted = [];
    submit = () async => '0xhash';
  });

  Future<String> submitScanned(WidgetTester tester, Uint8List scanned) async {
    final ref = await pumpRef(tester, overrides: [substrateServiceProvider.overrideWithValue(substrate)]);
    final session = KeystoneSigningSession(
      account: makeAccount(3, accountType: AccountType.keystone),
      buildCall: () => throw StateError('No call is built here'),
      submitSigned: (ref, {required unsignedData, required signatureWithPublicKey}) {
        submitted.add(signatureWithPublicKey);
        return submit();
      },
    );
    return session.submitScanned(ref, unsignedData: makeUnsignedTransactionData(), signatureWithPublicKey: scanned);
  }

  /// The error [submitScanned] fails with, for the message it leads to.
  Future<Object> failure(WidgetTester tester, Uint8List scanned) async {
    try {
      await submitScanned(tester, scanned);
    } catch (error) {
      return error;
    }
    fail('The signature was submitted');
  }

  testWidgets('a good signature is submitted once and its hash returned', (tester) async {
    expect(await submitScanned(tester, signature), '0xhash');
    expect(submitted, [same(signature)]);
  });

  testWidgets('a scan that is no signature is a scan failure, and nothing is submitted', (tester) async {
    final error = await failure(tester, Uint8List(10));

    expect(error, isA<FormatException>());
    expect(keystoneScanFailureMessage(l10n, error), l10n.keystoneScanError);
    expect(submitted, isEmpty);
  });

  testWidgets('a failed submission is a submission failure, not a scan failure', (tester) async {
    final refused = StateError('refused');
    submit = () async => throw refused;

    final error = await failure(tester, signature);

    expect(error, isA<KeystoneSubmitException>().having((e) => e.cause, 'cause', same(refused)));
    expect(KeystoneSubmitException.causeOf(error), same(refused));
    expect(keystoneScanFailureMessage(l10n, error), l10n.sendReviewSubmitFailed);
    expect(submitted, hasLength(1));
  });

  testWidgets('a current block that cannot be read is a submission failure, and nothing is submitted', (tester) async {
    substrate.currentBlock = () async => throw StateError('node down');

    final error = await failure(tester, signature);

    expect(error, isA<KeystoneSubmitException>());
    expect(keystoneScanFailureMessage(l10n, error), l10n.sendReviewSubmitFailed);
    expect(submitted, isEmpty);
  });

  testWidgets('a signature back too late is expired, and nothing is submitted', (tester) async {
    substrate.currentBlock = () async =>
        42 + AppConstants.coldWalletTxMortalEraPeriodBlocks - keystoneSignSubmitEraMarginBlocks;

    final error = await failure(tester, signature);

    expect(error, isA<KeystoneEraExpiredException>());
    expect(keystoneScanFailureMessage(l10n, error), l10n.keystoneScanExpired);
    expect(submitted, isEmpty);
  });

  test('the submission message does not say the scan failed', () {
    expect(l10n.sendReviewSubmitFailed, isNot(l10n.keystoneScanError));
    expect(keystoneScanFailureMessage(l10n, const FormatException('not a UR')), l10n.keystoneScanError);
  });
}
