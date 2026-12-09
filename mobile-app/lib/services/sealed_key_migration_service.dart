import 'package:quantus_sdk/quantus_sdk.dart';

/// Thrown when a recovery phrase entered to restore a lost sealed key derives
/// a different wallet than the accounts already stored on this device.
class WrongWalletRecoveryPhraseException implements Exception {
  const WrongWalletRecoveryPhraseException();
}

/// Handles one-time migration of legacy `FlutterSecureStorage` mnemonics into
/// the Rust hardware-backed [SealedWalletKeyStore] and restoration of sealed
/// keys removed by the OS when screen lock was disabled.
class SealedKeyMigrationService {
  const SealedKeyMigrationService({HdWalletService? hdWalletService}) : _hdWalletService = hdWalletService;

  final HdWalletService? _hdWalletService;

  HdWalletService get _hd => _hdWalletService ?? HdWalletService();

  Future<Set<int>> _softwareWalletIndices(SettingsService settings) async {
    final accounts = await settings.getAccounts();
    return {
      for (final a in accounts)
        if (a.accountType == AccountType.local || a.accountType == AccountType.encrypted) a.walletIndex,
    };
  }

  /// Software wallet indices that still have a legacy `FlutterSecureStorage`
  /// mnemonic and do not yet have a sealed key in [SettingsService.sealedKeyStore].
  Future<List<int>> walletsNeedingMigration(SettingsService settings) async {
    final sealed = settings.sealedKeyStore;
    if (sealed == null) return const [];
    final indices = (await _softwareWalletIndices(settings)).toList()..sort();
    final pending = <int>[];
    for (final walletIndex in indices) {
      final hasSealed = await sealed.hasPhrase(walletIndex);
      if (!hasSealed && await settings.hasLegacySecureStorageMnemonic(walletIndex)) {
        pending.add(walletIndex);
      }
    }
    return pending;
  }

  /// Software wallet indices that have neither a sealed key nor a legacy
  /// `FlutterSecureStorage` phrase (for example because the OS wiped the
  /// keystore when the device screen lock was turned off).
  Future<List<int>> walletsWithLostKeys(SettingsService settings) async {
    final sealed = settings.sealedKeyStore;
    if (sealed == null) return const [];
    final indices = (await _softwareWalletIndices(settings)).toList()..sort();
    final lost = <int>[];
    for (final walletIndex in indices) {
      final hasSealed = await sealed.hasPhrase(walletIndex);
      if (!hasSealed && !await settings.hasLegacySecureStorageMnemonic(walletIndex)) {
        lost.add(walletIndex);
      }
    }
    return lost;
  }

  /// Removes any leftover legacy `FlutterSecureStorage` entries for wallets
  /// whose phrases are already sealed in Rust (e.g. if an earlier migration was
  /// interrupted right after sealing).
  Future<void> cleanUpMigratedLegacyPhrases(SettingsService settings) async {
    final sealed = settings.sealedKeyStore;
    if (sealed == null) return;
    final indices = await _softwareWalletIndices(settings);
    for (final walletIndex in indices) {
      if (await sealed.hasPhrase(walletIndex) && await settings.hasLegacySecureStorageMnemonic(walletIndex)) {
        try {
          await settings.deleteLegacySecureStorageMnemonic(walletIndex);
        } catch (e) {
          quantusPrint('Legacy mnemonic cleanup failed for wallet $walletIndex: $e');
        }
      }
    }
  }

