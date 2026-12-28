import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/screens/send/keystone_signature_scan_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/keystone_sign_cache.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/send/keystone_signing_session.dart';

import '../extensions.dart';
import '../fakes.dart';

/// [makeUnsignedTransactionData]'s transaction is built at block 42 for
/// [AppConstants.coldWalletTxMortalEraPeriodBlocks] (256) blocks, so it ends at block 298.
class _Substrate extends FakeSubstrateService {
  int currentBlock = 50;

  @override
  Future<int> getCurrentBlockNumber() async => currentBlock;
}

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));
  final signature = Uint8List(DilithiumScheme.mlDsa87.signatureWithPublicKeyBytes);

  late _Substrate substrate;
  late int submitted;
  late List<MethodCall> telemetry;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'selected_app_locale': 'en'});
    await SettingsService().initialize();
    substrate = _Substrate();
    submitted = 0;
    telemetry = recordTelemetry();
  });

  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('telemetrydecksdk'),
      null,
    ),
  );

  /// Shows the signature scan for a transaction whose submission ends as
  /// [submit] does.
  Future<AnimatedQrScanner> showScan(
    WidgetTester tester, {
    required Future<String> Function() submit,
    UnsignedTransactionData? unsignedData,
  }) async {
    await tester.pumpApp(
      KeystoneSignatureScanScreen(
        unsignedData: unsignedData ?? makeUnsignedTransactionData(),
        session: KeystoneSigningSession(
          account: makeAccount(3, accountType: AccountType.keystone),
          buildCall: () => throw StateError('The scan builds no call'),
          submitSigned: (ref, {required unsignedData, required signatureWithPublicKey}) {
            submitted++;
            return submit();
          },
        ),
      ),
      overrides: [substrateServiceProvider.overrideWithValue(substrate)],
    );
    await tester.pump();
    return tester.widget<AnimatedQrScanner>(find.byType(AnimatedQrScanner));
  }

  /// Hands [scanned] over as the scanner does with a whole payload: what its
  /// `onComplete` throws goes to its `onError`.
  Future<void> complete(WidgetTester tester, AnimatedQrScanner scanner, Uint8List scanned) async {
    try {
      await scanner.onComplete(scanned);
    } catch (error) {
      await scanner.onError(error);
    }
    await tester.pump();
  }

  testWidgets('a submission that fails is said as that, not as a signature that could not be read', (tester) async {
    final scanner = await showScan(tester, submit: () async => throw StateError('refused'));

    await complete(tester, scanner, signature);

    expect(submitted, 1);
    expect(find.text(l10n.sendReviewSubmitFailed), findsOneWidget);
    expect(find.text(l10n.keystoneScanError), findsNothing);
    expect(telemetry.map((call) => (call.arguments as Map<Object?, Object?>)['additionalPayload']), [
      {'errorName': 'Keystone signature processing failed', 'error': 'StateError'},
    ]);
  });

  testWidgets('a scan that is no signature is said as a signature that could not be read', (tester) async {
    final scanner = await showScan(tester, submit: () async => '0xhash');

    await complete(tester, scanner, Uint8List(10));

    expect(submitted, 0);
    expect(find.text(l10n.keystoneScanError), findsOneWidget);
    expect(find.text(l10n.sendReviewSubmitFailed), findsNothing);
  });

  testWidgets('frames the scanner cannot decode are said as a signature that could not be read', (tester) async {
    final scanner = await showScan(tester, submit: () async => '0xhash');

    await scanner.onError(const FormatException('not a UR'));
    await tester.pump();

    expect(submitted, 0);
    expect(find.text(l10n.keystoneScanError), findsOneWidget);
  });

  testWidgets('a signature back too late is said as expired, and is not submitted', (tester) async {
    final unsignedData = makeUnsignedTransactionData();
    final scanner = await showScan(tester, submit: () async => '0xhash', unsignedData: unsignedData);
    final payload = unsignedData.payloadToSign;
    substrate.currentBlock = payload.blockNumber + payload.eraPeriod - keystoneSignSubmitEraMarginBlocks;

    await complete(tester, scanner, signature);

    expect(submitted, 0);
    expect(find.text(l10n.keystoneScanExpired), findsOneWidget);
  });
}
