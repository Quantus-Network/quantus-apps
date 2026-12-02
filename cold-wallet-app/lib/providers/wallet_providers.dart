import 'package:convert/convert.dart';
import 'package:cryptography/cryptography.dart' show SecretBoxAuthenticationError;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/services/cold_auth_service.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';

enum WalletStatus { initializing, needsSetup, needsMigration, locked, unlocked }

/// What the device key entry is behind. [upgradePending] is a plain entry on
/// a device that can now protect it: the next read moves it behind user
/// presence, and that move's prompt gates the read. [legacyPrompt] is a plain
/// entry the previous app version kept behind its own device prompt, which
/// stays in front of it. [none] was accepted on the no-lock warning.
enum KeyProtection { userPresence, upgradePending, legacyPrompt, none }

/// [WalletState.error] after the user dismissed the device prompt.
const unlockCancelledError = 'cancelled';

@immutable
class WalletState {
  final WalletStatus status;
  final String? mnemonic;
  final List<ColdAccount> accounts;

  /// Vault entries a newer build stored with a scheme this build does not
  /// know: listed, but they cannot be derived or used here.
  final List<UnsupportedColdAccount> unsupportedAccounts;

  /// A device key entry exists, so the vault opens without a password.
  final bool biometricEnabled;
  final String? error;

  const WalletState({
    required this.status,
    this.mnemonic,
    this.accounts = const [],
    this.unsupportedAccounts = const [],
    this.biometricEnabled = false,
    this.error,
  });

  WalletState copyWith({
    WalletStatus? status,
    String? mnemonic,
    List<ColdAccount>? accounts,
    List<UnsupportedColdAccount>? unsupportedAccounts,
    bool? biometricEnabled,
    String? error,
  }) => WalletState(
    status: status ?? this.status,
    mnemonic: mnemonic ?? this.mnemonic,
    accounts: accounts ?? this.accounts,
    unsupportedAccounts: unsupportedAccounts ?? this.unsupportedAccounts,
    biometricEnabled: biometricEnabled ?? this.biometricEnabled,
    error: error,
  );

  /// [this] unlocked on [contents].
  WalletState unlockedWith(VaultContents contents) => copyWith(
    status: WalletStatus.unlocked,
    mnemonic: contents.mnemonic,
    accounts: contents.accounts,
    unsupportedAccounts: contents.unsupportedAccounts,
  );
}

/// Injectable so a test can stand in for the platform biometric prompt.
final coldAuthServiceProvider = Provider<ColdAuthService>((ref) => ColdAuthService());

/// Injectable so a test can stand in for the Rust key derivation.
final hdWalletServiceProvider = Provider<HdWalletService>((ref) => HdWalletService());

/// What the stored key is behind, read fresh each time a screen watches it
/// and again after every change of the wallet's state: the user can add or
/// remove the device lock between visits.
final keyProtectionProvider = FutureProvider.autoDispose<KeyProtection>((ref) {
  ref.watch(walletControllerProvider.select((s) => s.status));
  return ref.watch(walletControllerProvider.notifier).keyProtection();
});

class WalletController extends Notifier<WalletState> {
  static const _keyLostMessage =
      'This device can no longer open the wallet. Reset it and restore the key from your recovery phrase.';

  final VaultService _vault = VaultService();

  List<int>? _keyBytes;

  /// The opened vault's contents, held with [_keyBytes]: account changes are
  /// written over them, so entries this build cannot use are kept.
  VaultContents? _contents;

  VaultService get vault => _vault;
  ColdAuthService get auth => ref.read(coldAuthServiceProvider);

  @override
  WalletState build() {
    _init();
    return const WalletState(status: WalletStatus.initializing);
  }

