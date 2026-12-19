import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:quantus_sdk/src/models/account.dart';
import 'package:quantus_sdk/src/models/active_swap.dart';
import 'package:quantus_sdk/src/models/display_account.dart';
import 'package:quantus_sdk/src/models/multisig_account.dart';
import 'package:quantus_sdk/src/rust/api/crypto.dart';
import 'package:quantus_sdk/src/services/hd_wallet_service.dart';
import 'package:quantus_sdk/src/services/network/active_network.dart';
import 'package:quantus_sdk/src/services/recovery_phrase_seal.dart';
import 'package:quantus_sdk/src/services/sealed_wallet_key_store.dart';
import 'package:quantus_sdk/src/utils/print.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// An account was stored, but making it the active account failed.
class AccountNotActivatedException implements Exception {
  const AccountNotActivatedException(this.cause);

  /// Why storing the active account failed.
  final Object cause;

  @override
  String toString() => 'AccountNotActivatedException: $cause';
}

class SettingsService {
  static final SettingsService _instance = SettingsService._internal();
  factory SettingsService() => _instance;
  SettingsService._internal();

  late SharedPreferences _prefs;

  /// Whether a Mac keeps the seed phrase in the data-protection keychain
  /// ([initialize]).
  bool _usesMacDataProtectionKeychain = false;

