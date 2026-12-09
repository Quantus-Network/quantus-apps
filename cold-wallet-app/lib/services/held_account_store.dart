import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:quantus_cold_wallet/models/held_account.dart';

/// Keeps the wallet's public account list in a plain keychain entry so it
/// survives if the OS removes the sealed recovery phrase when the screen lock
/// is turned off.
class HeldAccountStore {
  static const _key = 'cold_held_accounts';
  static const _storage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device, synchronizable: false),
  );

  Future<HeldAccounts?> read() async {
    final text = await _storage.read(key: _key);
    return text == null ? null : HeldAccounts.decode(text);
  }

  Future<void> write(HeldAccounts accounts) => _storage.write(key: _key, value: accounts.encode());

  Future<void> delete() => _storage.delete(key: _key);
}
