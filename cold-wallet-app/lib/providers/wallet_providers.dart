import 'dart:io';

import 'package:convert/convert.dart';
import 'package:cryptography/cryptography.dart' show SecretBoxAuthenticationError;
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/providers/sealed_wallet_controller.dart';
import 'package:quantus_cold_wallet/providers/wallet_controller.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';

export 'package:quantus_cold_wallet/providers/wallet_controller.dart';

/// Injectable so a test can stand in for the Rust key derivation.
final hdWalletServiceProvider = Provider<HdWalletService>((ref) => HdWalletService());

/// What the stored key is behind, read fresh each time a screen watches it
/// and again after every change of the wallet's state: the user can add or
/// remove the device lock between visits.
final keyProtectionProvider = FutureProvider.autoDispose<KeyProtection>((ref) {
  ref.watch(walletControllerProvider.select((s) => s.status));
  return ref.watch(walletControllerProvider.notifier).keyProtection();
}, retry: (_, _) => null);

/// The wallet on a device that keeps the recovery phrase in an encrypted
/// vault and opens it for the session with a device key.
class VaultWalletController extends WalletController {
  static const _keyLostMessage =
      'This device can no longer open the wallet. Reset it and restore the key from your recovery phrase.';
  static const _lockedMessage = 'Wallet is locked — unlock and try again. Nothing was signed.';

  final VaultService _vault = VaultService();

  List<int>? _keyBytes;

  VaultService get vault => _vault;
  HdWalletService get _hd => ref.read(hdWalletServiceProvider);

  @override
  bool get sealed => false;

  @override
  bool get promptInProgress => _vault.promptInProgress || auth.promptInProgress;

  @override
  Future<WalletState> load() async {
    if (!await _vault.hasWallet()) return const WalletState(status: WalletStatus.needsSetup);
    final canProtect = await auth.deviceCanProtect();
    if (await _vault.undoInterruptedMigration(canProtect: canProtect)) {
      return const WalletState(status: WalletStatus.needsMigration);
    }
    final plainKey = await _vault.plainKeyKind();
    if (plainKey != PlainKeyKind.none) {
      // A legacy entry without any device lock has lost the prompt the
      // previous app version kept it behind; the password and the no-lock
      // warning decide what replaces it.
      if (plainKey == PlainKeyKind.legacy && !canProtect && !await auth.isDeviceSecure()) {
        return const WalletState(status: WalletStatus.needsMigration);
      }
      return const WalletState(status: WalletStatus.locked, biometricEnabled: true);
    }
    if (auth.storeAuthenticatesOncePerProcess) {
      // Even an existence check opens the store and prompts there; the
      // first unlock opens it instead, and one that finds no entry moves
      // the wallet to migration. Without a device lock the store cannot be
      // opened at all, so only a password can open this vault.
      return canProtect
          ? const WalletState(status: WalletStatus.locked, biometricEnabled: true)
          : const WalletState(status: WalletStatus.needsMigration);
    }
    final bool protectedKey;
    try {
      protectedKey = await _vault.hasProtectedKey();
    } on VaultAccessCancelled {
      return const WalletState(status: WalletStatus.locked, biometricEnabled: true);
    } catch (e, st) {
      // The OS can no longer open the store (lock removed, key invalidated).
      // The vault stays; the lock screen offers the reset.
      debugPrint('Protected key store unavailable at startup: $e\n$st');
      return const WalletState(status: WalletStatus.locked, biometricEnabled: true, error: _keyLostMessage);
    }
    return WalletState(
      status: protectedKey ? WalletStatus.locked : WalletStatus.needsMigration,
      biometricEnabled: protectedKey,
    );
  }

  /// The key pair of the account at [address], derived at the point of use
  /// and never cached.
  Keypair _keypairFor(String address) {
    final mnemonic = state.mnemonic;
    final account = ref.read(addressesProvider)[address];
    if (mnemonic == null || account == null) throw const KeyRefused(_lockedMessage);
    return _hd.keyPairAtPath(mnemonic, account.derivationPath, account.scheme);
  }

