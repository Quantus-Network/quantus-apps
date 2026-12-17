import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

import '../fixtures/active_swap_fixture.dart';

/// Preferences that refuse to store chosen keys, the way the Linux and
/// Windows backends answer a write the disk rejects: `false`, no error. As
/// they do, it keeps a refused value in memory, and the next write that is
/// stored puts everything in memory on the disk.
class _RejectingStore extends InMemorySharedPreferencesStore {
  _RejectingStore() : super.empty();

  /// The keys whose writes are refused, as the app names them.
  final rejected = <String>{};

  /// The keys whose writes fail outright, as a backend that throws does.
  final failing = <String>{};

  bool _isFailing(String key) => failing.contains(key.replaceFirst('flutter.', ''));

  /// How many more writes are stored before the disk refuses every write;
  /// null when it has no such outage.
  int? storesBeforeOutage;

  /// What is in memory and not yet on the disk: a value with its type, or
  /// null for a key that was removed.
  final _unstored = <String, (String, Object)?>{};

  /// The app quits and the next one starts with a disk that stores again:
  /// what was only in memory is gone.
  void restart() {
    _unstored.clear();
    rejected.clear();
    failing.clear();
    storesBeforeOutage = null;
  }

  bool _isRejected(String key) {
    if (storesBeforeOutage case final left?) {
      if (left == 0) return true;
      storesBeforeOutage = left - 1;
    }
    return rejected.contains(key.replaceFirst('flutter.', ''));
  }

  Future<bool> _store() async {
    for (final MapEntry(:key, :value) in _unstored.entries) {
      if (value == null) {
        await super.remove(key);
      } else {
        await super.setValue(value.$1, key, value.$2);
      }
    }
    _unstored.clear();
    return true;
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (_isFailing(key)) throw StateError('the disk is gone');
    _unstored[key] = (valueType, value);
    return _isRejected(key) ? false : _store();
  }

  @override
  Future<bool> remove(String key) async {
    if (_isFailing(key)) throw StateError('the disk is gone');
    _unstored[key] = null;
    return _isRejected(key) ? false : _store();
  }
}

/// Secure storage whose deletes fail, as a keychain that refuses one does.
class _UndeletableSecureStorage extends TestFlutterSecureStoragePlatform {
  _UndeletableSecureStorage(super.data);

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async =>
      throw PlatformException(code: 'delete-failed', message: 'The keychain refused the delete');
}

/// The two macOS keychains as the plugin reaches them, told apart by the
/// option each call carries: the data-protection keychain, which every build
/// the team signs reads, and the old login keychain, which only a build with
/// the same signature reads.
class _MacKeychains extends FlutterSecureStoragePlatform {
  final dataProtection = <String, String>{};
  final login = <String, String>{};

  /// The options of the last write to the data-protection keychain.
  Map<String, String>? lastWriteOptions;

  /// The options of the last write to the login keychain.
  Map<String, String>? lastLoginWriteOptions;

  /// The reads of the login keychain, by key.
  final loginReads = <String>[];

  /// Thrown by the next write to the data-protection keychain.
  Object? nextDataProtectionWriteError;

  /// Thrown by the next delete from the login keychain.
  Object? nextLoginDeleteError;

  /// Returned by the next read of the data-protection keychain, in place of
  /// what it holds, as a copy that came back damaged.
  String? nextDataProtectionReadInstead;

  bool _isDataProtection(Map<String, String> options) {
    final uses = options['usesDataProtectionKeychain'];
    if (uses == null) throw StateError('A call without a macOS keychain option: $options');
    return uses == 'true';
  }

  Map<String, String> _keychain(Map<String, String> options) => _isDataProtection(options) ? dataProtection : login;

  @override
  Future<bool> containsKey({required String key, required Map<String, String> options}) async =>
      _keychain(options).containsKey(key);

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    if (!_isDataProtection(options)) {
      final error = nextLoginDeleteError;
      nextLoginDeleteError = null;
      if (error != null) throw error;
    }
    _keychain(options).remove(key);
  }

  @override
  Future<void> deleteAll({required Map<String, String> options}) async => _keychain(options).clear();

  @override
  Future<String?> read({required String key, required Map<String, String> options}) async {
    if (_isDataProtection(options)) {
      final instead = nextDataProtectionReadInstead;
      if (instead != null && dataProtection.containsKey(key)) {
        nextDataProtectionReadInstead = null;
        return instead;
      }
    } else {
      loginReads.add(key);
    }
    return _keychain(options)[key];
  }

  @override
  Future<Map<String, String>> readAll({required Map<String, String> options}) async => Map.of(_keychain(options));

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    if (_isDataProtection(options)) {
      final error = nextDataProtectionWriteError;
      nextDataProtectionWriteError = null;
      if (error != null) throw error;
      lastWriteOptions = options;
    } else {
      lastLoginWriteOptions = options;
    }
    _keychain(options)[key] = value;
  }
}

/// Secure storage whose writes fail where [failsOn] says, as a keyring that
/// refuses one does.
class _FailingWrites extends TestFlutterSecureStoragePlatform {
  _FailingWrites(super.data);

  /// Which writes fail, with what.
  Object? Function(String key, String value) failsOn = (_, _) => null;

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    if (failsOn(key, value) case final failure?) throw failure;
    return super.write(key: key, value: value, options: options);
  }
}

/// What [_StoppingStorage] throws once its writes run out: the app was
/// stopped there.
class _Stopped implements Exception {
  const _Stopped();
}

/// Secure storage that takes [writesLeft] writes or deletes, then refuses
/// every one after, as if the app were stopped there.
class _StoppingStorage extends TestFlutterSecureStoragePlatform {
  _StoppingStorage(super.data, {required this.writesLeft});

  int writesLeft;

  void _spend() {
    if (writesLeft == 0) throw const _Stopped();
    writesLeft--;
  }

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) async {
    _spend();
    return super.write(key: key, value: value, options: options);
  }

  @override
  Future<void> delete({required String key, required Map<String, String> options}) async {
    _spend();
    return super.delete(key: key, options: options);
  }
}

/// Secure storage that records each call, with the options it carried.
class _RecordingSecureStorage extends TestFlutterSecureStoragePlatform {
  _RecordingSecureStorage(super.data);

  final calls = <(String, String, Map<String, String>)>[];

  @override
  Future<void> delete({required String key, required Map<String, String> options}) {
    calls.add(('delete', key, options));
    return super.delete(key: key, options: options);
  }

  @override
  Future<String?> read({required String key, required Map<String, String> options}) {
    calls.add(('read', key, options));
    return super.read(key: key, options: options);
  }

  @override
  Future<void> write({required String key, required String value, required Map<String, String> options}) {
    calls.add(('write', key, options));
    return super.write(key: key, value: value, options: options);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SettingsService Account Management Tests', () {
    late SettingsService settingsService;

    // Accounts for testing
    final account1 = Account(
      walletIndex: 0,
      index: 0,
      name: 'Account 1',
      accountId: 'id_1',
      scheme: DilithiumSchemeExtension.current,
      derivationPath: HdWalletService.pathForIndex(0, DilithiumSchemeExtension.current),
    );
    final account2 = Account(
      walletIndex: 0,
      index: 1,
      name: 'Account 2',
      accountId: 'id_2',
      scheme: DilithiumSchemeExtension.current,
      derivationPath: HdWalletService.pathForIndex(1, DilithiumSchemeExtension.current),
    );
    const account3 = Account(walletIndex: 0, index: 2, name: 'Account 3', accountId: 'id_3');

    setUp(() async {
      // Reset mock storage BEFORE any SharedPreferences.getInstance() calls
      SharedPreferences.setMockInitialValues({});

      // Reset service initialization between tests so initialize() rebinds prefs
      SettingsService().resetForTest();

      // Fresh service instance for each test
      settingsService = SettingsService();
      await settingsService.initialize();
    });

    test('Migration: should migrate from old single-account format', () async {
      // Arrange: Set up old format keys directly in SharedPreferences
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('account_id', 'old_id');
      await prefs.setString('wallet_name', 'Old Wallet');

      // Reset service so it re-binds to prefs and performs migration
      SettingsService().resetForTest();
      final migrationService = SettingsService();
      await migrationService.initialize();

      // Act
      final accounts = await migrationService.getAccounts();
      final activeAccount = await migrationService.getActiveRegularAccount();

      // Assert
      expect(accounts.length, 1);
      expect(accounts.first.accountId, 'old_id');
      expect(accounts.first.name, 'Old Wallet');
      expect(accounts.first.index, 0);
      expect(activeAccount, isNotNull);
      expect(activeAccount!.accountId, 'old_id');

      // Verify old keys are removed
      final verificationPrefs = await SharedPreferences.getInstance();
      expect(verificationPrefs.getString('account_id'), isNull);
      expect(verificationPrefs.getString('wallet_name'), isNull);
    });

    test('getAccounts should return empty list if no wallet exists', () async {
      // Arrange (no keys set)
      await settingsService.initialize();
      // Act
      final accounts = await settingsService.getAccounts();
      // Assert
      expect(accounts, isEmpty);
    });

    test('addAccount should add a new account', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.addAccount(account1);

      // Act
      final accounts = await settingsService.getAccounts();

      // Assert
      expect(accounts.length, 1);
      expect(accounts.first.accountId, account1.accountId);
    });

