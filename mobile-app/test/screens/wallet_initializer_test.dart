import 'dart:async';
import 'dart:collection';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/providers/encrypted_account_renames_provider.dart';
import 'package:resonance_network_wallet/providers/local_auth_provider.dart';
import 'package:resonance_network_wallet/v2/screens/home/home_screen.dart';
import 'package:resonance_network_wallet/v2/screens/welcome/welcome_screen.dart';
import 'package:resonance_network_wallet/wallet_initializer.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/models/combined_transactions_list.dart';
import 'package:wallet_core/models/fiat_currency.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/active_account_transactions_provider.dart';
import 'package:wallet_core/providers/connectivity_provider.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/exchange_rate_service.dart';
import 'package:wallet_core/services/logout_service.dart';
import 'package:wallet_core/utils/serial_queue.dart';

import '../extensions.dart';
import '../fakes.dart';

/// A logout that only counts.
class _CountingLogout extends Fake implements LogoutService {
  int logouts = 0;

  @override
  Future<void> logout() async => logouts++;
}

/// The keychain the secure-storage test platform reads, which can be made to
/// fail every read, as a locked keychain does.
class _LockableKeychain extends MapBase<String, String> {
  final _entries = <String, String>{};
  Object? readError;

  @override
  String? operator [](Object? key) {
    if (readError case final error?) throw error;
    return _entries[key];
  }

  @override
  void operator []=(String key, String value) => _entries[key] = value;

  @override
  void clear() => _entries.clear();

  @override
  Iterable<String> get keys => _entries.keys;

  @override
  String? remove(Object? key) => _entries.remove(key);
}

