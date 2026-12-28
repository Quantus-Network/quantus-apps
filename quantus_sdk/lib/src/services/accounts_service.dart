import 'package:quantus_sdk/quantus_sdk.dart';

// We define the following 5 levels in BIP32 path:
// m / purpose' / coin_type' / account' / change / address_index
// For Quantus purpose should be 189 or if that's not available maybe 1899
// coin type should be 0 for native
// account is the account index - 1, 2, 3...
// change and address index should remain at 0

// Bip44 describes account discovery from seed phrase - it keeps looking by increasing acocunt index, for accounts with activity.
// It defines the max allowed account gap as 20, if there's 20 addresses in a row where there's no activity, it assumes the highest index has been reached.

class AccountsService {
  static final AccountsService _instance = AccountsService._internal();
  factory AccountsService() => _instance;
  AccountsService._internal();

  final SettingsService _settingsService = SettingsService();
  void Function()? onAccountsChanged;

  Future<Account> createNewAccount({required int walletIndex}) async {
    final accounts = await getAccounts();
    const scheme = DilithiumSchemeExtension.current;
    final nextIndex = await _settingsService.getNextFreeAccountIndex(walletIndex, scheme: scheme);
    final path = HdWalletService.pathForIndex(nextIndex, scheme);
    final sealed = _settingsService.sealedKeyStore;
    if (sealed != null) {
      final derived = await sealed.deriveAccountKeys(walletIndex, [
        AccountPath(path: path, scheme: scheme),
      ], prompt: SealedWalletKeyStore.currentPrompt('Add an account'));
      return Account(
        walletIndex: walletIndex,
        index: nextIndex,
        name: 'Account ${accounts.length + 1}',
        accountId: derived.single.address,
        scheme: scheme,
        derivationPath: path,
      );
    }
    final mnemonic = await _settingsService.getMnemonic(walletIndex);
    if (mnemonic == null) {
      throw Exception('Mnemonic not found. Cannot create new account.');
    }
    return Account.derived(
      walletIndex: walletIndex,
      index: nextIndex,
      name: 'Account ${accounts.length + 1}',
      keypair: HdWalletService().keyPairAtPath(mnemonic, path, scheme),
      derivationPath: path,
    );
  }

  /// Creates the encrypted (wormhole) account for [walletIndex] using an
  /// in-memory [mnemonic] without reading storage or prompting the OS.
  Account createEncryptedAccountFromMnemonic({
    required int walletIndex,
    required String name,
    required String mnemonic,
  }) {
    final address = HdWalletService().deriveWormholeKeyPair(mnemonic: mnemonic).address;
    return Account(
      walletIndex: walletIndex,
      index: AppConstants.encryptedAccountIndex,
      name: name,
      accountId: address,
      accountType: AccountType.encrypted,
    );
  }

  /// Adds the encrypted (wormhole) account for [walletIndex] from [mnemonic] if
  /// not already present. Idempotent; returns whether an account was added.
  Future<bool> ensureEncryptedAccountFromMnemonic({
    required int walletIndex,
    required String name,
    required String mnemonic,
  }) async {
    final accounts = await getAccounts();
    final hasEncrypted = accounts.any((a) => a.walletIndex == walletIndex && a.accountType == AccountType.encrypted);
    if (hasEncrypted) return false;
    await addAccount(createEncryptedAccountFromMnemonic(walletIndex: walletIndex, name: name, mnemonic: mnemonic));
    return true;
  }

  Future<Account> createEncryptedAccount({required int walletIndex, required String name}) async {
    final sealed = _settingsService.sealedKeyStore;
    if (sealed != null) {
      final derived = await sealed.deriveWormholeAddresses(walletIndex, [
        HdWalletService.wormholePath(index: 0),
      ], prompt: SealedWalletKeyStore.currentPrompt('Set up encrypted account'));
      return Account(
        walletIndex: walletIndex,
        index: AppConstants.encryptedAccountIndex,
        name: name,
        accountId: derived.single,
        accountType: AccountType.encrypted,
      );
    }
    final stored = await _settingsService.getMnemonic(walletIndex);
    if (stored == null) {
      throw Exception('Mnemonic not found. Cannot create encrypted account.');
    }
    return createEncryptedAccountFromMnemonic(walletIndex: walletIndex, name: name, mnemonic: stored);
  }

  /// Ensures every software (non-hardware) wallet has its single encrypted
  /// (wormhole) account persisted. Idempotent; returns true if any were added.
  /// When [SettingsService.sealedKeyStore] is active, skips wallets that do not
  /// yet have an encrypted account so opening Accounts never triggers a prompt
  /// (creation, import, and migration call [ensureEncryptedAccountFromMnemonic]).
  Future<bool> ensureEncryptedAccountsForSoftwareWallets({required String name}) async {
    if (_settingsService.sealedKeyStore != null) return false;
    final accounts = await getAccounts();
    final byWallet = <int, List<Account>>{};
    for (final a in accounts) {
      byWallet.putIfAbsent(a.walletIndex, () => []).add(a);
    }

    var created = false;
    for (final entry in byWallet.entries) {
      final group = entry.value;
      final isHardware = group.every((a) => a.accountType == AccountType.keystone);
      final hasEncrypted = group.any((a) => a.accountType == AccountType.encrypted);
      if (isHardware || hasEncrypted) continue;
      final account = await createEncryptedAccount(walletIndex: entry.key, name: name);
      await addAccount(account);
      created = true;
    }
    return created;
  }

  /// Gives every encrypted (wormhole) account [name], the chosen language's
  /// default name: an encrypted account cannot be renamed, so its name
  /// follows the language. Returns true if any name changed; when none did,
  /// nothing is written.
  Future<bool> renameEncryptedAccounts({required String name}) async {
    final accounts = await getAccounts();
    final renamed = accounts.where((a) => a.accountType == AccountType.encrypted && a.name != name).toList();
    for (final account in renamed) {
      await _settingsService.updateAccount(account.copyWith(name: name));
    }
    if (renamed.isEmpty) return false;
    onAccountsChanged?.call();
    return true;
  }

  Future<void> updateAccountName(Account account, String name) async {
    if (name.isEmpty) {
      throw Exception("Account name can't be empty");
    }
    final updatedAccount = account.copyWith(name: name);
    await _settingsService.updateAccount(updatedAccount);
    onAccountsChanged?.call();
  }

  Future<void> addAccount(Account newAccount) async {
    await _settingsService.addAccount(newAccount);
    onAccountsChanged?.call();
  }

  Future<List<Account>> getAccounts() async {
    return await _settingsService.getAccounts();
  }

  Future<void> removeAccount(Account account) async {
    await _settingsService.removeAccount(account);
    onAccountsChanged?.call();
  }

  /// Removes an entire wallet (all its accounts plus its stored mnemonic). The
  /// primary wallet (index 0) cannot be removed.
  Future<void> removeWallet(int walletIndex) async {
    await _settingsService.removeWallet(walletIndex);
    onAccountsChanged?.call();
  }
}