  @override
  Map<String, ColdAccount> get addresses {
    final mnemonic = state.mnemonic;
    if (mnemonic == null) return const {};
    return {
      for (final account in state.accounts)
        _hd.addressOf(_hd.keyPairAtPath(mnemonic, account.derivationPath, account.scheme)): account,
    };
  }

  @override
  Uint8List publicKeyOf(String address) => _keypairFor(address).publicKey;

  @override
  int get phraseWords => (state.mnemonic ?? (throw StateError('Wallet is locked'))).split(' ').length;

  @override
  Future<Uint8List> signExtrinsic(String address, Uint8List message, {required int specVersion}) async =>
      signMessageWithPubkey(keypair: _keypairFor(address), message: message, specVersion: specVersion);

  @override
  Future<Uint8List> signNear(String address, List<int> transaction) async => _keypairFor(address).signNear(transaction);

  @override
  Future<String?> revealPhrase() async => await confirmPresence() ? state.mnemonic : null;

  @override
  Future<void> checkPhrase(String phrase, List<ColdAccount> accounts) async {
    for (final account in accounts) {
      _hd.keyPairAtPath(phrase, account.derivationPath, account.scheme);
    }
  }

  /// Creates the vault under an internal random secret and keeps its derived
  /// key in the device key entry, [protected] by user presence or plain. Any
  /// failure after the vault write (its read-back, a cancelled prompt, a
  /// storage error) removes the vault again and rethrows, so a vault without
  /// a readable key never survives creation, even when the cleanup's own
  /// prompt is cancelled as well.
  @override
  Future<void> createWallet({
    required String mnemonic,
    required List<ColdAccount> accounts,
    required bool protected,
  }) async {
    final List<int> keyBytes;
    try {
      keyBytes = await _writeVault(mnemonic, accounts);
      await _vault.storeBiometricKey(keyBytes, protected: protected);
    } catch (e, st) {
      debugPrint('Create wallet failed, removing the vault: $e\n$st');
      await _vault.discardVault();
      rethrow;
    }
    _keyBytes = keyBytes;
    state = WalletState(status: WalletStatus.unlocked, mnemonic: mnemonic, accounts: accounts, biometricEnabled: true);
  }

  /// Writes the vault under a fresh internal secret and returns its derived key.
  Future<List<int>> _writeVault(String mnemonic, List<ColdAccount> accounts) async {
    final secret = VaultService.randomSecret();
    await _vault.createVault(mnemonic: mnemonic, password: secret, accounts: accounts);
    return (await _vault.unlockWithPassword(secret)).keyBytes;
  }