/// What the app does at start when the first wallet's recovery phrase cannot
/// be read: it is wiped only when the person asks, and confirms.
void main() {
  const root = Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'qzRoot');
  const notice = 'Unable to read your recovery phrase from this device.';
  const confirmTitle = 'Remove all wallets from this device?';

  late _CountingLogout logout;
  late _LockableKeychain keychain;
  late List<MethodCall> telemetry;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    keychain = _LockableKeychain();
    FlutterSecureStorage.setMockInitialValues(keychain);
    final settings = SettingsService();
    await settings.initialize();
    await settings.saveAccounts([root]);
    await settings.setActiveAccount(const RegularAccount(root));
    await settings.setMainnetMigrationDone();
    logout = _CountingLogout();
    telemetry = recordTelemetry();
  });

  Finder button(String label) => find.widgetWithText(QuantusButton, label);

  // Behind the sheet a spinner turns, which never settles.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
  }

  /// Starts the app; [renames], when given, is the queue its Encrypted
  /// account renames wait in.
  Future<void> pumpStart(WidgetTester tester, {SerialQueue? renames}) async {
    await tester.pumpApp(
      const WalletInitializer(),
      overrides: [
        logoutServiceProvider.overrideWithValue(logout),
        // What Home needs once the phrase is found.
        localAuthProvider.overrideWith((ref) => TestLocalAuthController(authenticated: true)),
        isOnlineProvider.overrideWith((ref) => true),
        activeAccountTransactionsProvider.overrideWith(
          (ref, filter) => AsyncValue.data(CombinedTransactionsList.empty),
        ),
        balanceProvider.overrideWithValue(AsyncValue.data(BigInt.from(10).pow(15))),
        balanceProviderFamily.overrideWith((ref, accountId) async => BigInt.from(10).pow(15)),
        balanceDisplayProvider.overrideWithValue(
          const AsyncValue.data(
            CurrencyDisplayState(primaryAmount: '10', secondaryAmount: '10', selectedFiat: FiatCurrency.usd),
          ),
        ),
        backupReminderProvider.overrideWithValue(null),
        exchangeRateServiceProvider.overrideWithValue(ExchangeRateService(rates: {})),
        balancesServiceProvider.overrideWithValue(FakeBalancesService()),
        substrateServiceProvider.overrideWithValue(FakeSubstrateService()),
        hdWalletServiceProvider.overrideWithValue(FakeHdWalletService()),
        remoteConfigProvider.overrideWith((ref) {
          final config = RemoteConfigModel.fromJson({});
          return RemoteConfigNotifier(FakeRemoteConfigService(config, remote: config));
        }),
        if (renames != null) encryptedAccountRenamesProvider.overrideWithValue(renames),
      ],
    );
    await settle(tester);
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.tap(finder);
    await settle(tester);
  }

  testWidgets('the sheet offers Try Again and Remove Wallet, comes back when dismissed, and wipes nothing', (
    tester,
  ) async {
    await pumpStart(tester);

    expect(find.text('Wallet Error'), findsOneWidget);
    expect(find.text(notice), findsOneWidget);
    expect(button('Try Again'), findsOneWidget);
    expect(button('Remove Wallet'), findsOneWidget);
    expect(button('OK'), findsNothing);

    // A tap above the sheet dismisses it; it is asked again.
    await tester.tapAt(const Offset(20, 20));
    await settle(tester);

    expect(find.text(notice), findsOneWidget);
    expect(logout.logouts, 0);
  });

  group('an Encrypted account saved in English, with Indonesian chosen', () {
    const encrypted = Account(
      walletIndex: 0,
      index: AppConstants.encryptedAccountIndex,
      name: 'Encrypted Account',
      accountId: 'qzEncrypted',
      accountType: AccountType.encrypted,
    );

    setUp(() async {
      final settings = SettingsService();
      await settings.saveAccounts([root, encrypted]);
      await settings.setSelectedAppLocale('id');
      await settings.setMnemonic('a stored recovery phrase', 0);
    });

    Future<String> storedName() async =>
        (await SettingsService().getAccounts()).singleWhere((a) => a.accountId == encrypted.accountId).name;

    testWidgets('is named in Indonesian when the app opens', (tester) async {
      await pumpStart(tester);

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(await storedName(), 'Akun Terenkripsi');
      final container = ProviderScope.containerOf(tester.element(find.byType(HomeScreen)));
      container.read(accountsProvider);
      await tester.pump();
      final shown = container.read(accountsProvider).value!;
      expect(shown.singleWhere((a) => a.accountId == encrypted.accountId).name, 'Akun Terenkripsi');
    });

    testWidgets('is renamed at start only once the rename before it has finished', (tester) async {
      final renames = SerialQueue();
      final earlier = Completer<bool>();
      unawaited(renames.run(() => earlier.future));

      await pumpStart(tester, renames: renames);

      expect(find.byType(HomeScreen), findsOneWidget);
      expect(await storedName(), 'Encrypted Account');

      earlier.complete(false);
      await settle(tester);

      expect(await storedName(), 'Akun Terenkripsi');
    });
  });

  testWidgets('Try Again with the phrase readable again opens Home and wipes nothing', (tester) async {
    await pumpStart(tester);
    await SettingsService().setMnemonic('a stored recovery phrase', 0);

    await tap(tester, button('Try Again'));

    expect(find.text(notice), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(logout.logouts, 0);
  });

  testWidgets('Try Again with the keychain failing to read keeps the sheet, reports the failure and wipes nothing', (
    tester,
  ) async {
    await pumpStart(tester);
    keychain.readError = PlatformException(code: 'keychain-locked', message: 'The keychain is locked.');

    await tap(tester, button('Try Again'));

    expect(tester.takeException(), isNull);
    expect(find.text(notice), findsOneWidget);
    expect(button('Try Again'), findsOneWidget);
    expect(button('Remove Wallet'), findsOneWidget);
    expect(
      telemetry.where((call) => '${call.arguments}'.contains('Reading the recovery phrase again failed')),
      hasLength(1),
    );
    expect(logout.logouts, 0);

    // Once the keychain reads again, Try Again opens the wallet.
    keychain.readError = null;
    await SettingsService().setMnemonic('a stored recovery phrase', 0);
    await tap(tester, button('Try Again'));

    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('a keychain failing the first read shows the sheet, reports the failure and wipes nothing', (
    tester,
  ) async {
    keychain.readError = PlatformException(code: 'keychain-locked', message: 'The keychain is locked.');

    await pumpStart(tester);

    expect(tester.takeException(), isNull);
    expect(find.text(notice), findsOneWidget);
    expect(button('Try Again'), findsOneWidget);
    expect(button('Remove Wallet'), findsOneWidget);
    expect(telemetry.where((call) => '${call.arguments}'.contains('Reading the recovery phrase failed')), hasLength(1));
    expect(logout.logouts, 0);

    // Once the keychain reads again, Try Again opens the wallet.
    keychain.readError = null;
    await SettingsService().setMnemonic('a stored recovery phrase', 0);
    await tap(tester, button('Try Again'));

    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('Create New Wallet on Welcome opens Home, with no page in between', (tester) async {
    await SettingsService().saveAccounts([]);
    await pumpStart(tester);
    expect(find.byType(WelcomeScreenV2), findsOneWidget);

    await tap(tester, button('Create New Wallet'));

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.byType(WelcomeScreenV2), findsNothing);
    expect(button('Go to Wallet'), findsNothing);
    expect(await SettingsService().getMnemonic(0), 'a generated recovery phrase');
  });

  testWidgets('Remove Wallet, once confirmed, wipes and shows Welcome', (tester) async {
    await pumpStart(tester);

    await tap(tester, button('Remove Wallet'));
    expect(find.text(confirmTitle), findsOneWidget);
    expect(find.text('This cannot be undone.'), findsOneWidget);
    await tap(tester, button('Remove'));

    expect(logout.logouts, 1);
    expect(find.byType(WelcomeScreenV2), findsOneWidget);
  });

  testWidgets('cancelling the confirmation wipes nothing and asks again', (tester) async {
    await pumpStart(tester);

    await tap(tester, button('Remove Wallet'));
    await tap(tester, button('Cancel'));

    expect(find.text(confirmTitle), findsNothing);
    expect(find.text(notice), findsOneWidget);
    expect(logout.logouts, 0);
  });
}
