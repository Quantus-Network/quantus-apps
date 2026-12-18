import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/shared/constants/e2e_keys.dart';
import 'package:resonance_network_wallet/v2/screens/import/import_wallet_screen.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

import '../extensions.dart';
import '../fakes.dart';

const _twelveWords = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';

class _Settings extends FakeSettingsService {
  final accounts = <Account>[];
  final mnemonics = <int, String>{};

  @override
  Future<List<Account>> getAccounts() async => accounts;

  @override
  Future<String?> getMnemonic(int walletIndex) async => mnemonics[walletIndex];
}

void main() {
  late _Settings settings;
  late FakeHdWalletService hdWallet;

  setUp(() {
    settings = _Settings();
    hdWallet = FakeHdWalletService();
  });

  Future<void> import(WidgetTester tester, String phrase) async {
    await tester.pumpApp(
      const ImportWalletScreenV2(),
      overrides: [
        settingsServiceProvider.overrideWithValue(settings),
        hdWalletServiceProvider.overrideWithValue(hdWallet),
        accountsProvider.overrideWith((ref) => AccountsNotifier(AccountsService(), initialAccounts: settings.accounts)),
      ],
    );
    await tester.enterText(find.byType(EditableText), phrase);
    await tester.pump();
    await tester.tap(find.byKey(const Key(E2EKeys.importWalletButton)));
    await tester.pumpAndSettle();
  }

  testWidgets('a phrase that is not 12 or 24 words says so, with nothing before the message', (tester) async {
    await import(tester, 'abandon abandon about');

    expect(find.text('Recovery phrase must be 12 or 24 words'), findsOneWidget);
    expect(find.textContaining('Exception'), findsNothing);
  });

  testWidgets('a phrase that makes no keys says it is not valid, not what the Rust library threw', (tester) async {
    hdWallet.keyError = FakeHdLatticeError();

    await import(tester, _twelveWords);

    expect(find.text('This recovery phrase is not valid. Check the words and their order.'), findsOneWidget);
    expect(find.textContaining('Instance of'), findsNothing);
  });

  testWidgets('a phrase already in the app says so, with nothing before the message', (tester) async {
    settings.mnemonics[0] = _twelveWords;
    settings.accounts.add(const Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'qzCreated'));

    await import(tester, _twelveWords);

    expect(find.text('This wallet is already in the app'), findsOneWidget);
    expect(find.textContaining('Exception'), findsNothing);
  });

  testWidgets('any other failure says the import failed, not what was thrown', (tester) async {
    hdWallet.keyError = StateError('the library is not loaded');

    await import(tester, _twelveWords);

    expect(find.text("Couldn't import the wallet"), findsOneWidget);
    expect(find.textContaining('Bad state'), findsNothing);
  });
}