  Future<bool> unlockWithPassword(String password) async {
    try {
      final result = await _vault.unlockWithPassword(password);
      _keyBytes = result.keyBytes;
      state = state.copyWith(status: WalletStatus.unlocked, mnemonic: result.mnemonic, accounts: result.accounts);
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
  @override
  Future<KeyProtection> keyProtection() async {
    final plainKey = await _vault.plainKeyKind();
    if (plainKey == PlainKeyKind.none) return KeyProtection.userPresence;
    if (await auth.deviceCanProtect()) return KeyProtection.upgradePending;
    return plainKey == PlainKeyKind.legacy ? KeyProtection.legacyPrompt : KeyProtection.none;
  }

  @override
  Future<void> sealBehindBiometrics() => throw StateError('A vault key is never sealed');

  /// The one way to the key: the prompt its protection needs, the read, and
  /// for a plain entry the device can now protect, the move behind user
  /// presence, whose own prompt is what gates that read. Null when a prompt
  /// was dismissed; throws as the vault does.
  Future<UnlockResult?> _openWithDeviceKey(String reason) async {
    final protection = await keyProtection();
    final passed = switch (protection) {
      KeyProtection.none => true,
      KeyProtection.legacyPrompt => await auth.authenticate(reason),
      KeyProtection.biometryEachUse || KeyProtection.passcodeEachUse => throw StateError('A vault key is never sealed'),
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
      state = state.copyWith(status: WalletStatus.unlocked, mnemonic: result.mnemonic, accounts: result.accounts);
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
  @override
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
      final keyBytes = await _writeVault(legacy.mnemonic, legacy.accounts);
      keyAttempted = true;
      await _vault.storeBiometricKey(keyBytes, protected: protected);
      _keyBytes = keyBytes;
    } catch (e, st) {
      debugPrint('Migration failed, restoring the password vault: $e\n$st');
      await _vault.restoreVaultBackupIfPresent();
      if (keyAttempted) await _vault.deleteKeyEntry(protected: protected);
      rethrow;
    }
    await _vault.deleteVaultBackup();
    state = WalletState(
      status: WalletStatus.unlocked,
      mnemonic: legacy.mnemonic,
      accounts: legacy.accounts,
      biometricEnabled: true,
    );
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

  @override
  Future<void> saveAccounts(List<ColdAccount> accounts) async {
    final mnemonic = state.mnemonic;
    final keyBytes = _keyBytes;
    if (mnemonic == null || keyBytes == null) throw StateError('Wallet is locked');

    await _vault.replaceContents(
      keyBytes: keyBytes,
      contents: VaultContents(mnemonic: mnemonic, accounts: accounts),
    );
    state = state.copyWith(accounts: accounts);
  }

  void lock() {
    if (state.status != WalletStatus.unlocked) return;
    _keyBytes = null;
    state = WalletState(status: WalletStatus.locked, biometricEnabled: state.biometricEnabled);
  }

  /// The lifecycle re-lock. Android's system prompt for the protected store
  /// pauses the activity; that is not the user leaving the app.
  @override
  void lockOnBackground() {
    if (_vault.promptInProgress || auth.promptInProgress) return;
    lock();
  }

  /// A wipe the user cancels at its system prompt leaves the vault, and with
  /// it the key the session holds.
  @override
  Future<void> wipe() async {
    await _vault.wipe();
    _keyBytes = null;
    state = const WalletState(status: WalletStatus.needsSetup);
  }
}

/// A phone seals the phrase; the host the tests run on, which has no sealed
/// store, keeps the vault.
final walletControllerProvider = NotifierProvider<WalletController, WalletState>(
  () => Platform.isIOS || Platform.isAndroid ? SealedWalletController() : VaultWalletController(),
);

/// Every account, in the order they were added to the wallet.
final accountsProvider = Provider<List<ColdAccount>>((ref) => ref.watch(walletControllerProvider).accounts);

/// Every account's address, resolved once per change of the wallet so a
/// scanned request can be matched to the account that must sign it. Addresses
/// only — key pairs are derived at the point of use and never cached.
final addressesProvider = Provider<Map<String, ColdAccount>>((ref) {
  ref.watch(walletControllerProvider.select((s) => (s.status, s.mnemonic, s.accounts)));
  return ref.watch(walletControllerProvider.notifier).addresses;
});

/// The address of the account whose ML-DSA-65 public key is [publicKeyHex],
/// or null when no account in this wallet holds it. A NEAR transaction names
/// its key rather than a Quantus address, and the address is a hash of the
/// key, so each ML-DSA-65 account's key is compared. Keyed by hex so equal
/// keys resolve to the same provider instance.
final nearKeyOwnerProvider = Provider.family<String?, String>((ref, publicKeyHex) {
  final wallet = ref.watch(walletControllerProvider.notifier);
  for (final entry in ref.watch(addressesProvider).entries) {
    if (entry.value.scheme != DilithiumScheme.mlDsa65) continue;
    if (hex.encode(wallet.publicKeyOf(entry.key)) == publicKeyHex) return entry.key;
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