  /// Migrates [walletIndex] from `FlutterSecureStorage` into [sealedKeyStore],
  /// verifying read-back via one OS user-presence prompt before deleting the
  /// legacy entry. Pre-seeds the encrypted account's public wormhole lookahead
  /// book while the phrase is in memory so future polls need no prompt.
  Future<void> migrateWallet({
    required SettingsService settings,
    required EncryptedAccountService Function(int walletIndex) encryptedServiceFor,
    required int walletIndex,
    required String confirmPrompt,
    AccountsService? accountsService,
    String? encryptedAccountName,
  }) async {
    final sealed = settings.sealedKeyStore;
    if (sealed == null) return;
    if (!await sealed.isAvailable()) {
      throw const SealedKeyError(
        failure: SealedKeyFailure.unavailable,
        detail: 'A device screen lock is required to protect the recovery phrase.',
      );
    }

    final legacyPhrase = await settings.readLegacySecureStorageMnemonic(walletIndex);
    if (legacyPhrase == null) return;

    final accounts = await settings.getAccounts();
    final localAccounts = accounts
        .where((a) => a.walletIndex == walletIndex && a.accountType == AccountType.local)
        .toList();
    final verifyAccount = localAccounts.where((a) => a.index == 0).firstOrNull ?? localAccounts.firstOrNull;

    await sealed.sealPhrase(walletIndex, legacyPhrase);
    try {
      if (verifyAccount != null) {
        final released = await sealed.deriveAccountKeys(walletIndex, [
          AccountPath(path: verifyAccount.effectiveDerivationPath, scheme: verifyAccount.keyScheme),
        ], prompt: confirmPrompt);
        if (released.single.address != verifyAccount.accountId) {
          throw StateError(
            'Sealed phrase for wallet $walletIndex derived ${released.single.address}, expected ${verifyAccount.accountId}',
          );
        }
      } else {
        // Wallet has only an encrypted account stored: verify wormhole index 0.
        final encrypted = accounts
            .where((a) => a.walletIndex == walletIndex && a.accountType == AccountType.encrypted)
            .firstOrNull;
        final released = await sealed.deriveWormholeAddresses(walletIndex, [
          HdWalletService.wormholePath(index: 0),
        ], prompt: confirmPrompt);
        if (encrypted != null && released.single != encrypted.accountId) {
          throw StateError(
            'Sealed phrase for wallet $walletIndex derived ${released.single}, expected ${encrypted.accountId}',
          );
        }
      }
    } catch (_) {
      await sealed.deletePhrase(walletIndex);
      rethrow;
    }

    // Ensure the wallet's companion encrypted account exists and pre-seed its
    // public wormhole lookahead addresses while the phrase is still in hand.
    if (!HdWalletService.isDevAccount(legacyPhrase)) {
      if (accountsService != null && encryptedAccountName != null) {
        try {
          await accountsService.ensureEncryptedAccountFromMnemonic(
            walletIndex: walletIndex,
            name: encryptedAccountName,
            mnemonic: legacyPhrase,
          );
        } catch (e) {
          quantusPrint('Ensuring encrypted account during migration failed for wallet $walletIndex: $e');
        }
      }
      try {
        await encryptedServiceFor(walletIndex).seedLookaheadFromMnemonic(legacyPhrase);
      } catch (e) {
        quantusPrint('Seeding wormhole lookahead during migration failed for wallet $walletIndex: $e');
      }
    }

    await settings.deleteLegacySecureStorageMnemonic(walletIndex);
  }

  /// Restores a lost sealed key for [walletIndex] after verifying that [phrase]
  /// derives the same account(s) already stored for that wallet.
  Future<void> restoreWalletKey({
    required SettingsService settings,
    required EncryptedAccountService Function(int walletIndex) encryptedServiceFor,
    required int walletIndex,
    required String phrase,
    required String confirmPrompt,
  }) async {
    final sealed = settings.sealedKeyStore;
    if (sealed == null) throw StateError('Sealed key store is not enabled');
    if (!await sealed.isAvailable()) {
      throw const SealedKeyError(
        failure: SealedKeyFailure.unavailable,
        detail: 'A device screen lock is required to protect the recovery phrase.',
      );
    }

    final trimmed = phrase.trim();
    final accounts = await settings.getAccounts();
    final localAccounts = accounts
        .where((a) => a.walletIndex == walletIndex && a.accountType == AccountType.local)
        .toList();
    final verifyAccount = localAccounts.where((a) => a.index == 0).firstOrNull ?? localAccounts.firstOrNull;
    final encrypted = accounts
        .where((a) => a.walletIndex == walletIndex && a.accountType == AccountType.encrypted)
        .firstOrNull;
    final hd = _hd;

    if (verifyAccount != null) {
      final derived = hd.addressOf(
        hd.keyPairAtPath(trimmed, verifyAccount.effectiveDerivationPath, verifyAccount.keyScheme),
      );
      if (derived != verifyAccount.accountId) {
        throw const WrongWalletRecoveryPhraseException();
      }
    } else if (encrypted != null) {
      final derived = hd.deriveWormholeKeyPair(mnemonic: trimmed).address;
      if (derived != encrypted.accountId) {
        throw const WrongWalletRecoveryPhraseException();
      }
    }

    await sealed.sealPhrase(walletIndex, trimmed);
    try {
      if (verifyAccount != null) {
        final released = await sealed.deriveAccountKeys(walletIndex, [
          AccountPath(path: verifyAccount.effectiveDerivationPath, scheme: verifyAccount.keyScheme),
        ], prompt: confirmPrompt);
        if (released.single.address != verifyAccount.accountId) {
          throw StateError('Restored sealed phrase derived an unexpected address');
        }
      } else {
        final released = await sealed.deriveWormholeAddresses(walletIndex, [
          HdWalletService.wormholePath(index: 0),
        ], prompt: confirmPrompt);
        if (encrypted != null && released.single != encrypted.accountId) {
          throw StateError('Restored sealed phrase derived an unexpected wormhole address');
        }
      }
    } catch (_) {
      await sealed.deletePhrase(walletIndex);
      rethrow;
    }

    if (!HdWalletService.isDevAccount(trimmed)) {
      try {
        await encryptedServiceFor(walletIndex).seedLookaheadFromMnemonic(trimmed);
      } catch (e) {
        quantusPrint('Seeding wormhole lookahead during restore failed for wallet $walletIndex: $e');
      }
    }

    try {
      await settings.deleteLegacySecureStorageMnemonic(walletIndex);
    } catch (e) {
      quantusPrint('Legacy mnemonic cleanup during restore failed for wallet $walletIndex: $e');
    }
  }
}