  Future<void> _init() async {
    try {
      if (!await _vault.hasWallet()) {
        state = const WalletState(status: WalletStatus.needsSetup);
        return;
      }
      final canProtect = await auth.deviceCanProtect();
      if (await _vault.restoreVaultBackupIfPresent()) {
        // A migration died between its vault write and a verified key entry:
        // the password vault is back, so any entry it left is for a vault
        // that no longer exists.
        debugPrint('Restored the vault backup of an interrupted migration');
        await _vault.deleteKeyEntry(protected: false);
        if (canProtect) await _vault.deleteKeyEntry(protected: true);
        state = const WalletState(status: WalletStatus.needsMigration);
        return;
      }
      final plainKey = await _vault.plainKeyKind();
      if (plainKey != PlainKeyKind.none) {
        // A legacy entry without any device lock has lost the prompt the
        // previous app version kept it behind; the password and the no-lock
        // warning decide what replaces it.
        if (plainKey == PlainKeyKind.legacy && !canProtect && !await auth.isDeviceSecure()) {
          state = const WalletState(status: WalletStatus.needsMigration);
          return;
        }
        state = const WalletState(status: WalletStatus.locked, biometricEnabled: true);
        return;
      }
      if (auth.storeAuthenticatesOncePerProcess) {
        // Even an existence check opens the store and prompts there; the
        // first unlock opens it instead, and one that finds no entry moves
        // the wallet to migration. Without a device lock the store cannot be
        // opened at all, so only a password can open this vault.
        state = canProtect
            ? const WalletState(status: WalletStatus.locked, biometricEnabled: true)
            : const WalletState(status: WalletStatus.needsMigration);
        return;
      }
      final bool protectedKey;
      try {
        protectedKey = await _vault.hasProtectedKey();
      } on VaultAccessCancelled {
        state = const WalletState(status: WalletStatus.locked, biometricEnabled: true);
        return;
      } catch (e, st) {
        // The OS can no longer open the store (lock removed, key invalidated).
        // The vault stays; the lock screen offers the reset.
        debugPrint('Protected key store unavailable at startup: $e\n$st');
        state = const WalletState(status: WalletStatus.locked, biometricEnabled: true, error: _keyLostMessage);
        return;
      }
      state = WalletState(
        status: protectedKey ? WalletStatus.locked : WalletStatus.needsMigration,
        biometricEnabled: protectedKey,
      );
    } catch (e, st) {
      debugPrint('Wallet init failed reading secure storage: $e\n$st');
      state = WalletState(status: WalletStatus.initializing, error: 'Could not read secure storage.\n$e');
    }
  }

  Future<void> retryInit() async {
    state = const WalletState(status: WalletStatus.initializing);
    await _init();
  }

  /// Creates the vault under an internal random secret and keeps its derived
  /// key in the device key entry, [protected] by user presence or plain. Any
  /// failure after the vault write (its read-back, a cancelled prompt, a
  /// storage error) removes the vault again and rethrows, so a vault without
  /// a readable key never survives creation, even when the cleanup's own
  /// prompt is cancelled as well.
  Future<void> createWallet({
    required String mnemonic,
    required List<ColdAccount> accounts,
    required bool protected,
  }) async {
    final contents = VaultContents(mnemonic: mnemonic, accounts: accounts);
    final List<int> keyBytes;
    try {
      keyBytes = await _writeVault(contents);
      await _vault.storeBiometricKey(keyBytes, protected: protected);
    } catch (e, st) {
      debugPrint('Create wallet failed, removing the vault: $e\n$st');
      await _vault.discardIncompleteVault();
      rethrow;
    }
    _keyBytes = keyBytes;
    _contents = contents;
    state = const WalletState(status: WalletStatus.unlocked, biometricEnabled: true).unlockedWith(contents);
  }

  /// Writes the vault under a fresh internal secret and returns its derived key.
  Future<List<int>> _writeVault(VaultContents contents) async {
    final secret = VaultService.randomSecret();
    await _vault.writeVault(password: secret, contents: contents);
    return (await _vault.unlockWithPassword(secret)).keyBytes;
  }

  Future<bool> unlockWithPassword(String password) async {
    try {
      final result = await _vault.unlockWithPassword(password);
      _keyBytes = result.keyBytes;
      _contents = result.contents;
      state = state.unlockedWith(result.contents);
      return true;
    } catch (e) {
      debugPrint('Password unlock failed: $e');
      return false;
    }
  }

  /// What the key entry is behind right now. Decided at each read rather than
  /// at startup, since the device lock can be added or removed while the app
  /// runs. Never opens the protected store: a vault without a plain entry
  /// keeps its key there by construction.
  Future<KeyProtection> keyProtection() async {
    final plainKey = await _vault.plainKeyKind();
    if (plainKey == PlainKeyKind.none) return KeyProtection.userPresence;
    if (await auth.deviceCanProtect()) return KeyProtection.upgradePending;
    return plainKey == PlainKeyKind.legacy ? KeyProtection.legacyPrompt : KeyProtection.none;
  }

  /// The one way to the key: the prompt its protection needs, the read, and
  /// for a plain entry the device can now protect, the move behind user
  /// presence, whose own prompt is what gates that read. Null when a prompt
  /// was dismissed; throws as the vault does.
  Future<UnlockResult?> _openWithDeviceKey(String reason) async {
    final protection = await keyProtection();
    final passed = switch (protection) {
      KeyProtection.none => true,
      KeyProtection.legacyPrompt => await auth.authenticate(reason),
      // Android's store answers silently once it has prompted in this
      // process; the first read of a process and every iOS read are gated by
      // the store itself.
      KeyProtection.userPresence ||
      KeyProtection.upgradePending => !_vault.protectedStoreOpened || await auth.gateProtectedRead(reason),
    };
    if (!passed) return null;
    final result = await _vault.unlockWithBiometricKey();
    if (protection == KeyProtection.upgradePending) await _vault.storeBiometricKey(result.keyBytes, protected: true);
    return result;
  }

