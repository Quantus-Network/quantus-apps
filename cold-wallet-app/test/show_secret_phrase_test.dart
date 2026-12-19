import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/settings_screen.dart';
import 'package:quantus_cold_wallet/screens/show_secret_phrase_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/wallet_fakes.dart';

class _RevealController extends WalletController {
  _RevealController({required this.revealed});

  final String? revealed;
  int calls = 0;

  @override
  WalletState build() => WalletState(status: WalletStatus.unlocked, accounts: testAccounts);

  @override
  Future<String?> revealPhrase() async {
    calls++;
    return revealed;
  }
}

void main() {
  Future<void> pumpSettings(WidgetTester tester, ProviderContainer container) async {
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Builder(
          builder: (context) => MaterialApp(theme: AppTheme.darkTheme(context), home: const SettingsScreen()),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('the secret phrase is gated by a fresh sealed read and starts hidden', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final keys = FakeColdKeys();
    final container = ProviderContainer(overrides: [coldKeyServiceProvider.overrideWithValue(keys)]);
    addTearDown(container.dispose);
    await tester.runAsync(() async {
      await awaitInit(container);
      await container
          .read(walletControllerProvider.notifier)
          .createWallet(mnemonic: testMnemonic, accounts: testAccounts);
    });
    keys.prompted.clear();
    await pumpSettings(tester, container);

    await tester.tap(find.text('Show secret phrase'));
    await tester.pumpAndSettle();

    expect(keys.prompted, hasLength(1));
    expect(find.byType(ShowSecretPhraseScreen), findsOneWidget);
    expect(find.text('Tap to reveal'), findsOneWidget);
    expect(find.text('abandon'), findsNothing);

    await tester.tap(find.text('Tap to reveal'));
    await tester.pump();
    expect(find.text('abandon'), findsNWidgets(11));
    expect(find.text('about'), findsOneWidget);

    await tester.tap(find.text('Tap to hide'));
    await tester.pump();
    expect(find.text('abandon'), findsNothing);

    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    expect(find.byType(ShowSecretPhraseScreen), findsNothing);
  });

  testWidgets('a dismissed prompt keeps the phrase closed', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final controller = _RevealController(revealed: null);
    final container = ProviderContainer(overrides: [walletControllerProvider.overrideWith(() => controller)]);
    addTearDown(container.dispose);
    await pumpSettings(tester, container);

    await tester.tap(find.text('Show secret phrase'));
    await tester.pumpAndSettle();

    expect(controller.calls, 1);
    expect(find.byType(ShowSecretPhraseScreen), findsNothing);
    expect(find.text('Could not confirm it is you.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('going inactive masks the phrase and hiding pops the screen', (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(
      ProviderScope(
        child: Builder(
          builder: (context) => MaterialApp(
            theme: AppTheme.darkTheme(context),
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const ShowSecretPhraseScreen(phrase: testMnemonic)),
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

    await tester.tap(find.text('Tap to reveal'));
    await tester.pump();
    expect(find.text('abandon'), findsNWidgets(11));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(find.text('abandon'), findsNothing);
    expect(find.text('Tap to reveal'), findsOneWidget);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpAndSettle();
    expect(find.byType(ShowSecretPhraseScreen), findsNothing);
  });
}
