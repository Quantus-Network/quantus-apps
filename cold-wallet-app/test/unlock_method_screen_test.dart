import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/key_created_screen.dart';
import 'package:quantus_cold_wallet/screens/unlock_method_screen.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/wallet_fakes.dart';

class _RecordingController extends WalletController {
  _RecordingController({this.failure});

  final Object? failure;
  int createCalls = 0;

  @override
  WalletState build() => const WalletState(status: WalletStatus.needsSetup);

  @override
  Future<void> createWallet({required String mnemonic, required List<ColdAccount> accounts}) async {
    createCalls++;
    if (failure != null) throw failure!;
    state = WalletState(status: WalletStatus.unlocked, accounts: accounts);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pump(
    WidgetTester tester, {
    required FakeColdKeys keys,
    required _RecordingController controller,
    bool restoring = false,
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          coldKeyServiceProvider.overrideWithValue(keys),
          walletControllerProvider.overrideWith(() => controller),
        ],
        child: Builder(
          builder: (context) => MaterialApp(
            theme: AppTheme.darkTheme(context),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          UnlockMethodScreen(mnemonic: testMnemonic, accounts: testAccounts, restoring: restoring),
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('seals behind OS user presence and advances to KeyCreatedScreen', (tester) async {
    final controller = _RecordingController();
    await pump(tester, keys: FakeColdKeys(available: true), controller: controller);

    expect(find.text('Confirm every signature'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
    expect(controller.createCalls, 0);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(controller.createCalls, 1);
    expect(find.byType(KeyCreatedScreen), findsOneWidget);
    expect(find.text('Key Created'), findsOneWidget);
    expect(find.text('Main key'), findsOneWidget);
    expect(find.text('Go To Wallet'), findsOneWidget);
    expect(find.byType(UnlockMethodScreen), findsNothing);
  });

  testWidgets('restoring pops back to the first route instead of showing KeyCreatedScreen', (tester) async {
    final controller = _RecordingController();
    await pump(tester, keys: FakeColdKeys(available: true), controller: controller, restoring: true);

    expect(find.text('Restore Key'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(controller.createCalls, 1);
    expect(find.byType(KeyCreatedScreen), findsNothing);
    expect(find.text('open'), findsOneWidget);
  });

  testWidgets('a cancelled prompt stays on the screen and can be retried', (tester) async {
    final controller = _RecordingController(failure: VaultAccessCancelled(PlatformException(code: 'cancel')));
    await pump(tester, keys: FakeColdKeys(available: true), controller: controller);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Cancelled. Tap to try again.'), findsOneWidget);
    expect(find.byType(KeyCreatedScreen), findsNothing);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(controller.createCalls, 2);
  });

  testWidgets('a storage failure is shown and nothing moves on', (tester) async {
    final controller = _RecordingController(failure: Exception('keystore down'));
    await pump(tester, keys: FakeColdKeys(available: true), controller: controller);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Secure storage failed. Nothing was saved.'), findsOneWidget);
    expect(find.byType(KeyCreatedScreen), findsNothing);
  });

  testWidgets('when no screen lock is configured, blocks sealing until re-checked', (tester) async {
    final keys = FakeColdKeys(available: false);
    final controller = _RecordingController();
    await pump(tester, keys: keys, controller: controller);

    expect(find.text(lockRequiredTitle), findsOneWidget);
    expect(find.text('Check again'), findsOneWidget);
    expect(controller.createCalls, 0);

    keys.available = true;
    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();

    expect(find.text('Confirm every signature'), findsOneWidget);
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(controller.createCalls, 1);
  });

  testWidgets('availability lookup failure shows securityCheckErrorTitle and Check again', (tester) async {
    final keys = FakeColdKeys(available: true)..refuseNext = SealedKeyFailure.platform;
    final controller = _RecordingController();
    await pump(tester, keys: keys, controller: controller);

    expect(find.text(securityCheckErrorTitle), findsOneWidget);
    expect(find.text('Check again'), findsOneWidget);

    await tester.tap(find.text('Check again'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm every signature'), findsOneWidget);
  });

  testWidgets('Key Created cannot be left by going back', (tester) async {
    final controller = _RecordingController();
    await pump(tester, keys: FakeColdKeys(available: true), controller: controller);

    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(KeyCreatedScreen), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(find.byType(KeyCreatedScreen), findsOneWidget);
  });
}