  /// Opens the vault with the device key ([_openWithDeviceKey]). Returns
  /// false with [WalletState.error] set: [unlockCancelledError] for a
  /// dismissed prompt, a message for a key this device can no longer release.
  Future<bool> unlockWithBiometric() async {
    try {
      final result = await _openWithDeviceKey('Unlock your cold wallet');
      if (result == null) {
        state = state.copyWith(error: unlockCancelledError);
        return false;
      }
      _keyBytes = result.keyBytes;
      _contents = result.contents;
      state = state.unlockedWith(result.contents);
      return true;
    } on VaultAccessCancelled {
      state = state.copyWith(error: unlockCancelledError);
      return false;
    } on SecretBoxAuthenticationError {
      // The vault removed a key that belonged to a previous vault; nothing
      // else can open this vault.
      debugPrint('Biometric unlock failed with a stale key; biometric unlock disabled');
      state = state.copyWith(biometricEnabled: false, error: _keyLostMessage);
      return false;
    } on StateError catch (e) {
      // A vault with no key entry is a password wallet.
      debugPrint('Biometric unlock found nothing to unlock with: $e');
      state = const WalletState(status: WalletStatus.needsMigration);
      return false;
    } catch (e, st) {
      debugPrint('Biometric unlock failed: $e\n$st');
      state = state.copyWith(error: '$_keyLostMessage\n$e');
      return false;
    }
  }

  /// Moves a password vault to the device key, [protected] by user presence
  /// or, once the user accepted the no-lock warning, plain: a rotation to an
  /// internal secret, then the key entry, with the old blob kept aside until
  /// the entry is verified readable. Returns false for a wrong password
  /// before anything is written. A cancelled prompt or a storage failure
  /// after the rotation puts the password vault back and rethrows, so the old
  /// password keeps working; the plain entry is never a fallback for that.
  /// A legacy vault has no key entry, so the protected store is not probed:
  /// on a device that cannot protect it cannot even be opened.
  Future<bool> migrateLegacy(String password, {required bool protected}) async {
    final UnlockResult legacy;
    try {
      legacy = await _vault.unlockWithPassword(password);
    } on SecretBoxAuthenticationError {
      debugPrint('Migration: password rejected');
      return false;
    }
    await _vault.backupVaultForMigration();
    var keyAttempted = false;
    try {
      final keyBytes = await _writeVault(legacy.contents);
      keyAttempted = true;
      await _vault.storeBiometricKey(keyBytes, protected: protected);
      _keyBytes = keyBytes;
      _contents = legacy.contents;
    } catch (e, st) {
      debugPrint('Migration failed, restoring the password vault: $e\n$st');
      await _vault.restoreVaultBackupIfPresent();
      if (keyAttempted) await _vault.deleteKeyEntry(protected: protected);
      rethrow;
    }
    await _vault.deleteVaultBackup();
    state = const WalletState(status: WalletStatus.unlocked, biometricEnabled: true).unlockedWith(legacy.contents);
    return true;
  }

  /// A fresh user-presence check through [_openWithDeviceKey], so it prompts
  /// exactly where an unlock would, nothing for an accepted plain entry. The
  /// key read back must be the one this session unlocked with. False when
  /// the prompt was dismissed.
  Future<bool> confirmPresence() async {
    final keyBytes = _keyBytes;
    if (keyBytes == null) throw StateError('Wallet is locked');
    try {
      final result = await _openWithDeviceKey('Confirm it is you to show the recovery phrase');
      return result != null && listEquals(result.keyBytes, keyBytes);
    } on VaultAccessCancelled {
      return false;
    }
  }

  /// Adds an account derived from the seed already in the vault.
  Future<void> addAccount(ColdAccount account) => _saveEntries([..._openContents.entries, account]);

  Future<void> renameAccount(ColdAccount account, String label) {
    _requireHeld(account);
    return _saveEntries([
      for (final entry in _openContents.entries)
        entry is ColdAccount && entry.derivesSameKey(account) ? entry.withLabel(label) : entry,
    ]);
  }

  /// Drops [account] from the vault. The seed still derives it, so adding the
  /// same derivation path again brings it back. The last account this build
  /// can derive stays, whatever entries it cannot use remain.
  Future<void> removeAccount(ColdAccount account) {
    _requireHeld(account);
    final entries = [
      for (final entry in _openContents.entries)
        if (!(entry is ColdAccount && entry.derivesSameKey(account))) entry,
    ];
    if (!entries.any((entry) => entry is ColdAccount)) throw StateError('The last account cannot be removed');
    return _saveEntries(entries);
  }

