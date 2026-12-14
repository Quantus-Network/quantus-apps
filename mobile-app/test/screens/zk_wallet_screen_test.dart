import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/v2/components/zk_sync_banner.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/zk_wallet_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/account_menu.dart';

import '../extensions.dart';

void main() {
  testWidgets('unchecked mining deposits offer manual sync and prioritize indexer catch-up', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().initialize();
    final account = Account(
      walletIndex: 1,
      index: AppConstants.encryptedAccountIndex,
      name: 'Cold',
      accountId: AppConstants.debugTestAddress,
      accountType: AccountType.encrypted,
      coldGenesis: knownNetworks.keys.first,
    );
    final book = ZkBook(account.coldGenesis!, account.accountId);
    book.branches.first.add(book.account);
    book.values[book.account] = {'0': 'test'};
    final coverage = ZkCoverage(book, {book.account: BigInt.from(137)});
    coverage.missing[book.account] = {for (int n = 1; n < 137; n++) BigInt.from(n)};

    // While indexer is behind, show Updating history before declaring gaps.
    coverage.updating = true;
    await tester.pumpApp(
      Scaffold(body: ZkSyncBanner(account: account)),
      overrides: [
        encryptedStateProvider(1).overrideWith(
          (ref) async => EncryptedAccountState(
            accountId: book.account,
            coverage: coverage,
            ownAddresses: {book.account},
            received: const [],
            spends: const {},
            utxos: const [],
            pendingChangeToken: BigInt.zero,
            nextIndex: 1,
            nextChangeIndex: 0,
          ),
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('Updating history'), findsOneWidget);
    expect(find.textContaining('136'), findsNothing);

    // Once caught up, show exact unchecked count without opening the scanner.
    coverage.updating = false;
    await tester.pumpApp(
      Scaffold(body: ZkSyncBanner(account: account)),
      overrides: [
        encryptedStateProvider(1).overrideWith(
          (ref) async => EncryptedAccountState(
            accountId: book.account,
            coverage: coverage,
            ownAddresses: {book.account},
            received: const [],
            spends: const {},
            utxos: const [],
            pendingChangeToken: BigInt.zero,
            nextIndex: 1,
            nextChangeIndex: 0,
          ),
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('136'), findsOneWidget);
    expect(find.byType(AnimatedQrScanner), findsNothing);
    await tester.tap(find.text('Sync with cold wallet'));
    await tester.pumpAndSettle();
    expect(find.byType(ZkWalletScreen), findsOneWidget);
    expect(find.text('Sync with cold wallet'), findsOneWidget);
    expect(find.byType(AnimatedQrScanner), findsNothing);
    expect(accountMenuOf(account, [account]), isNot(contains(AccountMenuItem.innerHash)));
    expect(accountMenuOf(account, [account]), isNot(contains(AccountMenuItem.recoveryPhrase)));
  });

  testWidgets('pending payment with pool-accepted tx hash still offers Resume payment', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await SettingsService().initialize();
    final account = Account(
      walletIndex: 2,
      index: AppConstants.encryptedAccountIndex,
      name: 'Cold',
      accountId: AppConstants.debugTestAddress,
      accountType: AccountType.encrypted,
      coldGenesis: knownNetworks.keys.first,
    );
    final book = ZkBook(account.coldGenesis!, account.accountId);
    book.branches.first.add(book.account);
    book.values[book.account] = {'0': '0x${'11' * 32}'};
    book.pending.add(
      ZkReservation(
        ZkMessage(ZkKind.payment, book.genesis, book.account, Uint8List.fromList([1, 2, 3])),
        ['0x${'11' * 32}'],
        OfflineReview(
          batch: 1,
          batches: 1,
          recipient: Uint8List(32),
          amount: 10,
          changeIndex: null,
          change: 0,
          fee: BigInt.one,
          remainder: BigInt.zero,
          height: 10,
          inputs: 1,
        ),
        transaction: '0xsubmitted_but_dropped',
      ),
    );
    final coverage = ZkCoverage(book, {book.account: BigInt.zero});

    await tester.pumpApp(
      ZkWalletScreen(account: account),
      overrides: [
        encryptedStateProvider(2).overrideWith(
          (ref) async => EncryptedAccountState(
            accountId: book.account,
            coverage: coverage,
            ownAddresses: {book.account},
            received: const [],
            spends: const {},
            utxos: const [],
            pendingChangeToken: BigInt.zero,
            nextIndex: 1,
            nextChangeIndex: 0,
          ),
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.text('0xsubmitted_but_dropped'), findsOneWidget);
    expect(find.text('Resume payment'), findsOneWidget);
  });
}