  // On macOS the login keychain, which only a build with the same signature
  // reads.
  static const _loginKeychainStorage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
    mOptions: MacOsOptions(usesDataProtectionKeychain: false),
  );
  // On macOS the data-protection keychain, which every build the team signs
  // reads (the App Store's and the Developer ID one alike).
  static const _dataProtectionKeychainStorage = FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.unlocked_this_device),
    mOptions: MacOsOptions(accessibility: KeychainAccessibility.unlocked_this_device, usesDataProtectionKeychain: true),
  );

  FlutterSecureStorage get _secureStorage =>
      _usesMacDataProtectionKeychain ? _dataProtectionKeychainStorage : _loginKeychainStorage;

  // New keys for multi-account support
  static const String _accountsKey = 'accounts_v5';
  static const String _addressBookKey = 'address_book';

  static const String _activeAccountIndexKey = 'active_account_index';
  static const String _activeAccountIdKey = 'active_account_id';
  static const String _activeDisplayAccountKey = 'active_display_account';

  // What belongs to one chain is kept under a key of the network the app is
  // on: a multisig or a swap of one chain is not on another.
  static String get _multisigAccountsKey => ActiveNetwork.key('multisig_accounts_v1');
  static String get _activeSwapsKey => ActiveNetwork.key('active_swaps_v1');

  static const String _balanceHiddenKey = 'balance_hidden';
  static const String _currencyFlippedKey = 'currency_flipped';
  static const String _selectedFiatCurrencyKey = 'selected_fiat_currency';
  static const String _selectedAppLocaleKey = 'selected_app_locale';
  static const String _legacyActiveSwapKey = 'active_swap_v1';

  // referral status
  static const String hasCheckedReferralKey = 'referral_check';
  static const String referralCodeKey = 'referral_code';
  static const String hasWatchedQuestsPromoKey = 'quests_promo';
  static const String existingUserSeenPromoVideoKey = 'existing_user_seen_promo_video';
  static const String mainnetMigrationDoneKey = 'mainnet_migration_done';

  static const _legacyStorage = FlutterSecureStorage(mOptions: MacOsOptions(usesDataProtectionKeychain: false));
  static const _migratedKeychainKey = 'keychain_migrated_to_this_device';
  bool _keychainMigrated = false;
  static const _macPhrasesMovedKey = 'mac_phrases_moved_to_data_protection_keychain';
  bool _macPhrasesMoved = false;

  /// With [macDataProtectionKeychain], a Mac keeps the seed phrase in the
  /// data-protection keychain, and moves there what an earlier version kept
  /// in the login keychain. Only an app signed with the team's keychain group
  /// (`keychain-access-groups`) can reach that keychain; any other keeps the
  /// phrase in the login keychain.
  Future<void> initialize({bool macDataProtectionKeychain = false}) async {
    _usesMacDataProtectionKeychain = macDataProtectionKeychain;
    _prefs = await SharedPreferences.getInstance();
    _keychainMigrated = _prefs.getBool(_migratedKeychainKey) == true;
    _macPhrasesMoved = _prefs.getBool(_macPhrasesMovedKey) == true;
    await _migrateActiveSwap();
  }

  /// Moves the one swap an earlier version kept in its own slot into the
  /// list. That version knew the build's network only, so on another the
  /// swap stays in its slot, for the run that is on the build's.
  Future<void> _migrateActiveSwap() async {
    if (ActiveNetwork.current.storageScope.isNotEmpty) return;
    final json = _prefs.getString(_legacyActiveSwapKey);
    if (json == null) return;
    await saveActiveSwap(ActiveSwap.fromJson(jsonDecode(json) as Map<String, dynamic>));
    await _prefs.remove(_legacyActiveSwapKey);
  }

  /// Before a phrase is read, written or deleted: moves what an earlier
  /// version stored to where this one keeps it.
  Future<void> _ensureKeychainMigrated() async {
    switch (defaultTargetPlatform) {
      case TargetPlatform.iOS:
        await _migrateIosKeychain();
      case TargetPlatform.macOS when _usesMacDataProtectionKeychain:
        await _moveMacPhrases();
      default:
      // The phrase was always kept where it is.
    }
  }

  Future<void> _migrateIosKeychain() async {
    if (_keychainMigrated) return;
    _keychainMigrated = true;
    try {
      for (int i = 0; i < 10; i++) {
        final key = getMnemonicKey(i);
        final value = await _legacyStorage.read(key: key);
        if (value != null) {
          await _legacyStorage.delete(key: key);
          await _secureStorage.write(key: key, value: value);
        }
      }
    } catch (_) {}
    await _prefs.setBool(_migratedKeychainKey, true);
  }

  bool get _movesMacPhrases => defaultTargetPlatform == TargetPlatform.macOS && _usesMacDataProtectionKeychain;

  /// Moves the seed phrases an earlier version kept in the macOS login
  /// keychain to the data-protection keychain. An old copy is deleted only
  /// once its new copy reads back the same, and a phrase already in the
  /// data-protection keychain is never overwritten. On any error the move
  /// stops with it, and the next read tries again.
  Future<void> _moveMacPhrases() async {
    if (_macPhrasesMoved) return;
    final walletIndexes = {0, for (final account in await getAccounts()) account.walletIndex};
    for (final walletIndex in walletIndexes) {
      final key = getMnemonicKey(walletIndex);
      final old = await _legacyStorage.read(key: key);
      if (old == null) continue;
      final current = await _secureStorage.read(key: key);
      if (current == null) {
        await _secureStorage.write(key: key, value: old);
        if (await _secureStorage.read(key: key) != old) {
          await _secureStorage.delete(key: key);
          throw StateError('The seed phrase of wallet $walletIndex read back differently once moved');
        }
      } else if (current != old) {
        throw StateError('Wallet $walletIndex has a different seed phrase in each keychain; both are kept');
      }
      await _legacyStorage.delete(key: key);
    }
    _macPhrasesMoved = true;
    await _prefs.setBool(_macPhrasesMovedKey, true);
  }

  // --- Multi-Account Methods ---

  Future<List<Account>> getAccounts() async {
    final accountsJson = _prefs.getString(_accountsKey);
    if (accountsJson != null) {
      final decoded = jsonDecode(accountsJson) as List<dynamic>;
      return decoded.map((e) => Account.fromJson(e)).toList()..sort(Account.compare);
    }
    // Migration for existing single-account users
    final oldAccountId = _prefs.getString('account_id');
    if (oldAccountId != null) {
      final oldWalletName = _prefs.getString('wallet_name') ?? 'Account 1';
      const scheme = DilithiumScheme.mlDsa87;
      final account = Account(
        walletIndex: 0,
        index: 0,
        name: oldWalletName,
        accountId: oldAccountId,
        scheme: scheme,
        derivationPath: HdWalletService.pathForIndex(0, scheme),
      );
      await saveAccounts([account]);
      await setActiveAccount(RegularAccount(account));
      // Clean up old keys after migration
      await _prefs.remove('account_id');
      await _prefs.remove('wallet_name');
      return [account];
    }

    return [];
  }

  /// Stores [accounts] as the account list. Throws when it cannot be
  /// stored, and the list is then what it was before.
  Future<void> saveAccounts(List<Account> accounts) async {
    final previous = _prefs.getString(_accountsKey);
    try {
      if (!await _writeAccounts(accounts)) throw Exception('Could not save $_accountsKey');
    } catch (_) {
      await _putBack(_accountsKey, previous);
      rethrow;
    }
  }

  Future<bool> _writeAccounts(List<Account> accounts) {
    final List<Map<String, dynamic>> jsonData = accounts.map((a) => a.toJson()).toList();
    return _prefs.setString(_accountsKey, jsonEncode(jsonData));
  }

  /// Stores [account], and makes it active when it is the first one.
  ///
  /// Throws when the account cannot be stored, and the list is then what it
  /// was before. Throws [AccountNotActivatedException] when it was stored but
  /// could not be made active.
  Future<void> addAccount(Account account) async {
    final accounts = await getAccounts();
    // Check for duplicates by derivation slot or accountId before adding
    if (!accounts.any(
      (a) =>
          (a.walletIndex == account.walletIndex && a.index == account.index && a.scheme == account.scheme) ||
          a.accountId == account.accountId,
    )) {
      accounts.add(account);
      await saveAccounts(accounts);
      if (accounts.length == 1) {
        // make sure that active account is always a valid account
        try {
          await setActiveAccount(RegularAccount(account));
        } catch (e) {
          throw AccountNotActivatedException(e);
        }
      }
    } else {
      throw Exception('Account already exists');
    }
  }

  /// Stores [account] in place of the stored account with its id. Throws
  /// when it cannot be stored, and the accounts are then what they were.
  Future<void> updateAccount(Account account) async {
    final accounts = await getAccounts();
    final index = accounts.indexWhere((a) => a.accountId == account.accountId);
    if (index != -1) {
      final previous = _prefs.getString(_accountsKey);
      accounts[index] = account;
      await saveAccounts(accounts);
      try {
        await _syncActiveDisplayAccount(RegularAccount(account));
      } catch (_) {
        await _putBack(_accountsKey, previous);
        rethrow;
      }
    }
  }

  /// Keeps the serialized active-account snapshot in step when the account it
  /// holds is updated (e.g. renamed); readers would otherwise see stale data.
  Future<void> _syncActiveDisplayAccount(DisplayAccount updated) async {
    final jsonStr = _prefs.getString(_activeDisplayAccountKey);
    if (jsonStr == null) return;
    final active = DisplayAccount.fromJson(jsonDecode(jsonStr));
    if (active.account.accountId == updated.account.accountId) {
      await setActiveAccount(updated);
    }
  }

  /// Removes [account], making another active if it was. When it was its
  /// wallet's last account, as a hardware wallet's can be, the wallet's
  /// settings go too: the next wallet added takes its index. Throws when the
  /// change cannot be stored, and the accounts and settings are then what
  /// they were.
  Future<void> removeAccount(Account account) async {
    final accounts = await getAccounts();
    if (accounts.length == 1) {
      throw Exception('Cant remove last account!');
    }
    final previousActive = _prefs.getString(_activeDisplayAccountKey);
    final remaining = accounts.where((a) => a.accountId != account.accountId).toList();
    final walletIndex = account.walletIndex;
    final settingsKeys = remaining.any((a) => a.walletIndex == walletIndex)
        ? const <String>[]
        : [_pendingAccountScanKey(walletIndex), ..._walletSettingsKeys(walletIndex)];
    final previousSettings = {for (final key in settingsKeys) key: _prefs.get(key)};
    final touched = <String>[];
    try {
      // First, as in [removeWallet]: a pending account scan adds accounts.
      for (final key in settingsKeys) {
        touched.add(key);
        if (!await _prefs.remove(key)) throw Exception('Could not remove $key');
      }
      if (account.accountId == await _getActiveAccountId()) {
        await setActiveAccount(RegularAccount(_preferNonEncrypted(remaining)));
      }
      try {
        await saveAccounts(remaining);
      } catch (_) {
        await _putBack(_activeDisplayAccountKey, previousActive);
        rethrow;
      }
    } catch (_) {
      // Newest first. A refused removal stays in memory and reaches the disk
      // with the next write that is stored, so the key that refused is put
      // back before the keys removed ahead of it, whose put-backs store it.
      for (final key in touched.reversed) {
        await _putBack(key, previousSettings[key]);
      }
      rethrow;
    }
  }

  /// The settings a wallet keeps besides its accounts, mnemonic and pending
  /// account scan.
  List<String> _walletSettingsKeys(int walletIndex) => [
    _walletOriginKey(walletIndex),
    _recoveryPhraseViewedKey(walletIndex),
    backupHistoryKey(walletIndex),
    _walletNameKey(walletIndex),
  ];

  /// Picks a replacement active account, avoiding encrypted (wormhole)
  /// accounts unless they are the only option.
  Account _preferNonEncrypted(Iterable<Account> candidates) =>
      candidates.firstWhere((a) => a.accountType != AccountType.encrypted, orElse: () => candidates.first);

  /// Removes an entire wallet: drops all of its accounts and deletes its
  /// mnemonic from secure storage. The primary wallet (index 0) cannot be
  /// removed.
  ///
  /// Throws when its account scan cannot be stopped, its accounts dropped,
  /// its settings cleared or its mnemonic deleted, and the wallet is then kept
  /// whole: its accounts, mnemonic and settings, and the active account, are
  /// what they were. The mnemonic goes last, as the one step that cannot be
  /// put back.
  Future<void> removeWallet(int walletIndex) async {
    if (walletIndex == 0) {
      throw Exception('Cant remove the primary wallet!');
    }
    final accounts = await getAccounts();
    final remaining = accounts.where((a) => a.walletIndex != walletIndex).toList();
    if (remaining.length == accounts.length) {
      throw Exception('Wallet $walletIndex not found');
    }
    if (remaining.isEmpty) {
      throw Exception('Cant remove last wallet!');
    }
    final previousAccounts = _prefs.getString(_accountsKey);
    final previousActive = _prefs.getString(_activeDisplayAccountKey);
    final scanKey = _pendingAccountScanKey(walletIndex);
    final settingsKeys = _walletSettingsKeys(walletIndex);
    final previousScan = _prefs.get(scanKey);
    final previousSettings = {for (final key in settingsKeys) key: _prefs.get(key)};
    // The wallet's account scan adds accounts only while it is pending, so it
    // is stopped first, before any step that waits, and is pending again only
    // if the removal is undone.
    try {
      if (!await _prefs.remove(scanKey)) throw Exception('Could not remove $scanKey');
      final activeId = await _getActiveAccountId();
      final activeRemoved = accounts.any((a) => a.walletIndex == walletIndex && a.accountId == activeId);
      if (activeRemoved) {
        await setActiveAccount(RegularAccount(_preferNonEncrypted(remaining)));
      }
      try {
        await saveAccounts(remaining);
      } catch (_) {
        await _putBack(_activeDisplayAccountKey, previousActive);
        rethrow;
      }
      try {
        for (final key in settingsKeys) {
          if (!await _prefs.remove(key)) throw Exception('Could not remove $key');
        }
        await deleteMnemonic(walletIndex);
      } catch (_) {
        for (final MapEntry(:key, :value) in previousSettings.entries) {
          await _putBack(key, value);
        }
        await _putBack(_accountsKey, previousAccounts);
        await _putBack(_activeDisplayAccountKey, previousActive);
        rethrow;
      }
    } catch (_) {
      await _putBack(scanKey, previousScan);
      rethrow;
    }
  }

  /// Stores [account] as the active account. Throws when it cannot be
  /// stored, and the stored active account is then what it was before.
  ///
  /// The selection is the one write of [_activeDisplayAccountKey], so it is
  /// stored whole or not at all. [_activeAccountIdKey] and
  /// [_activeAccountIndexKey] are only read for preferences written before
  /// that key existed.
  Future<void> setActiveAccount(DisplayAccount account) async {
    if (account is RegularAccount) {
      final exists = (await getAccounts()).any((a) => a.accountId == account.account.accountId);
      if (!exists) throw Exception('Account index does not exist');
    }
    final previous = _prefs.getString(_activeDisplayAccountKey);
    try {
      if (!await _prefs.setString(_activeDisplayAccountKey, jsonEncode(account.toJson()))) {
        throw Exception('Could not save $_activeDisplayAccountKey');
      }
    } catch (_) {
      await _putBack(_activeDisplayAccountKey, previous);
      rethrow;
    }
  }

  /// Makes [key] hold [value] again, or nothing when it held nothing, after
  /// a write to it failed, or a later step of the same change did.
  /// SharedPreferences answers from memory, and its memory keeps a value the
  /// system did not store. Whether this write is stored is not checked, nor
  /// whether it fails as the first one did: memory holds [value] after it
  /// either way, and the failure to report is the first one's. After a
  /// failed write, what failed was never stored; after a later step failed,
  /// a put-back that is not stored leaves the earlier write on the disk.
  Future<void> _putBack(String key, Object? value) async {
    final Future<bool> Function() write = switch (value) {
      null => () => _prefs.remove(key),
      final String text => () => _prefs.setString(key, text),
      final bool flag => () => _prefs.setBool(key, flag),
      final int number => () => _prefs.setInt(key, number),
      final double number => () => _prefs.setDouble(key, number),
      final List<Object?> list => () => _prefs.setStringList(key, list.cast<String>()),
      _ => throw StateError('$key held a ${value.runtimeType}, which the preferences cannot hold.'),
    };
    try {
      await write();
    } catch (e) {
      quantusPrint('Putting back $key after a failed write failed too: $e');
    }
  }

  Future<DisplayAccount?> getActiveAccount() async {
    final stored = await _storedActiveAccount();
    if (stored != null) return stored;
    final activeAccountId = await _getActiveAccountId();
    final accounts = await getAccounts();
    final ix = accounts.indexWhere((a) => a.accountId == activeAccountId);
    return ix != -1 ? RegularAccount(accounts[ix]) : (accounts.isNotEmpty ? RegularAccount(accounts.first) : null);
  }

  Future<Account?> getActiveRegularAccount() async {
    final activeAccount = await getActiveAccount();
    if (activeAccount is RegularAccount) {
      return activeAccount.account;
    }
    return null;
  }

  /// The active account as it was stored; null when none was, or when it is
  /// a multisig the network the app is on does not have. The active account
  /// is the same on every network, and a multisig is on one chain only: on
  /// another, the account to show is found as if none had been stored, and
  /// the multisig is the active account again back on its own.
  Future<DisplayAccount?> _storedActiveAccount() async {
    final jsonStr = _prefs.getString(_activeDisplayAccountKey);
    if (jsonStr == null) return null;
    final active = DisplayAccount.fromJson(jsonDecode(jsonStr));
    if (active is! MultisigDisplayAccount) return active;
    final multisigs = await getMultisigAccounts();
    return multisigs.any((m) => m.accountId == active.account.accountId) ? active : null;
  }

  /// The id of the active account, as [getActiveAccount] reads it.
  Future<String?> _getActiveAccountId() async {
    final stored = await _storedActiveAccount();
    if (stored != null) return stored.account.accountId;

    final id = _prefs.getString(_activeAccountIdKey);
    if (id != null && id.isNotEmpty) return id;

    final legacyIndex = _getActiveAccountIndex();
    final accounts = await getAccounts();
    if (accounts.isEmpty) return null;
    final legacyAccount = accounts.firstWhere(
      (a) => a.walletIndex == 0 && a.index == legacyIndex,
      orElse: () => accounts.first,
    );

    await _setActiveAccountId(legacyAccount.accountId);
    return legacyAccount.accountId;
  }

  int _getActiveAccountIndex() {
    return _prefs.getInt(_activeAccountIndexKey) ?? 0;
  }

  /// Whether [accountId] is stored as the active account's after this.
  Future<bool> _setActiveAccountId(String accountId) async {
    if (_prefs.getString(_activeAccountIdKey) == accountId) return true;
    return _prefs.setString(_activeAccountIdKey, accountId);
  }

  /// The wallet's first transparent account.
  Future<Account?> getPrimaryAccount() async {
    final accounts = await getAccounts();
    return accounts.where((a) => a.walletIndex == 0 && a.accountType != AccountType.encrypted).firstOrNull;
  }

  /// Returns the lowest non-negative derivation index not currently used by a
  /// (non-encrypted) account of [scheme] in [walletIndex]; a null [scheme]
  /// considers every non-encrypted account. Filling the lowest gap first keeps
  /// a wallet's accounts contiguous and deterministic: removing then re-adding
  /// accounts always reproduces the same indices (and therefore the same
  /// addresses) in the same order.
  Future<int> getNextFreeAccountIndex(int walletIndex, {DilithiumScheme? scheme}) async {
    final accounts = await getAccounts();
    final used = accounts
        .where(
          (a) =>
              a.walletIndex == walletIndex &&
              a.index >= 0 &&
              a.accountType != AccountType.encrypted &&
              (scheme == null || a.scheme == scheme),
        )
        .map((a) => a.index)
        .toSet();
    var index = 0;
    while (used.contains(index)) {
      index++;
    }
    return index;
  }

  // --- Multisig Accounts ---

  Future<List<MultisigAccount>> getMultisigAccounts() async {
    final jsonStr = _prefs.getString(_multisigAccountsKey);
    if (jsonStr == null) return [];
    final decoded = jsonDecode(jsonStr) as List<dynamic>;
    return decoded.map((e) => MultisigAccount.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// Stores [accounts] as the multisig list. Throws when it cannot be
  /// stored, and the list is then what it was before.
  Future<void> _saveMultisigAccounts(List<MultisigAccount> accounts) async {
    final previous = _prefs.getString(_multisigAccountsKey);
    final jsonData = accounts.map((a) => a.toJson()).toList();
    try {
      if (!await _prefs.setString(_multisigAccountsKey, jsonEncode(jsonData))) {
        throw Exception('Could not save $_multisigAccountsKey');
      }
    } catch (_) {
      await _putBack(_multisigAccountsKey, previous);
      rethrow;
    }
  }

  /// Stores [account]. Throws when it cannot be stored, and the multisigs
  /// are then what they were.
  Future<void> addMultisigAccount(MultisigAccount account) async {
    final accounts = await getMultisigAccounts();
    if (accounts.any((a) => a.accountId == account.accountId)) {
      throw Exception('Multisig already added');
    }
    accounts.add(account);
    await _saveMultisigAccounts(accounts);
  }

  /// Stores [account] in place of the stored multisig with its id. Throws
  /// when it cannot be stored, and the multisigs are then what they were.
  Future<void> updateMultisigAccount(MultisigAccount account) async {
    final accounts = await getMultisigAccounts();
    final index = accounts.indexWhere((a) => a.accountId == account.accountId);
    if (index != -1) {
      final previous = _prefs.getString(_multisigAccountsKey);
      accounts[index] = account;
      await _saveMultisigAccounts(accounts);
      try {
        await _syncActiveDisplayAccount(MultisigDisplayAccount(account));
      } catch (_) {
        await _putBack(_multisigAccountsKey, previous);
        rethrow;
      }
    }
  }

  /// Removes the multisig [accountId], making another account active if it
  /// was. Throws when the change cannot be stored, and the multisigs and the
  /// active account are then what they were.
  Future<void> removeMultisigAccount(String accountId) async {
    final accounts = await getMultisigAccounts();
    final filtered = accounts.where((a) => a.accountId != accountId).toList();
    if (filtered.length == accounts.length) {
      throw Exception('Multisig not found');
    }
    final previousActive = _prefs.getString(_activeDisplayAccountKey);
    final active = await getActiveAccount();
    if (active is MultisigDisplayAccount && active.account.accountId == accountId) {
      final regulars = await getAccounts();
      if (regulars.isNotEmpty) {
        await setActiveAccount(RegularAccount(regulars.first));
      }
    }
    try {
      await _saveMultisigAccounts(filtered);
    } catch (_) {
      await _putBack(_activeDisplayAccountKey, previousActive);
      rethrow;
    }
  }

  // --- Address Book Methods ---

  Future<Map<String, String>> getAddressBook() async {
    final jsonStr = _prefs.getString(_addressBookKey);
    if (jsonStr == null) return {};
    try {
      final decoded = jsonDecode(jsonStr) as Map<String, dynamic>;
      return decoded.map((key, value) => MapEntry(key, value as String));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveAddressBook(Map<String, String> addressBook) async {
    await _prefs.setString(_addressBookKey, jsonEncode(addressBook));
  }

  Future<void> setAddressName(String address, String name) async {
    final addressBook = await getAddressBook();
    addressBook[address] = name;
    await saveAddressBook(addressBook);
  }

  Future<String?> getAddressName(String address) async {
    final addressBook = await getAddressBook();
    return addressBook[address];
  }

  Future<void> removeAddressName(String address) async {
    final addressBook = await getAddressBook();
    addressBook.remove(address);
    await saveAddressBook(addressBook);
  }

  // --- End Multi-Account Methods ---

  Future<bool> getHasWallet() async {
    final accounts = await getAccounts();
    return accounts.isNotEmpty;
  }

  Future<bool> isWalletLoggedOut() async {
    final accounts = await getAccounts();
    return accounts.isEmpty;
  }

  String getMnemonicKey(int walletIndex) => walletIndex == 0 ? 'mnemonic' : 'mnemonic_$walletIndex';

  /// Seals every seed phrase stored from now on with [seal], and opens
  /// with it every one read; null stores them as they are. Set at start,
  /// before any phrase is read or written.
  void usePhraseSeal(RecoveryPhraseSeal? seal) => _phraseSeal = seal;

  RecoveryPhraseSeal? _phraseSeal;

  /// Hardware-backed Rust sealed key store (used by mobile-app). When set,
  /// recovery phrases live in the OS keystore behind user presence instead of
  /// `FlutterSecureStorage`, and [getMnemonic] refuses to hand phrases to Dart.
  void useSealedKeyStore(SealedWalletKeyStore? store) => _sealedKeyStore = store;

  SealedWalletKeyStore? get sealedKeyStore => _sealedKeyStore;

  SealedWalletKeyStore? _sealedKeyStore;

  /// Whether wallet [walletIndex] has a stored recovery phrase (sealed or
  /// unsealed). Never prompts when [sealedKeyStore] is installed.
  Future<bool> hasMnemonic(int walletIndex) async {
    final sealed = _sealedKeyStore;
    if (sealed != null) return sealed.hasPhrase(walletIndex);
    return (await getMnemonic(walletIndex)) != null;
  }

  /// Legacy `FlutterSecureStorage` accessors used only during one-time
  /// migration into [sealedKeyStore] (and cleanup afterwards).
  Future<bool> hasLegacySecureStorageMnemonic(int walletIndex) async {
    await _ensureKeychainMigrated();
    return (await _secureStorage.read(key: getMnemonicKey(walletIndex))) != null;
  }

  Future<String?> readLegacySecureStorageMnemonic(int walletIndex) async {
    await _ensureKeychainMigrated();
    return _secureStorage.read(key: getMnemonicKey(walletIndex));
  }

  Future<void> deleteLegacySecureStorageMnemonic(int walletIndex) async {
    await _ensureKeychainMigrated();
    await _secureStorage.delete(key: getMnemonicKey(walletIndex));
  }

  /// Where [resealPhrases] stores every phrase sealed again, in one write,
  /// until each is in place: key → sealed phrase, as JSON.
  static const _resealedPhrasesKey = 'mnemonic_reseal';

  /// Before a phrase is read, written or deleted: puts in place the phrases
  /// a change of seal stored and did not finish putting there, as when the
  /// app was stopped. Fails with the storage's error, the change kept to
  /// finish. Only a seal changes, so with none in use there is nothing to
  /// look for.
  Future<void> _finishResealing() async {
    if (_phraseSeal == null) return;
    final pending = await _secureStorage.read(key: _resealedPhrasesKey);
    if (pending == null) return;
    final resealed = (jsonDecode(pending) as Map<String, dynamic>).cast<String, String>();
    for (final MapEntry(:key, :value) in resealed.entries) {
      await _secureStorage.write(key: key, value: value);
    }
    await _secureStorage.delete(key: _resealedPhrasesKey);
  }

  // Mnemonic Settings - Using sealed store (mobile) or secure storage (desktop)
  Future<void> setMnemonic(String mnemonic, int walletIndex) async {
    final sealed = _sealedKeyStore;
    if (sealed != null) {
      await sealed.sealPhrase(walletIndex, mnemonic);
      return;
    }
    await _ensureKeychainMigrated();
    await _finishResealing();
    final seal = _phraseSeal;
    await _secureStorage.write(
      key: getMnemonicKey(walletIndex),
      value: seal == null ? mnemonic : await seal.seal(mnemonic),
    );
  }

  /// The phrase of [walletIndex], null when none is stored. A phrase that is
  /// stored and cannot be opened throws the seal's error.
  Future<String?> getMnemonic(int walletIndex) async {
    if (_sealedKeyStore != null) {
      throw StateError('Recovery phrases are sealed in Rust; use sealedKeyStore instead of getMnemonic($walletIndex).');
    }
    await _ensureKeychainMigrated();
    await _finishResealing();
    final stored = await _secureStorage.read(key: getMnemonicKey(walletIndex));
    final seal = _phraseSeal;
    if (stored == null || seal == null) return stored;
    return seal.open(stored);
  }

  /// Writes every stored seed phrase again, opened with the seal in use
  /// and sealed by [sealAgain], as changing the wallet password does. Every
  /// phrase stored counts, one left with no account included: one left
  /// under the old seal could not be read when its wallet index is used
  /// again.
  ///
  /// Each is opened and sealed again, then all are stored in one write: if
  /// anything up to that write fails, nothing has changed, and its error
  /// goes on. Once it is stored the change holds, whatever stops the app
  /// after: each phrase is then put in its place, and what is not finished
  /// here is finished before the next phrase is read, written or deleted.
  /// So no phrase is ever left to open with the old seal and another with
  /// the new. A failure to put them in place is logged, not thrown: the
  /// change is made. Fails with no seal in use.
  Future<void> resealPhrases(Future<String> Function(String phrase) sealAgain) async {
    final seal = _phraseSeal;
    if (seal == null) throw StateError('No seed phrase seal is in use.');
    await _ensureKeychainMigrated();
    await _finishResealing();
    final stored = await _secureStorage.readAll();
    final keys = stored.keys.where(_isMnemonicKey).toList()..sort();
    final resealed = {for (final key in keys) key: await sealAgain(await seal.open(stored[key]!))};

    await _secureStorage.write(key: _resealedPhrasesKey, value: jsonEncode(resealed));
    try {
      await _finishResealing();
    } catch (e) {
      quantusPrint('The seed phrases sealed again are not all in place yet; the next phrase read finishes it: $e');
    }
  }

  /// Whether [key] is where a wallet's seed phrase is kept
  /// ([getMnemonicKey]).
  static bool _isMnemonicKey(String key) => key == 'mnemonic' || RegExp(r'^mnemonic_\d+$').hasMatch(key);

  Future<void> deleteMnemonic(int walletIndex) async {
    final sealed = _sealedKeyStore;
    if (sealed != null) {
      await sealed.deletePhrase(walletIndex);
      try {
        await _secureStorage.delete(key: getMnemonicKey(walletIndex));
      } catch (e) {
        quantusPrint('Best-effort legacy mnemonic cleanup failed for wallet $walletIndex: $e');
      }
      return;
    }
    await _ensureKeychainMigrated();
    await _finishResealing();
    await _secureStorage.delete(key: getMnemonicKey(walletIndex));
    // A wallet already off the account list was not moved.
    if (_movesMacPhrases) await _legacyStorage.delete(key: getMnemonicKey(walletIndex));
  }

  // Reversible Transaction Settings
  Future<void> setReversibleEnabled(bool enabled) async {
    await _prefs.setBool('reversible_enabled', enabled);
  }

  bool isReversibleEnabled() {
    return _prefs.getBool('reversible_enabled') ?? false;
  }

  Future<void> setReversibleTimeSeconds(int seconds) async {
    await _prefs.setInt('reversible_time_seconds', seconds);
  }

  Future<int?> getReversibleTimeSeconds() async {
    return _prefs.getInt('reversible_time_seconds');
  }

  // Balance Hidden Settings
  Future<void> setBalanceHidden(bool hidden) async {
    await _prefs.setBool(_balanceHiddenKey, hidden);
  }

  bool isBalanceHidden() {
    return _prefs.getBool(_balanceHiddenKey) ?? false;
  }

  // Currency Flip Settings (whether fiat is shown as the primary display)
  Future<void> setCurrencyFlipped(bool flipped) async {
    await _prefs.setBool(_currencyFlippedKey, flipped);
  }

  bool isCurrencyFlipped() {
    return _prefs.getBool(_currencyFlippedKey) ?? false;
  }

  // Selected Fiat Currency Settings
  Future<void> setSelectedFiatCurrency(String currencyCode) async {
    await _prefs.setString(_selectedFiatCurrencyKey, currencyCode);
  }

  Future<void> clearSelectedFiatCurrency() async {
    await _prefs.remove(_selectedFiatCurrencyKey);
  }

  /// Returns the persisted fiat currency code (e.g. "USD"), or null when no
  /// preference has been saved yet (caller should fall back to the default).
  String? getSelectedFiatCurrency() {
    return _prefs.getString(_selectedFiatCurrencyKey);
  }

  // Selected App Locale Settings
  Future<void> setSelectedAppLocale(String languageCode) async {
    await _prefs.setString(_selectedAppLocaleKey, languageCode);
  }

  Future<void> clearSelectedAppLocale() async {
    await _prefs.remove(_selectedAppLocaleKey);
  }

  /// Returns the persisted language code (e.g. "en", "id"), or null when no
  /// preference has been saved yet (caller should fall back to English).
  String? getSelectedAppLocale() {
    return _prefs.getString(_selectedAppLocaleKey);
  }

  // Active swaps: the swaps the app follows until the user puts each away

  /// The followed swaps, in order of starting.
  List<ActiveSwap> getActiveSwaps() {
    final json = _prefs.getString(_activeSwapsKey);
    if (json == null) return [];
    return [for (final item in jsonDecode(json) as List<dynamic>) ActiveSwap.fromJson(item as Map<String, dynamic>)];
  }

  /// Keeps [swap]: in place of the followed swap with its id, else after the others.
  Future<void> saveActiveSwap(ActiveSwap swap) {
    final swaps = getActiveSwaps();
    final at = swaps.indexWhere((s) => s.id == swap.id);
    if (at < 0) {
      swaps.add(swap);
    } else {
      swaps[at] = swap;
    }
    return _writeActiveSwaps(swaps);
  }

  Future<void> removeActiveSwap(String id) => _writeActiveSwaps(getActiveSwaps().where((s) => s.id != id).toList());

  Future<void> clearActiveSwaps() => _prefs.remove(_activeSwapsKey);

  Future<void> _writeActiveSwaps(List<ActiveSwap> swaps) =>
      _prefs.setString(_activeSwapsKey, jsonEncode([for (final s in swaps) s.toJson()]));

  // --- Primitive Accessors for General Use ---

  /// Get a boolean value from SharedPreferences
  bool? getBool(String key) {
    return _prefs.getBool(key);
  }

  /// Set a boolean value in SharedPreferences
  Future<void> setBool(String key, bool value) async {
    await _prefs.setBool(key, value);
  }

  /// Get a string value from SharedPreferences
  String? getString(String key) {
    return _prefs.getString(key);
  }

  /// What [key] holds, of whatever type: [getString] and its like throw on
  /// a value that is not of theirs, which a damaged preferences file can
  /// hold.
  Object? getValue(String key) => _prefs.get(key);

  /// Stores [value] under [key]. Throws when the system refuses to store
  /// it, or fails to, and [key] then holds what it held before.
  Future<void> setString(String key, String value) async {
    // Whatever is there, text or not: a value of another type is replaced.
    final previous = _prefs.get(key);
    try {
      if (!await _prefs.setString(key, value)) throw Exception('Could not save $key');
    } catch (_) {
      await _putBack(key, previous);
      rethrow;
    }
  }

  // Test-only helper to reset initialization between tests
  void resetForTest() {
    assert(() {
      // _initialized = false;
      return true;
    }());
  }

  /// Clears all settings and every seed phrase. The seal forgets its key
  /// first: if it cannot, nothing is cleared, and its error is thrown.
  Future<void> clearAll() async {
    await _phraseSeal?.forget();
    final sealed = _sealedKeyStore;
    if (sealed != null) {
      final indices = <int>{for (var i = 0; i < 10; i++) i, for (final a in await getAccounts()) a.walletIndex};
      await sealed.deleteAll(indices);
    }
    await _prefs.clear();
    await _secureStorage.deleteAll();
    // What an earlier version kept in the login keychain, if never moved.
    if (_movesMacPhrases) await _legacyStorage.deleteAll();
  }

  bool referralCheckCompleted() {
    return _prefs.getBool(hasCheckedReferralKey) ?? false;
  }

  void setReferralCheckCompleted() {
    _prefs.setBool(hasCheckedReferralKey, true);
  }

  bool isMainnetMigrationDone() {
    return _prefs.getBool(mainnetMigrationDoneKey) ?? false;
  }

  Future<void> setMainnetMigrationDone() async {
    if (!await _prefs.setBool(mainnetMigrationDoneKey, true)) {
      throw Exception('Could not save $mainnetMigrationDoneKey');
    }
  }

  void clearReferralCheckCompletedFlag() {
    _prefs.remove(hasCheckedReferralKey);
  }

  String? getReferralCode() {
    return _prefs.getString(referralCodeKey);
  }

  void setReferralCode(String code) {
    _prefs.setString(referralCodeKey, code);
  }

  bool hasWatchedQuestsPromo() {
    return _prefs.getBool(hasWatchedQuestsPromoKey) ?? false;
  }

  void setQuestsPromoWatched() {
    _prefs.setBool(hasWatchedQuestsPromoKey, true);
  }

  void clearQuestsPromoWatchedFlag() {
    _prefs.remove(hasWatchedQuestsPromoKey);
  }

  String _recoveryPhraseViewedKey(int walletIndex) => 'recovery_phrase_viewed_$walletIndex';

  static String backupHistoryKey(int walletIndex) => 'backup_history_v1_$walletIndex';

  bool recoveryPhraseViewed(int walletIndex) {
    return _prefs.getBool(_recoveryPhraseViewedKey(walletIndex)) ?? false;
  }

  void setRecoveryPhraseViewed(int walletIndex) {
    _prefs.setBool(_recoveryPhraseViewedKey(walletIndex), true);
  }

  String _walletOriginKey(int walletIndex) => 'wallet_origin_$walletIndex';

  String _pendingAccountScanKey(int walletIndex) => 'pending_account_scan_$walletIndex';

  /// Root account of an imported wallet whose account scan has not finished
  /// yet, or null. The root identifies the scan: a wallet imported later at the
  /// same index from another seed has a different one.
  String? pendingAccountScan(int walletIndex) => _prefs.getString(_pendingAccountScanKey(walletIndex));

  Future<void> setPendingAccountScan(int walletIndex, String? rootAccountId) async {
    final key = _pendingAccountScanKey(walletIndex);
    if (rootAccountId != null) {
      await _prefs.setString(key, rootAccountId);
    } else {
      await _prefs.remove(key);
    }
  }

  WalletOrigin? getWalletOrigin(int walletIndex) {
    final value = _prefs.getString(_walletOriginKey(walletIndex));
    return value == null ? null : WalletOrigin.values.asNameMap()[value];
  }

  void setWalletOrigin(int walletIndex, WalletOrigin origin) {
    _prefs.setString(_walletOriginKey(walletIndex), origin.name);
  }

  // Note: the bare legacy key 'wallet_name' (no index suffix) is a pre-v5
  // account name consumed by the migration in [getAccounts]; index 0 must stay
  // suffixed so the two never collide.
  String _walletNameKey(int walletIndex) => 'wallet_name_$walletIndex';

  String? getWalletName(int walletIndex) => _prefs.getString(_walletNameKey(walletIndex));

  Future<void> setWalletName(int walletIndex, String? name) async {
    if (name == null || name.isEmpty) {
      await _prefs.remove(_walletNameKey(walletIndex));
    } else {
      await _prefs.setString(_walletNameKey(walletIndex), name);
    }
  }

  bool existingUserSeenPromoVideo() {
    return _prefs.getBool(existingUserSeenPromoVideoKey) ?? false;
  }

  void setExistingUserSeenPromoVideo() {
    _prefs.setBool(existingUserSeenPromoVideoKey, true);
  }

  void clearExistingUserSeenPromoVideoFlag() {
    _prefs.remove(existingUserSeenPromoVideoKey);
  }
}