  void _requireHeld(ColdAccount account) {
    if (!state.accounts.any(account.derivesSameKey)) throw StateError('Account ${account.label} is not in this wallet');
  }

  VaultContents get _openContents => _contents ?? (throw StateError('Wallet is locked'));

  /// Stores [entries] as the vault's account list, over the contents it was
  /// opened with.
  Future<void> _saveEntries(List<VaultAccount> entries) async {
    final keyBytes = _keyBytes;
    if (keyBytes == null) throw StateError('Wallet is locked');
    final contents = _openContents.withEntries(entries);

    await _vault.replaceContents(keyBytes: keyBytes, contents: contents);
    _contents = contents;
    state = state.copyWith(accounts: contents.accounts, unsupportedAccounts: contents.unsupportedAccounts);
  }

  void lock() {
    if (state.status != WalletStatus.unlocked) return;
    _keyBytes = null;
    _contents = null;
    state = WalletState(status: WalletStatus.locked, biometricEnabled: state.biometricEnabled);
  }

  /// The lifecycle re-lock. Android's system prompt for the protected store
  /// pauses the activity; that is not the user leaving the app.
  void lockOnBackground() {
    if (_vault.promptInProgress || auth.promptInProgress) return;
    lock();
  }

  /// A wipe the user cancels at its system prompt leaves the vault, and with
  /// it the key the session holds.
  Future<void> wipe() async {
    await _vault.wipe();
    _keyBytes = null;
    _contents = null;
    state = const WalletState(status: WalletStatus.needsSetup);
  }
}

final walletControllerProvider = NotifierProvider<WalletController, WalletState>(WalletController.new);

/// Every account, in the order they were added to the wallet.
final accountsProvider = Provider<List<ColdAccount>>((ref) => ref.watch(walletControllerProvider).accounts);

/// Vault entries this build cannot use, in vault order.
final unsupportedAccountsProvider = Provider<List<UnsupportedColdAccount>>(
  (ref) => ref.watch(walletControllerProvider).unsupportedAccounts,
);

/// Every account's address, resolved once per unlock so a scanned request can
/// be matched to the account that must sign it. Addresses only — key pairs are
/// derived at the point of use and never cached.
final addressesProvider = Provider<Map<String, ColdAccount>>((ref) {
  final mnemonic = ref.watch(walletControllerProvider).mnemonic;
  if (mnemonic == null) return const {};
  final service = HdWalletService();
  return {
    for (final account in ref.watch(accountsProvider))
      service.keyPairAtPath(mnemonic, account.derivationPath, account.scheme).ss58Address: account,
  };
});

Keypair? keypairFor(WidgetRef ref, String address) {
  final mnemonic = ref.read(walletControllerProvider).mnemonic;
  final account = ref.read(addressesProvider)[address];
  if (mnemonic == null || account == null) return null;
  return HdWalletService().keyPairAtPath(mnemonic, account.derivationPath, account.scheme);
}

/// The address of the account whose ML-DSA-65 public key is [publicKeyHex],
/// or null when no account in this wallet holds it. A NEAR transaction names
/// its key rather than a Quantus address, and the address is a hash of the
/// key, so each ML-DSA-65 account's key pair is derived and compared. Keyed
/// by hex so equal keys resolve to the same provider instance.
final nearKeyOwnerProvider = Provider.family<String?, String>((ref, publicKeyHex) {
  final mnemonic = ref.watch(walletControllerProvider).mnemonic;
  if (mnemonic == null) return null;
  final service = HdWalletService();
  for (final entry in ref.watch(addressesProvider).entries) {
    if (entry.value.scheme != DilithiumScheme.mlDsa65) continue;
    final keypair = service.keyPairAtPath(mnemonic, entry.value.derivationPath, entry.value.scheme);
    if (hex.encode(keypair.publicKey) == publicKeyHex) return entry.key;
  }
  return null;
});

/// The first account, which the home screen leads with.
final addressProvider = Provider<String?>((ref) => ref.watch(addressesProvider).keys.firstOrNull);

/// The address a derivation path produces, so an account can be checked before
/// it is added. Auto-disposed: a path still being typed is not worth keeping.
final derivedAddressProvider = FutureProvider.autoDispose.family<String, ({String path, DilithiumScheme scheme})>((
  ref,
  key,
) async {
  final mnemonic = ref.watch(walletControllerProvider).mnemonic;
  if (mnemonic == null) throw StateError('Wallet is locked');
  return HdWalletService().keyPairAtPath(mnemonic, key.path, key.scheme).ss58Address;
});
