import 'package:quantus_sdk/src/models/zk_message.dart';
import 'package:quantus_sdk/src/services/settings_service.dart';

/// Persistence boundary for a cold-backed encrypted account's viewing book.
/// Keeps [EncryptedAccountService] decoupled from storage details and avoids
/// nullable callback force-unwraps.
class ColdViewingCustody {
  final Future<ZkBook?> Function() _load;
  final Future<void> Function(ZkBook book) _save;

  const ColdViewingCustody({required Future<ZkBook?> Function() load, required Future<void> Function(ZkBook book) save})
    : _load = load,
      _save = save;

  factory ColdViewingCustody.fromSettings(SettingsService settings, int walletIndex) => ColdViewingCustody(
    load: () => settings.viewingBook(walletIndex),
    save: (book) => settings.viewingBookStore.save(book),
  );

  Future<ZkBook?> load() => _load();

  Future<void> save(ZkBook book) => _save(book);
}
