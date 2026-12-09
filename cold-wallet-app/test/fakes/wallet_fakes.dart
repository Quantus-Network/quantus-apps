import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';

export 'fake_cold_keys.dart';

const testMnemonic = 'abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon abandon about';
const otherMnemonic = 'zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo zoo wrong';

final testAccounts = [ColdAccount(label: 'Main key', index: 0, scheme: DilithiumScheme.mlDsa87)];

/// Waits for the controller's startup read of secure storage.
Future<void> awaitInit(ProviderContainer container) async {
  while (container.read(walletControllerProvider).status == WalletStatus.initializing) {
    final error = container.read(walletControllerProvider).error;
    if (error != null) fail('wallet init failed: $error');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