    test('addAccount should throw if account index already exists', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.addAccount(account1);

      // Act & Assert
      expect(
        () async => await settingsService.addAccount(account1.copyWith(accountId: 'new_id')),
        throwsA(isA<Exception>().having((e) => e.toString(), 'message', contains('Account already exists'))),
      );
    });

    test('updateAccount should modify an existing account', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.addAccount(account1);

      // Act
      final updatedAccount = account1.copyWith(name: 'Updated Name');
      await settingsService.updateAccount(updatedAccount);
      final accounts = await settingsService.getAccounts();

      // Assert
      expect(accounts.first.name, 'Updated Name');
    });

    test('updateAccount refreshes the active account snapshot after a rename', () async {
      await settingsService.saveAccounts([account1, account2]);
      await settingsService.setActiveAccount(RegularAccount(account1));

      await settingsService.updateAccount(account1.copyWith(name: 'Renamed account'));

      final active = (await settingsService.getActiveAccount())!;
      expect(active.account.name, 'Renamed account');
    });

    test('updateAccount keeps the active snapshot when another account is renamed', () async {
      await settingsService.saveAccounts([account1, account2]);
      await settingsService.setActiveAccount(RegularAccount(account1));

      await settingsService.updateAccount(account2.copyWith(name: 'Renamed account'));

      final active = (await settingsService.getActiveAccount())!;
      expect(active.account.name, account1.name);
    });

    test('updateMultisigAccount refreshes the active account snapshot after a rename', () async {
      final msig = MultisigAccount(
        name: 'Msig',
        accountId: 'msig_1',
        signers: [account1.accountId],
        threshold: 1,
        nonce: BigInt.zero,
        myMemberAccountId: account1.accountId,
      );
      await settingsService.addMultisigAccount(msig);
      await settingsService.setActiveAccount(MultisigDisplayAccount(msig));

      await settingsService.updateMultisigAccount(msig.copyWith(name: 'Renamed account'));

      final active = (await settingsService.getActiveAccount())!;
      expect(active, isA<MultisigDisplayAccount>());
      expect(active.account.name, 'Renamed account');
    });

    test('setActiveAccount and getActiveAccount should work correctly', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.saveAccounts([account1, account2]);

      // Act
      await settingsService.setActiveAccount(RegularAccount(account2));
      final activeAccount = (await settingsService.getActiveAccount())!;

      // Assert
      expect(activeAccount.account.accountId, account2.accountId);
    });

    test('setActiveAccount should throw for a non-existent account', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.saveAccounts([account1]);

      // Act & Assert
      expect(
        () async => await settingsService.setActiveAccount(RegularAccount(account2)),
        throwsA(isA<Exception>().having((e) => e.toString(), 'message', contains('Account index does not exist'))),
      );
    });

    test('removeAccount should remove an account', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.saveAccounts([account1, account2]);

      // Act
      await settingsService.removeAccount(account2);
      final accounts = await settingsService.getAccounts();

      // Assert
      expect(accounts.length, 1);
      expect(accounts.first.accountId, account1.accountId);
    });

    test('removeAccount should throw if it is the last account', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.saveAccounts([account1]);

      // Act & Assert
      expect(
        () async => await settingsService.removeAccount(account1),
        throwsA(isA<Exception>().having((e) => e.toString(), 'message', contains('Cant remove last account'))),
      );
    });

    test('removeAccount should change active account if active is removed', () async {
      // Arrange
      await settingsService.initialize();
      await settingsService.saveAccounts([account1, account2, account3]);
      await settingsService.setActiveAccount(RegularAccount(account2));

      // Act
      await settingsService.removeAccount(account2);
      final activeAccount = (await settingsService.getActiveAccount())!;

      // Assert
      // It should fall back to the first account in the remaining list
      expect(activeAccount.account.accountId, account1.accountId);
    });

    group('preferences where active_account_id names another account than the active snapshot', () {
      setUp(() async {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('active_display_account', jsonEncode(RegularAccount(account2).toJson()));
        await prefs.setString('active_account_id', account1.accountId);
      });

      test('removeAccount replaces the account the snapshot holds', () async {
        await settingsService.saveAccounts([account1, account2]);

        await settingsService.removeAccount(account2);

        expect((await settingsService.getActiveAccount())!.account.accountId, account1.accountId);
      });

      test('removeWallet replaces the account the snapshot holds', () async {
        FlutterSecureStorage.setMockInitialValues({});
        final inWallet1 = account2.copyWith(walletIndex: 1);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('active_display_account', jsonEncode(RegularAccount(inWallet1).toJson()));
        await settingsService.saveAccounts([account1, inWallet1]);

        await settingsService.removeWallet(1);

        expect((await settingsService.getActiveAccount())!.account.accountId, account1.accountId);
      });
    });

    test('preferences with only active_account_id still select that account, and removing it picks another', () async {
      await settingsService.saveAccounts([account1, account2]);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('active_account_id', account2.accountId);

      expect((await settingsService.getActiveAccount())!.account.accountId, account2.accountId);

      await settingsService.removeAccount(account2);

      expect((await settingsService.getActiveAccount())!.account.accountId, account1.accountId);
    });

    test('removing a regular account while a multisig is active keeps the multisig active', () async {
      await settingsService.saveAccounts([account1, account2]);
      await settingsService.setActiveAccount(RegularAccount(account2));
      final msig = MultisigAccount(
        name: 'Msig',
        accountId: 'msig_1',
        signers: [account1.accountId],
        threshold: 1,
        nonce: BigInt.zero,
        myMemberAccountId: account1.accountId,
      );
      await settingsService.addMultisigAccount(msig);
      await settingsService.setActiveAccount(MultisigDisplayAccount(msig));

      await settingsService.removeAccount(account2);

      expect((await settingsService.getActiveAccount())!.account.accountId, msig.accountId);
    });

    test('getNextFreeAccountIndex returns 0 for an empty wallet', () async {
      await settingsService.initialize();
      expect(await settingsService.getNextFreeAccountIndex(0), 0);
    });

    test('getNextFreeAccountIndex returns max+1 when indices are contiguous', () async {
      await settingsService.initialize();
      await settingsService.saveAccounts([account1, account2, account3]); // 0, 1, 2
      expect(await settingsService.getNextFreeAccountIndex(0), 3);
    });

    test('getNextFreeAccountIndex fills the lowest gap first', () async {
      await settingsService.initialize();
      await settingsService.saveAccounts([account1, account3]); // indices 0 and 2
      expect(await settingsService.getNextFreeAccountIndex(0), 1);
    });

    test('getNextFreeAccountIndex is computed per-wallet', () async {
      await settingsService.initialize();
      await settingsService.saveAccounts([
        const Account(walletIndex: 0, index: 0, name: 'A', accountId: 'w0_0'),
        const Account(walletIndex: 1, index: 0, name: 'B', accountId: 'w1_0'),
        const Account(walletIndex: 1, index: 1, name: 'C', accountId: 'w1_1'),
      ]);
      expect(await settingsService.getNextFreeAccountIndex(0), 1);
      expect(await settingsService.getNextFreeAccountIndex(1), 2);
    });

    test('re-adding accounts reproduces the same indices in order (keep index 0 and 6)', () async {
      await settingsService.initialize();

      // Wallet with accounts at indices 0..6 (Account 1..7).
      final full = [
        for (var i = 0; i < 7; i++) Account(walletIndex: 0, index: i, name: 'Account ${i + 1}', accountId: 'id_$i'),
      ];
      await settingsService.saveAccounts(full);

      // Keep only index 0 (first) and index 6 (Account 7, which holds balance).
      await settingsService.saveAccounts([full[0], full[6]]);

      // New accounts fill 1,2,3,4,5 (skipping the used 6), then 7.
      for (final expectedIndex in [1, 2, 3, 4, 5, 7]) {
        final next = await settingsService.getNextFreeAccountIndex(0);
        expect(next, expectedIndex);
        await settingsService.addAccount(
          Account(walletIndex: 0, index: next, name: 'Account ${next + 1}', accountId: 'new_id_$next'),
        );
      }
    });

    test('re-adding accounts fills gaps when only index 0 and 5 remain', () async {
      await settingsService.initialize();
      await settingsService.saveAccounts([
        const Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'gap_id_0'),
        const Account(walletIndex: 0, index: 5, name: 'Account 6', accountId: 'gap_id_5'),
      ]);

      // Fill 1,2,3,4, skip the used 5, then 6.
      for (final expectedIndex in [1, 2, 3, 4, 6]) {
        final next = await settingsService.getNextFreeAccountIndex(0);
        expect(next, expectedIndex);
        await settingsService.addAccount(
          Account(walletIndex: 0, index: next, name: 'Account ${next + 1}', accountId: 'gap_new_$next'),
        );
      }
    });

    test('getNextFreeAccountIndex ignores the reserved encrypted account index', () async {
      // Arrange: a transparent account plus the high-index encrypted account.
      const encrypted = Account(
        walletIndex: 0,
        index: AppConstants.encryptedAccountIndex,
        name: 'Encrypted Account',
        accountId: 'id_encrypted',
        accountType: AccountType.encrypted,
      );
      await settingsService.initialize();
      await settingsService.saveAccounts([account1, encrypted]);

      // Act
      final nextIndex = await settingsService.getNextFreeAccountIndex(0);

      // Assert: transparent indices stay contiguous (1), not 1025.
      expect(nextIndex, 1);
    });

    test('pending account scan is set, read back and cleared per wallet', () async {
      expect(settingsService.pendingAccountScan(1), isNull);
      await settingsService.setPendingAccountScan(1, 'root_w1');
      expect(settingsService.pendingAccountScan(1), 'root_w1');
      expect(settingsService.pendingAccountScan(0), isNull);
      await settingsService.setPendingAccountScan(1, null);
      expect(settingsService.pendingAccountScan(1), isNull);
    });

    test('removing a wallet clears its pending account scan', () async {
      FlutterSecureStorage.setMockInitialValues({});
      await settingsService.saveAccounts([account1, account1.copyWith(walletIndex: 1, accountId: 'id_w1')]);
      await settingsService.setPendingAccountScan(1, 'id_w1');

      await settingsService.removeWallet(1);

      expect(settingsService.pendingAccountScan(1), isNull);
    });

    test('followed swaps are kept by id, updated in place, removed and cleared', () async {
      expect(settingsService.getActiveSwaps(), isEmpty);
      final now = DateTime.utc(2026, 10, 15, 12);
      final deadline = now.add(const Duration(minutes: 20));
      final first = activeSwapIn(SwapStatus.processing, startedAt: now, deadline: deadline);
      final second = activeSwapIn(
        SwapStatus.pendingDeposit,
        startedAt: now,
        deadline: deadline,
        depositAddress: 'qzother',
      );
      await settingsService.saveActiveSwap(first);
      await settingsService.saveActiveSwap(second);
      expect(settingsService.getActiveSwaps().map((s) => s.id), ['qzdeposit#4183920', 'qzother#4183920']);

      await settingsService.saveActiveSwap(
        first.withOrder(
          SwapOrder(quote: first.order.quote, status: SwapStatus.success),
          now: now,
        ),
      );
      final kept = settingsService.getActiveSwaps();
      expect(kept.map((s) => s.order.status), [SwapStatus.success, SwapStatus.pendingDeposit]);
      expect(kept.first.startedAt.isAtSameMomentAs(now), isTrue);

      await settingsService.removeActiveSwap(first.id);
      expect(settingsService.getActiveSwaps().map((s) => s.id), ['qzother#4183920']);
      await settingsService.clearActiveSwaps();
      expect(settingsService.getActiveSwaps(), isEmpty);
    });

    test('the swap an earlier version kept in its own slot is moved into the list', () async {
      final now = DateTime.utc(2026, 10, 15, 12);
      final swap = activeSwapIn(SwapStatus.processing, startedAt: now, deadline: now.add(const Duration(minutes: 20)));
      SharedPreferences.setMockInitialValues({'active_swap_v1': jsonEncode(swap.toJson())});
      SettingsService().resetForTest();
      final migrated = SettingsService();
      await migrated.initialize();

      expect(migrated.getActiveSwaps().map((s) => s.id), [swap.id]);
      expect((await SharedPreferences.getInstance()).getString('active_swap_v1'), isNull);
    });
  });

  group('setActiveAccount, when the account cannot be stored', () {
    const main = Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'id_main');
    const savings = Account(walletIndex: 0, index: 1, name: 'Savings', accountId: 'id_savings');
    const unknown = Account(walletIndex: 0, index: 2, name: 'Unknown', accountId: 'id_unknown');

    late _RejectingStore store;
    late SettingsService settings;

    /// The settings as an app started now would read them from [store].
    Future<SettingsService> reopened() async {
      SharedPreferences.resetStatic();
      final reopened = SettingsService();
      await reopened.initialize();
      return reopened;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = _RejectingStore();
      SharedPreferencesStorePlatform.instance = store;
      settings = SettingsService();
      await settings.initialize();
      await settings.saveAccounts([main, savings]);
      await settings.setActiveAccount(const RegularAccount(main));
    });

    /// The settings as the next app reads them, started before anything this
    /// one held only in memory reached the disk.
    Future<SettingsService> restarted() {
      store.restart();
      return reopened();
    }

    /// Switches to [account], and says whether the switch was reported done.
    Future<bool> switchTo(Account account) async {
      try {
        await settings.setActiveAccount(RegularAccount(account));
        return true;
      } on Exception {
        return false;
      }
    }

    test(
      'throws when the system rejects the write of active_display_account, and Main stays the active account',
      () async {
        store.rejected.add('active_display_account');

        await expectLater(
          settings.setActiveAccount(const RegularAccount(savings)),
          throwsA(isA<Exception>().having((e) => '$e', 'message', contains('Could not save active_display_account'))),
        );

        expect((await settings.getActiveAccount())!.account.accountId, main.accountId);
        expect((await settings.getActiveRegularAccount())!.accountId, main.accountId);

        store.rejected.clear();
        // What a later write puts on the disk is still Main.
        await settings.saveAccounts([main, savings]);
        expect((await (await reopened()).getActiveAccount())!.account.accountId, main.accountId);
      },
    );

    test('a switch does not depend on active_account_id: the selection is one write', () async {
      store.rejected.add('active_account_id');

      await settings.setActiveAccount(const RegularAccount(savings));

      expect((await settings.getActiveAccount())!.account.accountId, savings.accountId);
      expect((await (await restarted()).getActiveAccount())!.account.accountId, savings.accountId);
    });

    for (final stored in [0, 1, 2]) {
      group('when the disk stops storing after $stored writes of a switch and stays down through its rollback', () {
        setUp(() => store.storesBeforeOutage = stored);

        test('the app started next has the account the switch reported', () async {
          final reported = await switchTo(savings) ? savings : main;

          expect((await settings.getActiveAccount())!.account.accountId, reported.accountId);
          expect((await (await restarted()).getActiveAccount())!.account.accountId, reported.accountId);
        });

        test('removing Savings in the app started next leaves Main active', () async {
          await switchTo(savings);
          final next = await restarted();

          await next.removeAccount(savings);

          expect((await next.getActiveAccount())!.account.accountId, main.accountId);
          expect((await (await restarted()).getActiveAccount())!.account.accountId, main.accountId);
        });
      });
    }

    test('throws the write\'s own error when the write of active_display_account fails outright, and Main stays '
        'the active account', () async {
      store.failing.add('active_display_account');

      await expectLater(
        settings.setActiveAccount(const RegularAccount(savings)),
        throwsA(isA<StateError>().having((e) => e.message, 'message', 'the disk is gone')),
      );

      expect((await settings.getActiveAccount())!.account.accountId, main.accountId);
      expect((await settings.getActiveRegularAccount())!.accountId, main.accountId);
      expect((await (await restarted()).getActiveAccount())!.account.accountId, main.accountId);
    });

    test('an account that does not exist leaves Main the active account', () async {
      await expectLater(settings.setActiveAccount(const RegularAccount(unknown)), throwsException);

      expect((await settings.getActiveAccount())!.account.accountId, main.accountId);
      expect((await (await reopened()).getActiveAccount())!.account.accountId, main.accountId);
    });

    test('once the system stores again, the account is switched and kept', () async {
      store.rejected.add('active_display_account');
      await expectLater(settings.setActiveAccount(const RegularAccount(savings)), throwsException);
      store.rejected.clear();

      await settings.setActiveAccount(const RegularAccount(savings));

      expect((await settings.getActiveAccount())!.account.accountId, savings.accountId);
      expect((await (await reopened()).getActiveAccount())!.account.accountId, savings.accountId);
    });
  });

  group('addAccount, when a write fails', () {
    const first = Account(walletIndex: 0, index: 0, name: 'First', accountId: 'id_first');
    const second = Account(walletIndex: 0, index: 1, name: 'Second', accountId: 'id_second');

    late _RejectingStore store;
    late SettingsService settings;

    /// The settings as the next app reads them, started before anything this
    /// one held only in memory reached the disk.
    Future<SettingsService> restarted() async {
      store.restart();
      SharedPreferences.resetStatic();
      final next = SettingsService();
      await next.initialize();
      return next;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = _RejectingStore();
      SharedPreferencesStorePlatform.instance = store;
      settings = SettingsService();
      await settings.initialize();
    });

    final failures = <String, void Function(String key)>{
      'rejected': (key) => store.rejected.add(key),
      'failing': (key) => store.failing.add(key),
    };

    for (final MapEntry(key: how, value: fail) in failures.entries) {
      test('a $how account list write throws and adds nothing', () async {
        fail('accounts_v5');

        await expectLater(
          settings.addAccount(first),
          throwsA(predicate((e) => e is! AccountNotActivatedException, 'not a stored account')),
        );

        expect(await settings.getAccounts(), isEmpty);
        expect(await (await restarted()).getAccounts(), isEmpty);
      });

      test('a $how account list write keeps the accounts already there', () async {
        await settings.addAccount(first);
        fail('accounts_v5');

        await expectLater(settings.addAccount(second), throwsA(anything));

        expect((await settings.getAccounts()).map((a) => a.accountId), [first.accountId]);
        expect((await (await restarted()).getAccounts()).map((a) => a.accountId), [first.accountId]);
      });

      test('a $how activation of the first account says the account was stored', () async {
        fail('active_display_account');

        await expectLater(settings.addAccount(first), throwsA(isA<AccountNotActivatedException>()));

        expect((await settings.getAccounts()).map((a) => a.accountId), [first.accountId]);
        final next = await restarted();
        expect((await next.getAccounts()).map((a) => a.accountId), [first.accountId]);
        expect((await next.getActiveAccount())?.account.accountId, first.accountId);
      });
    }
  });

  group('changing the account list, when a write fails', () {
    const first = Account(walletIndex: 0, index: 0, name: 'First', accountId: 'id_first');
    const second = Account(walletIndex: 0, index: 1, name: 'Second', accountId: 'id_second');
    const trading = Account(walletIndex: 1, index: 0, name: 'Trading', accountId: 'id_trading');

    late _RejectingStore store;
    late SettingsService settings;

    /// The settings as the next app reads them, started before anything this
    /// one held only in memory reached the disk.
    Future<SettingsService> restarted() async {
      store.restart();
      SharedPreferences.resetStatic();
      final next = SettingsService();
      await next.initialize();
      return next;
    }

    /// Stores [accounts] with [active] as the active one, while every write
    /// is still stored.
    Future<void> given(List<Account> accounts, {required Account active}) async {
      await settings.saveAccounts(accounts);
      await settings.setActiveAccount(RegularAccount(active));
    }

    Future<List<String>> idsIn(SettingsService settings) async =>
        (await settings.getAccounts()).map((a) => a.accountId).toList();

    Future<String?> activeIdIn(SettingsService settings) async =>
        (await settings.getActiveAccount())?.account.accountId;

    /// Stores the Trading wallet, active, with its phrase and every setting
    /// a wallet keeps, while every write is still stored.
    Future<void> givenTradingWallet() async {
      await given([first, trading], active: trading);
      await settings.setMnemonic('trading phrase', 1);
      // These two write without waiting; each is let finish before the next.
      settings.setWalletOrigin(1, WalletOrigin.imported);
      await pumpEventQueue();
      settings.setRecoveryPhraseViewed(1);
      await pumpEventQueue();
      await settings.setString(SettingsService.backupHistoryKey(1), 'history');
      await settings.setWalletName(1, 'Trading wallet');
      await settings.setPendingAccountScan(1, trading.accountId);
    }

    const cold = Account(
      walletIndex: 1,
      index: 0,
      name: 'Cold Wallet',
      accountId: 'id_cold',
      accountType: AccountType.keystone,
    );
    const cold2 = Account(
      walletIndex: 1,
      index: 1,
      name: 'Cold Wallet 2',
      accountId: 'id_cold2',
      accountType: AccountType.keystone,
    );

    /// Stores [first] and the hardware wallet of [coldAccounts], named, with
    /// [cold] active, while every write is still stored.
    Future<void> givenColdWallet(List<Account> coldAccounts) async {
      await given([first, ...coldAccounts], active: cold);
      await settings.setWalletName(1, 'Retired hardware wallet');
    }

    /// The Trading wallet is as [givenTradingWallet] stored it, in [current].
    Future<void> expectTradingWalletWhole(SettingsService current) async {
      expect(await idsIn(current), [first.accountId, trading.accountId]);
      expect(await activeIdIn(current), trading.accountId);
      expect(await current.getMnemonic(1), 'trading phrase');
      expect(current.getWalletOrigin(1), WalletOrigin.imported);
      expect(current.recoveryPhraseViewed(1), isTrue);
      expect(current.getString(SettingsService.backupHistoryKey(1)), 'history');
      expect(current.getWalletName(1), 'Trading wallet');
      expect(current.pendingAccountScan(1), trading.accountId);
    }

    final vault = MultisigAccount(
      name: 'Vault',
      accountId: 'id_vault',
      signers: [first.accountId, second.accountId],
      threshold: 1,
      nonce: BigInt.zero,
      myMemberAccountId: first.accountId,
    );

    /// Stores [first] and the multisig [vault], with [active] as the active
    /// account, while every write is still stored.
    Future<void> givenVault({required BaseAccount active}) async {
      await settings.saveAccounts([first]);
      await settings.addMultisigAccount(vault);
      await settings.setActiveAccount(
        active is MultisigAccount ? MultisigDisplayAccount(active) : RegularAccount(active as Account),
      );
    }

    Future<List<String>> multisigIdsIn(SettingsService settings) async =>
        (await settings.getMultisigAccounts()).map((a) => a.accountId).toList();

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({});
      store = _RejectingStore();
      SharedPreferencesStorePlatform.instance = store;
      settings = SettingsService();
      await settings.initialize();
    });

    final failures = <String, void Function(String key)>{
      'rejected': (key) => store.rejected.add(key),
      'failing': (key) => store.failing.add(key),
    };

    for (final MapEntry(key: how, value: fail) in failures.entries) {
      test('a $how saveAccounts throws and leaves the list as it was', () async {
        await given([first], active: first);
        fail('accounts_v5');

        await expectLater(settings.saveAccounts([first, second]), throwsA(anything));

        expect(await idsIn(settings), [first.accountId]);
        expect(await idsIn(await restarted()), [first.accountId]);
      });

      test('a $how rename throws and keeps the old name', () async {
        await given([first, second], active: first);
        fail('accounts_v5');

        await expectLater(settings.updateAccount(second.copyWith(name: 'Renamed')), throwsA(anything));

        expect((await settings.getAccounts()).last.name, 'Second');
        expect((await (await restarted()).getAccounts()).last.name, 'Second');
      });

      test('a $how active account write, renaming the active account, throws and keeps the old name', () async {
        await given([first, second], active: first);
        fail('active_display_account');

        await expectLater(settings.updateAccount(first.copyWith(name: 'Renamed')), throwsA(anything));

        expect((await settings.getAccounts()).first.name, 'First');
        expect((await settings.getActiveAccount())?.account.name, 'First');
        final next = await restarted();
        expect((await next.getAccounts()).first.name, 'First');
        expect((await next.getActiveAccount())?.account.name, 'First');
      });

      test('a $how removal throws, keeps the account, and keeps it active', () async {
        await given([first, second], active: second);
        fail('accounts_v5');

        await expectLater(settings.removeAccount(second), throwsA(anything));

        expect(await idsIn(settings), [first.accountId, second.accountId]);
        expect(await activeIdIn(settings), second.accountId);
        final next = await restarted();
        expect(await idsIn(next), [first.accountId, second.accountId]);
        expect(await activeIdIn(next), second.accountId);
      });

      test('a $how wallet removal throws and leaves the wallet whole', () async {
        await givenTradingWallet();
        fail('accounts_v5');

        await expectLater(settings.removeWallet(1), throwsA(anything));

        for (final current in [settings, await restarted()]) {
          await expectTradingWalletWhole(current);
        }
      });

      for (final setting in [
        'pending_account_scan_1',
        'wallet_origin_1',
        'recovery_phrase_viewed_1',
        SettingsService.backupHistoryKey(1),
        'wallet_name_1',
      ]) {
        test('a $how removal of $setting throws and leaves the wallet whole', () async {
          await givenTradingWallet();
          fail(setting);

          await expectLater(settings.removeWallet(1), throwsA(anything));

          for (final current in [settings, await restarted()]) {
            await expectTradingWalletWhole(current);
          }
        });
      }

      test('a $how active account write, removing the active wallet, throws and leaves the wallet whole', () async {
        await givenTradingWallet();
        fail('active_display_account');

        await expectLater(settings.removeWallet(1), throwsA(anything));

        for (final current in [settings, await restarted()]) {
          await expectTradingWalletWhole(current);
        }
      });

      for (final setting in [
        'pending_account_scan_1',
        'wallet_origin_1',
        'recovery_phrase_viewed_1',
        SettingsService.backupHistoryKey(1),
        'wallet_name_1',
      ]) {
        test(
          'a $how removal of $setting, removing a wallet\'s last account, throws and leaves the wallet whole',
          () async {
            await givenTradingWallet();
            fail(setting);

            await expectLater(settings.removeAccount(trading), throwsA(anything));

            for (final current in [settings, await restarted()]) {
              await expectTradingWalletWhole(current);
            }
          },
        );
      }

      for (final write in ['wallet_name_1', 'accounts_v5', 'active_display_account']) {
        test('a $how write of $write, disconnecting a hardware wallet\'s last account, throws and keeps it', () async {
          await givenColdWallet([cold]);
          fail(write);

          await expectLater(settings.removeAccount(cold), throwsA(anything));

          for (final current in [settings, await restarted()]) {
            expect(await idsIn(current), [first.accountId, cold.accountId]);
            expect(await activeIdIn(current), cold.accountId);
            expect(current.getWalletName(1), 'Retired hardware wallet');
          }
        });
      }

      test('a $how multisig add throws and adds nothing', () async {
        await given([first], active: first);
        fail('multisig_accounts_v1');

        await expectLater(settings.addMultisigAccount(vault), throwsA(anything));

        expect(await multisigIdsIn(settings), isEmpty);
        expect(await multisigIdsIn(await restarted()), isEmpty);
      });

      test('a $how multisig rename throws and keeps the old name', () async {
        await givenVault(active: first);
        fail('multisig_accounts_v1');

        await expectLater(settings.updateMultisigAccount(vault.copyWith(name: 'Renamed')), throwsA(anything));

        expect((await settings.getMultisigAccounts()).single.name, 'Vault');
        expect((await (await restarted()).getMultisigAccounts()).single.name, 'Vault');
      });

      test('a $how active account write, renaming the active multisig, throws and keeps the old name', () async {
        await givenVault(active: vault);
        fail('active_display_account');

        await expectLater(settings.updateMultisigAccount(vault.copyWith(name: 'Renamed')), throwsA(anything));

        for (final current in [settings, await restarted()]) {
          expect((await current.getMultisigAccounts()).single.name, 'Vault');
          expect((await current.getActiveAccount())?.account.name, 'Vault');
        }
      });

      test('a $how multisig removal throws, keeps the multisig, and keeps it active', () async {
        await givenVault(active: vault);
        fail('multisig_accounts_v1');

        await expectLater(settings.removeMultisigAccount(vault.accountId), throwsA(anything));

        for (final current in [settings, await restarted()]) {
          expect(await multisigIdsIn(current), [vault.accountId]);
          expect(await activeIdIn(current), vault.accountId);
        }
      });

      test('a $how active account write, removing the active multisig, throws and keeps it', () async {
        await givenVault(active: vault);
        fail('active_display_account');

        await expectLater(settings.removeMultisigAccount(vault.accountId), throwsA(anything));

        for (final current in [settings, await restarted()]) {
          expect(await multisigIdsIn(current), [vault.accountId]);
          expect(await activeIdIn(current), vault.accountId);
        }
      });

      test('a $how move of an old single account throws and keeps its old keys', () async {
        await store.setValue('String', 'flutter.account_id', 'id_old');
        await store.setValue('String', 'flutter.wallet_name', 'Old');
        settings = await restarted();
        fail('accounts_v5');

        await expectLater(settings.getAccounts(), throwsA(anything));

        expect((await SharedPreferences.getInstance()).getString('account_id'), 'id_old');
        final next = await restarted();
        expect(await idsIn(next), ['id_old']);
        expect((await next.getAccounts()).single.name, 'Old');
      });
    }

    test('a wallet whose phrase cannot be deleted is kept whole, and the removal throws', () async {
      await givenTradingWallet();
      FlutterSecureStoragePlatform.instance = _UndeletableSecureStorage(
        (FlutterSecureStoragePlatform.instance as TestFlutterSecureStoragePlatform).data,
      );

      await expectLater(settings.removeWallet(1), throwsA(isA<PlatformException>()));

      for (final current in [settings, await restarted()]) {
        await expectTradingWalletWhole(current);
      }
    });

    test('a wallet removed takes its phrase and every setting it kept with it', () async {
      await givenTradingWallet();

      await settings.removeWallet(1);

      for (final current in [settings, await restarted()]) {
        expect(await idsIn(current), [first.accountId]);
        expect(await activeIdIn(current), first.accountId);
        expect(await current.getMnemonic(1), isNull);
        expect(current.getWalletOrigin(1), isNull);
        expect(current.recoveryPhraseViewed(1), isFalse);
        expect(current.getString(SettingsService.backupHistoryKey(1)), isNull);
        expect(current.getWalletName(1), isNull);
        expect(current.pendingAccountScan(1), isNull);
      }
    });

    test('disconnecting a hardware wallet\'s last account clears its name, and the next wallet at its index starts '
        'without it', () async {
      await givenColdWallet([cold]);

      await settings.removeAccount(cold);

      for (final current in [settings, await restarted()]) {
        expect(await idsIn(current), [first.accountId]);
        expect(current.getWalletName(1), isNull);
      }
      await settings.addAccount(trading);
      expect(settings.getWalletName(1), isNull);
    });

    test('disconnecting a hardware account its wallet still has others of keeps the wallet\'s name', () async {
      await givenColdWallet([cold, cold2]);

      await settings.removeAccount(cold);

      for (final current in [settings, await restarted()]) {
        expect(await idsIn(current), [first.accountId, cold2.accountId]);
        expect(current.getWalletName(1), 'Retired hardware wallet');
      }
    });
  });

  group('setString, when the system rejects the write', () {
    late _RejectingStore store;
    late SettingsService settings;

    /// The settings as an app started now would read them from [store].
    Future<SettingsService> reopened() async {
      SharedPreferences.resetStatic();
      final reopened = SettingsService();
      await reopened.initialize();
      return reopened;
    }

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = _RejectingStore();
      SharedPreferencesStorePlatform.instance = store;
      settings = SettingsService();
      await settings.initialize();
    });

    test('throws, naming the key, and the key holds what it held', () async {
      await settings.setString('shortcuts', 'old');
      store.rejected.add('shortcuts');

      await expectLater(
        settings.setString('shortcuts', 'new'),
        throwsA(isA<Exception>().having((e) => '$e', 'message', contains('Could not save shortcuts'))),
      );

      expect(settings.getString('shortcuts'), 'old');
    });

    test('a key that held nothing holds nothing after', () async {
      store.rejected.add('shortcuts');

      await expectLater(settings.setString('shortcuts', 'new'), throwsException);

      expect(settings.getString('shortcuts'), isNull);
    });

    test('what a later write puts on the disk is not the text that was refused', () async {
      await settings.setString('shortcuts', 'old');
      store.rejected.add('shortcuts');
      await expectLater(settings.setString('shortcuts', 'new'), throwsException);
      store.rejected.clear();

      await settings.setString('other', 'stored');

      final read = await reopened();
      expect(read.getString('shortcuts'), 'old');
      expect(read.getString('other'), 'stored');
    });

    test('when the write fails outright, the error is its own and the key holds what it held', () async {
      await settings.setString('shortcuts', 'old');
      store.failing.add('shortcuts');

      // Putting the old text back is a write that fails too; the error
      // reported is still the first one.
      await expectLater(
        settings.setString('shortcuts', 'new'),
        throwsA(isA<StateError>().having((e) => e.message, 'message', 'the disk is gone')),
      );

      expect(settings.getString('shortcuts'), 'old');
      store.failing.clear();
      await settings.setString('other', 'stored');
      expect((await reopened()).getString('shortcuts'), 'old');
    });

    test('when the write fails outright on a key that held nothing, it holds nothing after', () async {
      store.failing.add('shortcuts');

      await expectLater(settings.setString('shortcuts', 'new'), throwsStateError);

      expect(settings.getString('shortcuts'), isNull);
      expect(settings.getValue('shortcuts'), isNull);
    });

    test('a value of another type than text can be read as it is, and replaced by text', () async {
      await (await SharedPreferences.getInstance()).setInt('shortcuts', 7);

      expect(settings.getValue('shortcuts'), 7);
      // Read as text it is still an error, as it always was.
      expect(() => settings.getString('shortcuts'), throwsA(isA<TypeError>()));

      await settings.setString('shortcuts', 'new');

      expect(settings.getValue('shortcuts'), 'new');
      expect((await reopened()).getString('shortcuts'), 'new');
    });

    test('a value of another type is put back when the text meant to replace it is refused', () async {
      await (await SharedPreferences.getInstance()).setInt('shortcuts', 7);
      store.rejected.add('shortcuts');

      await expectLater(settings.setString('shortcuts', 'new'), throwsException);
      expect(settings.getValue('shortcuts'), 7);

      store.rejected.clear();
      await settings.setString('other', 'stored');
      expect((await reopened()).getValue('shortcuts'), 7);
    });

    test('getValue answers nothing for a key that holds nothing', () {
      expect(settings.getValue('shortcuts'), isNull);
    });

    test('a write the system stores is read back, now and at the next start', () async {
      await settings.setString('shortcuts', 'new');

      expect(settings.getString('shortcuts'), 'new');
      expect((await reopened()).getString('shortcuts'), 'new');
    });
  });

  group('what belongs to one chain is kept per network', () {
    const testnet = ChainNetwork(
      rpcEndpoints: ['https://node.test'],
      graphQlEndpoints: ['https://indexer.test'],
      storageScope: 'testnet',
    );
    const first = Account(walletIndex: 0, index: 0, name: 'Account 1', accountId: 'id_1');
    const second = Account(walletIndex: 0, index: 1, name: 'Account 2', accountId: 'id_2');
    final vault = MultisigAccount(
      name: 'Vault',
      accountId: 'msig_1',
      signers: [first.accountId],
      threshold: 1,
      nonce: BigInt.zero,
      myMemberAccountId: first.accountId,
    );
    final now = DateTime.utc(2026, 10, 15, 12);
    final swap = activeSwapIn(SwapStatus.processing, startedAt: now, deadline: now.add(const Duration(minutes: 20)));

    /// The app as it starts on [network], or on the build's when null, with
    /// what the device already holds.
    Future<SettingsService> startedOn(ChainNetwork? network) async {
      ActiveNetwork.debugSet(network);
      final settings = SettingsService();
      await settings.initialize();
      return settings;
    }

    Future<Set<String>> storedKeys() async => (await SharedPreferences.getInstance()).getKeys();

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStoragePlatform.instance = TestFlutterSecureStoragePlatform({});
    });

    tearDown(() => ActiveNetwork.debugSet(null));

    test('on the build\'s network the multisigs, the active account and the swaps keep today\'s keys', () async {
      final settings = await startedOn(null);
      await settings.saveAccounts([first]);
      await settings.addMultisigAccount(vault);
      await settings.setActiveAccount(MultisigDisplayAccount(vault));
      await settings.saveActiveSwap(swap);

      final keys = await storedKeys();
      expect(keys, containsAll(['multisig_accounts_v1', 'active_display_account', 'active_swaps_v1']));
      expect(keys.where((key) => key.contains('@')), isEmpty);
    });

    test('a multisig added on testnet is listed on testnet only', () async {
      final onTestnet = await startedOn(testnet);
      await onTestnet.addMultisigAccount(vault);

      expect(await storedKeys(), contains('multisig_accounts_v1@testnet'));
      expect(await storedKeys(), isNot(contains('multisig_accounts_v1')));
      expect(await (await startedOn(null)).getMultisigAccounts(), isEmpty);
      expect((await (await startedOn(testnet)).getMultisigAccounts()).map((m) => m.accountId), [vault.accountId]);
    });

    test('a multisig of the build\'s network is not listed on testnet', () async {
      final settings = await startedOn(null);
      await settings.addMultisigAccount(vault);

      expect(await (await startedOn(testnet)).getMultisigAccounts(), isEmpty);
      expect((await (await startedOn(null)).getMultisigAccounts()).map((m) => m.accountId), [vault.accountId]);
    });

    test('the active account is the same on every network', () async {
      final settings = await startedOn(null);
      await settings.saveAccounts([first, second]);
      await settings.setActiveAccount(const RegularAccount(second));

      final onTestnet = await startedOn(testnet);
      expect((await onTestnet.getActiveAccount())!.account.accountId, second.accountId);

      await onTestnet.setActiveAccount(const RegularAccount(first));
      expect((await (await startedOn(null)).getActiveAccount())!.account.accountId, first.accountId);
      expect((await storedKeys()).where((key) => key.contains('active_') && key.contains('@')), isEmpty);
    });

    test('an active multisig is not active on a network without it: the first account is, until back', () async {
      final settings = await startedOn(null);
      await settings.saveAccounts([first, second]);
      await settings.addMultisigAccount(vault);
      await settings.setActiveAccount(MultisigDisplayAccount(vault));

      final opened = (await (await startedOn(testnet)).getActiveAccount())!;
      expect(opened, isA<RegularAccount>());
      expect(opened.account.accountId, first.accountId);

      final back = (await (await startedOn(null)).getActiveAccount())!;
      expect(back, isA<MultisigDisplayAccount>());
      expect(back.account.accountId, vault.accountId);
    });

    test('a testnet multisig that is active is not active on the build\'s network', () async {
      final onTestnet = await startedOn(testnet);
      await onTestnet.saveAccounts([first, second]);
      await onTestnet.addMultisigAccount(vault);
      await onTestnet.setActiveAccount(MultisigDisplayAccount(vault));

      final opened = (await (await startedOn(null)).getActiveAccount())!;
      expect(opened, isA<RegularAccount>());
      expect(opened.account.accountId, first.accountId);
    });

    test('removing the account shown in place of another network\'s multisig makes the next one active', () async {
      final settings = await startedOn(null);
      await settings.saveAccounts([first, second]);
      await settings.addMultisigAccount(vault);
      await settings.setActiveAccount(MultisigDisplayAccount(vault));

      final onTestnet = await startedOn(testnet);
      await onTestnet.removeAccount(first);

      expect((await onTestnet.getActiveAccount())!.account.accountId, second.accountId);
      expect((await (await startedOn(testnet)).getActiveAccount())!.account.accountId, second.accountId);
    });

    test('the swaps followed are kept per network', () async {
      final settings = await startedOn(null);
      await settings.saveActiveSwap(swap);

      final onTestnet = await startedOn(testnet);
      expect(onTestnet.getActiveSwaps(), isEmpty);
      await onTestnet.clearActiveSwaps();

      expect((await startedOn(null)).getActiveSwaps().map((s) => s.id), [swap.id]);
    });

    test('the swap an earlier version kept in its own slot stays there on testnet, for the build\'s network', () async {
      SharedPreferences.setMockInitialValues({'active_swap_v1': jsonEncode(swap.toJson())});

      final onTestnet = await startedOn(testnet);
      expect(onTestnet.getActiveSwaps(), isEmpty);
      expect((await SharedPreferences.getInstance()).getString('active_swap_v1'), isNotNull);

      expect((await startedOn(null)).getActiveSwaps().map((s) => s.id), [swap.id]);
      expect((await SharedPreferences.getInstance()).getString('active_swap_v1'), isNull);
    });

    test('the accounts are the same on every network', () async {
      final onTestnet = await startedOn(testnet);
      await onTestnet.saveAccounts([first, second]);

      expect((await (await startedOn(null)).getAccounts()).map((a) => a.accountId), [
        first.accountId,
        second.accountId,
      ]);
    });

    test('a reset wipes what every network kept', () async {
      final settings = await startedOn(null);
      await settings.saveAccounts([first]);
      await settings.addMultisigAccount(vault);
      final onTestnet = await startedOn(testnet);
      await onTestnet.addMultisigAccount(vault);
      await onTestnet.saveActiveSwap(swap);

      await onTestnet.clearAll();

      expect(await storedKeys(), isEmpty);
    });
  });

  group('a recovery phrase seal', () {
    const phrase = 'abandon ability able about above absent absorb abstract absurd abuse access accident';

    late SettingsService settings;
    late TestFlutterSecureStoragePlatform storage;
    late _RecordingSeal seal;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = TestFlutterSecureStoragePlatform({});
      FlutterSecureStoragePlatform.instance = storage;
      seal = _RecordingSeal(storage);
      settings = SettingsService();
      await settings.initialize();
      settings.usePhraseSeal(seal);
    });

    tearDown(() => SettingsService().usePhraseSeal(null));

    test('with a seal, the phrase reaches secure storage only in sealed form', () async {
      await settings.setMnemonic(phrase, 0);

      expect(storage.data.values, isNotEmpty);
      for (final stored in storage.data.values) {
        for (final word in phrase.split(' ')) {
          expect(stored, isNot(contains(word)));
        }
      }
      expect(seal.sealed, [phrase]);
    });

    test('reading gives back the unsealed phrase', () async {
      await settings.setMnemonic(phrase, 0);

      expect(await settings.getMnemonic(0), phrase);
      expect(seal.opened, hasLength(1));
    });

    test('reading a wallet with no stored phrase returns null without asking the seal', () async {
      expect(await settings.getMnemonic(0), isNull);
      expect(await settings.getMnemonic(3), isNull);
      expect(seal.opened, isEmpty);
    });

    test('an error from the seal reaches the caller unchanged', () async {
      await settings.setMnemonic(phrase, 0);
      final refusal = StateError('the seal refused');
      seal.openFailure = refusal;

      await expectLater(settings.getMnemonic(0), throwsA(same(refusal)));
    });

    test('a reset asks the seal to forget its key before clearing storage', () async {
      await settings.saveAccounts([const Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'id_main')]);
      await settings.setMnemonic(phrase, 0);

      await settings.clearAll();

      expect(seal.forgotten, 1);
      expect(seal.storedWhenForgetting, isNotEmpty, reason: 'the key went before the sealed phrases did');
      expect(storage.data, isEmpty);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    });

    test('a reset whose seal cannot forget clears nothing, and its error shows', () async {
      await settings.saveAccounts([const Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'id_main')]);
      await settings.setMnemonic(phrase, 0);
      final refusal = StateError('the key could not be deleted');
      seal.forgetFailure = refusal;

      await expectLater(settings.clearAll(), throwsA(same(refusal)));

      expect(storage.data, isNotEmpty);
      expect((await settings.getAccounts()).map((a) => a.accountId), ['id_main']);
      expect(await settings.getMnemonic(0), phrase);
    });

    test('without a seal the phrase is stored as it is', () async {
      settings.usePhraseSeal(null);

      await settings.setMnemonic(phrase, 0);

      expect(storage.data.values, contains(phrase));
      expect(await settings.getMnemonic(0), phrase);
      expect(seal.sealed, isEmpty);
    });
  });

  group('re-sealing the recovery phrases', () {
    late SettingsService settings;
    late _FailingWrites storage;
    late _RecordingSeal seal;

    /// What [sealAgain] makes of a phrase: plain to read in a test.
    String again(String phrase) => 'again:$phrase';
    Future<String> sealAgain(String phrase) async => again(phrase);

    /// Wallets 0 and 2 have accounts; wallet 5's phrase was left with none.
    late Map<String, String> before;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      storage = _FailingWrites({});
      FlutterSecureStoragePlatform.instance = storage;
      seal = _RecordingSeal(storage);
      settings = SettingsService();
      await settings.initialize();
      settings.usePhraseSeal(seal);
      await settings.saveAccounts([
        const Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'id_main'),
        const Account(walletIndex: 2, index: 0, name: 'Second', accountId: 'id_second'),
      ]);
      await settings.setMnemonic('phrase zero', 0);
      await settings.setMnemonic('phrase two', 2);
      await settings.setMnemonic('phrase five', 5);
      storage.data['not_a_phrase'] = 'kept as it is';
      before = Map.of(storage.data);
      seal.opened.clear();
    });

    tearDown(() => SettingsService().usePhraseSeal(null));

    test('every stored phrase is opened with the seal in use and written sealed again, one left with no account '
        'included; nothing else is touched', () async {
      await settings.resealPhrases(sealAgain);

      expect(storage.data, {
        'mnemonic': again('phrase zero'),
        'mnemonic_2': again('phrase two'),
        'mnemonic_5': again('phrase five'),
        'not_a_phrase': 'kept as it is',
      });
      expect(seal.opened, hasLength(3));
    });

    test('a phrase that cannot be opened stops it before anything is written, with the seal\'s error', () async {
      final refusal = StateError('it does not match its seal');
      seal.openFailure = refusal;

      await expectLater(settings.resealPhrases(sealAgain), throwsA(same(refusal)));

      expect(storage.data, before);
    });

    test('a phrase that cannot be sealed again stops it before anything is written', () async {
      final refusal = StateError('no key');
      var sealed = 0;

      await expectLater(
        settings.resealPhrases((phrase) async => ++sealed < 3 ? again(phrase) : throw refusal),
        throwsA(same(refusal)),
      );

      expect(storage.data, before);
    });

    test('when the one write that holds every phrase sealed again fails, nothing changes, and its error goes '
        'on', () async {
      final refusal = PlatformException(code: 'write-failed', message: 'The keyring refused the write');
      storage.failsOn = (key, _) => key == 'mnemonic_reseal' ? refusal : null;

      await expectLater(settings.resealPhrases(sealAgain), throwsA(same(refusal)));

      expect(storage.data, before);
    });

    test('once that write is stored the change holds: a phrase that cannot be put in place is logged, not '
        'thrown, and the next phrase read finishes it', () async {
      final refusal = PlatformException(code: 'write-failed', message: 'The keyring is locked');
      storage.failsOn = (key, value) => key == 'mnemonic_2' && value.startsWith('again:') ? refusal : null;
      final logged = <String>[];

      await runZoned(
        () => settings.resealPhrases(sealAgain),
        zoneSpecification: ZoneSpecification(print: (_, _, _, line) => logged.add(line)),
      );

      expect(logged, [contains('$refusal')]);
      expect(storage.data['mnemonic_2'], before['mnemonic_2'], reason: 'not yet in place');

      storage.failsOn = (_, _) => null;
      expect(await settings.getMnemonic(7), isNull);

      expect(storage.data, {
        'mnemonic': again('phrase zero'),
        'mnemonic_2': again('phrase two'),
        'mnemonic_5': again('phrase five'),
        'not_a_phrase': 'kept as it is',
      });
    });

    test('stopped after any number of writes, every phrase then opens with one password: the old one until the '
        'change holds, the new one after', () async {
      final resealed = {
        ...before,
        'mnemonic': again('phrase zero'),
        'mnemonic_2': again('phrase two'),
        'mnemonic_5': again('phrase five'),
      };
      // The one write that holds them all, three put in place, and the
      // clean-up: five, so a sixth is never reached.
      for (var writes = 0; writes <= 5; writes++) {
        final stopping = _StoppingStorage(Map.of(before), writesLeft: writes);
        FlutterSecureStoragePlatform.instance = stopping;

        final logged = <String>[];
        Object? thrown;
        await runZoned(
          () => settings.resealPhrases(sealAgain).catchError((Object e) => thrown = e),
          zoneSpecification: ZoneSpecification(print: (_, _, _, line) => logged.add(line)),
        );
        expect(thrown, writes == 0 ? isA<_Stopped>() : isNull, reason: 'after $writes writes');

        // The next run, over what was stored.
        final next = TestFlutterSecureStoragePlatform(Map.of(stopping.data));
        FlutterSecureStoragePlatform.instance = next;
        expect(await settings.getMnemonic(7), isNull);

        expect(next.data, writes == 0 ? before : resealed, reason: 'after $writes writes');
      }
    });

    test('a phrase written or deleted while a change is unfinished is written after the change is finished, so '
        'it is not undone', () async {
      storage.data['mnemonic_reseal'] = jsonEncode({
        'mnemonic': again('phrase zero'),
        'mnemonic_2': again('phrase two'),
        'mnemonic_5': again('phrase five'),
      });

      await settings.deleteMnemonic(5);
      await settings.setMnemonic('phrase two, new', 2);

      expect(storage.data.keys, isNot(contains('mnemonic_reseal')));
      expect(storage.data['mnemonic'], again('phrase zero'));
      expect(storage.data.keys, isNot(contains('mnemonic_5')));
      expect(await settings.getMnemonic(2), 'phrase two, new');
    });

    test('a change that cannot be finished stops the phrase read with its error, and stays to finish', () async {
      final unfinished = jsonEncode({'mnemonic': again('phrase zero'), 'mnemonic_2': again('phrase two')});
      storage.data['mnemonic_reseal'] = unfinished;
      final refusal = PlatformException(code: 'write-failed', message: 'The keyring is locked');
      storage.failsOn = (key, _) => key == 'mnemonic_2' ? refusal : null;

      await expectLater(settings.getMnemonic(0), throwsA(same(refusal)));

      expect(storage.data['mnemonic_reseal'], unfinished);
      expect(seal.opened, isEmpty);
    });

    test('with no seal in use, no unfinished change is looked for', () async {
      settings.usePhraseSeal(null);
      final recording = _RecordingSecureStorage(Map.of(before));
      FlutterSecureStoragePlatform.instance = recording;

      await settings.getMnemonic(0);

      expect(recording.calls.map((call) => call.$2), ['mnemonic']);
    });

    test('with no seal in use it refuses, and writes nothing', () async {
      settings.usePhraseSeal(null);

      await expectLater(settings.resealPhrases(sealAgain), throwsStateError);

      expect(storage.data, before);
    });
  });

  group('the recovery phrase on macOS, in the data-protection keychain', () {
    const main = Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'id_main');
    const trading = Account(walletIndex: 2, index: 0, name: 'Trading', accountId: 'id_trading');

    late _MacKeychains keychains;
    late SettingsService settings;

    /// The settings as an app that asks for the data-protection keychain,
    /// started now, reads them.
    Future<SettingsService> started() async {
      final started = SettingsService();
      await started.initialize(macDataProtectionKeychain: true);
      return started;
    }

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      keychains = _MacKeychains();
      FlutterSecureStoragePlatform.instance = keychains;
      settings = await started();
      await settings.saveAccounts([main]);
    });

    test(
      'a phrase saved goes to the data-protection keychain, for this Mac only, and not to the login keychain',
      () async {
        await settings.setMnemonic('new words', 0);

        expect(keychains.dataProtection, {'mnemonic': 'new words'});
        expect(keychains.login, isEmpty);
        expect(keychains.lastWriteOptions!['accessibility'], 'unlocked_this_device');
      },
    );

    test('a phrase in the login keychain moves to the data-protection keychain when it is first read', () async {
      keychains.login['mnemonic'] = 'old words';

      expect(await settings.getMnemonic(0), 'old words');

      expect(keychains.dataProtection, {'mnemonic': 'old words'});
      expect(keychains.login, isEmpty);
    });

    test('the phrase of every wallet the account list names moves', () async {
      await settings.saveAccounts([main, trading]);
      keychains.login.addAll({'mnemonic': 'main words', 'mnemonic_2': 'trading words'});

      expect(await settings.getMnemonic(2), 'trading words');

      expect(keychains.dataProtection, {'mnemonic': 'main words', 'mnemonic_2': 'trading words'});
      expect(keychains.login, isEmpty);
    });

    test('the move happens once: a later start does not read the login keychain again', () async {
      keychains.login['mnemonic'] = 'old words';
      await settings.getMnemonic(0);
      final readsBefore = keychains.loginReads.length;

      final next = await started();

      expect(await next.getMnemonic(0), 'old words');
      expect(keychains.loginReads, hasLength(readsBefore));
    });

    test('a write to the data-protection keychain that fails stops the move with its error and keeps the old copy; '
        'the next read moves it', () async {
      keychains.login['mnemonic'] = 'old words';
      keychains.nextDataProtectionWriteError = PlatformException(code: 'write-failed');

      await expectLater(settings.getMnemonic(0), throwsA(isA<PlatformException>()));

      expect(keychains.login, {'mnemonic': 'old words'});
      expect(keychains.dataProtection, isEmpty);

      expect(await settings.getMnemonic(0), 'old words');
      expect(keychains.dataProtection, {'mnemonic': 'old words'});
      expect(keychains.login, isEmpty);
    });

    test('a copy that reads back differently stops the move with an error, and keeps the old copy only', () async {
      keychains.login['mnemonic'] = 'old words';
      keychains.nextDataProtectionReadInstead = 'damaged words';

      await expectLater(settings.getMnemonic(0), throwsStateError);

      expect(keychains.login, {'mnemonic': 'old words'});
      expect(keychains.dataProtection, isEmpty);

      expect(await settings.getMnemonic(0), 'old words');
      expect(keychains.login, isEmpty);
    });

    test('a delete of the old copy that fails reports its error; the next read returns the phrase from the '
        'data-protection keychain and deletes the old copy then', () async {
      keychains.login['mnemonic'] = 'old words';
      keychains.nextLoginDeleteError = PlatformException(code: 'delete-failed');

      await expectLater(settings.getMnemonic(0), throwsA(isA<PlatformException>()));

      expect(keychains.dataProtection, {'mnemonic': 'old words'});
      expect(keychains.login, {'mnemonic': 'old words'});

      expect(await settings.getMnemonic(0), 'old words');
      expect(keychains.login, isEmpty);
    });

    test('a phrase already in the data-protection keychain is never overwritten: a different old one stops the move '
        'with an error, and both are kept', () async {
      keychains.dataProtection['mnemonic'] = 'new words';
      keychains.login['mnemonic'] = 'old words';

      await expectLater(settings.getMnemonic(0), throwsStateError);

      expect(keychains.dataProtection, {'mnemonic': 'new words'});
      expect(keychains.login, {'mnemonic': 'old words'});
    });

    test('a reset also removes what the login keychain still holds', () async {
      keychains.login['mnemonic'] = 'old words';

      await settings.clearAll();

      expect(keychains.login, isEmpty);
      expect(keychains.dataProtection, isEmpty);
    });

    test('a wallet removed before its phrase moved leaves no copy in the login keychain', () async {
      await settings.saveAccounts([main, trading]);
      keychains.login.addAll({'mnemonic': 'main words', 'mnemonic_2': 'trading words'});

      await settings.removeWallet(2);

      expect(keychains.login, isEmpty);
      expect(keychains.dataProtection, {'mnemonic': 'main words'});
    });
  });

  group('the recovery phrase on macOS, in an app that does not ask for the data-protection keychain', () {
    // As the miner, signed without the keychain group that keychain needs.
    late _MacKeychains keychains;
    late SettingsService settings;

    setUp(() async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({});
      keychains = _MacKeychains();
      FlutterSecureStoragePlatform.instance = keychains;
      settings = SettingsService();
      await settings.initialize();
      await settings.saveAccounts([const Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'id_main')]);
    });

    test('the phrase stays in the login keychain: read and saved there as before, and nothing moves', () async {
      keychains.login['mnemonic'] = 'old words';

      expect(await settings.getMnemonic(0), 'old words');
      await settings.setMnemonic('new words', 0);

      expect(keychains.login, {'mnemonic': 'new words'});
      expect(keychains.dataProtection, isEmpty);
      expect(keychains.lastLoginWriteOptions!['accessibility'], 'unlocked');
    });

    test('a removed wallet and a reset delete the phrase from the login keychain', () async {
      keychains.login.addAll({'mnemonic': 'main words', 'mnemonic_2': 'trading words'});

      await settings.deleteMnemonic(2);
      expect(keychains.login, {'mnemonic': 'main words'});

      await settings.clearAll();
      expect(keychains.login, isEmpty);
      expect(keychains.dataProtection, isEmpty);
    });
  });

  group('the recovery phrase on the other platforms', () {
    late _RecordingSecureStorage storage;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      storage = _RecordingSecureStorage({'mnemonic': 'words'});
      FlutterSecureStoragePlatform.instance = storage;
    });

    test('on iOS the phrase keeps its iOS options, and the move an earlier version needed still runs', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final settings = SettingsService();
      await settings.initialize();

      expect(await settings.getMnemonic(0), 'words');
      await settings.setMnemonic('new words', 0);

      expect(storage.calls.where((c) => c.$1 == 'delete').map((c) => c.$2), ['mnemonic']);
      expect(storage.calls.last.$3['accessibility'], 'unlocked_this_device');
      expect(storage.calls.last.$3.containsKey('usesDataProtectionKeychain'), isFalse);
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.windows, TargetPlatform.linux]) {
      test('on ${platform.name} the phrase is read where it is, with nothing deleted and written back', () async {
        debugDefaultTargetPlatformOverride = platform;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final settings = SettingsService();
        await settings.initialize();

        expect(await settings.getMnemonic(0), 'words');

        expect(storage.calls.map((c) => c.$1), ['read']);
        expect(storage.data, {'mnemonic': 'words'});
      });
    }
  });
}

/// A seal that keeps the phrase in base64 behind a mark, and records what it
/// was asked. [openFailure] and [forgetFailure] make those calls throw.
class _RecordingSeal implements RecoveryPhraseSeal {
  _RecordingSeal(this._storage);

  final TestFlutterSecureStoragePlatform _storage;

  static const _mark = 'sealed:';

  final sealed = <String>[];
  final opened = <String>[];
  int forgotten = 0;

  /// What secure storage held when [forget] was called.
  Map<String, String> storedWhenForgetting = {};

  Object? openFailure;
  Object? forgetFailure;

  @override
  Future<String> seal(String phrase) async {
    sealed.add(phrase);
    return '$_mark${base64.encode(utf8.encode(phrase))}';
  }

  @override
  Future<String> open(String stored) async {
    opened.add(stored);
    if (openFailure case final failure?) throw failure;
    return utf8.decode(base64.decode(stored.substring(_mark.length)));
  }

  @override
  Future<void> forget() async {
    storedWhenForgetting = Map.of(_storage.data);
    if (forgetFailure case final failure?) throw failure;
    forgotten++;
  }
}
