import 'dart:io';

import 'package:convert/convert.dart';
import 'package:cryptography/cryptography.dart' show SecretBoxAuthenticationError;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/models/cold_account.dart';
import 'package:quantus_cold_wallet/models/held_account.dart';
import 'package:quantus_cold_wallet/services/cold_key_service.dart';
import 'package:quantus_cold_wallet/services/held_account_store.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';
import 'package:quantus_cold_wallet/ui/seal_wording.dart';

/// [keyLost] is a wallet whose sealed phrase was removed by the OS (for
/// example, when the screen lock was turned off): its public accounts remain so
/// the user can restore the same wallet from its recovery phrase.
enum WalletStatus { initializing, needsSetup, needsMigration, unlocked, keyLost }

@immutable
class WalletState {
  final WalletStatus status;
  final List<ColdAccount> accounts;

  /// Whether a legacy vault awaiting migration has a device-key entry (true) or
  /// requires its legacy app password (false).
  final bool legacyHasDeviceKey;
  final String? error;

  const WalletState({required this.status, this.accounts = const [], this.legacyHasDeviceKey = false, this.error});

  WalletState copyWith({WalletStatus? status, List<ColdAccount>? accounts, bool? legacyHasDeviceKey, String? error}) =>
      WalletState(
        status: status ?? this.status,
        accounts: accounts ?? this.accounts,
        legacyHasDeviceKey: legacyHasDeviceKey ?? this.legacyHasDeviceKey,
        error: error,
      );
}

/// The key cannot be used, for the user-facing reason in [message].
class KeyRefused implements Exception {
  final String message;

  const KeyRefused(this.message);

  @override
  String toString() => message;
}

/// Injectable so tests can stand in for the Rust signer and sealed store.
final coldKeyServiceProvider = Provider<ColdKeyService>((ref) => ColdKeyService());

/// Injectable so tests can control Android's once-per-process legacy store check.
final legacyStorePromptsOnCheckProvider = Provider<bool>((ref) => Platform.isAndroid);

/// Whether this device can currently enforce OS user presence (has a screen
/// lock, and on Android 7–10 a strong biometric). Refreshed on genuine return
/// from background.
final sealAvailableProvider = FutureProvider.autoDispose<bool>((ref) async {
  try {
    return await ref.watch(coldKeyServiceProvider).isSealAvailable();
  } catch (e, st) {
    debugPrint('Could not check device security availability: $e\n$st');
    rethrow;
  }
}, retry: (_, _) => null);

extension SealAvailabilityAnswer on AsyncValue<bool> {
  bool get isLockMissing => !hasError && hasValue && value == false;
  bool get cannotSeal => hasError || isLockMissing;

  String? get failure => switch (error) {
    null => null,
    SealedKeyError(:final detail) => 'Secure storage failed.\n$detail',
    final error => 'Secure storage failed.\n$error',
  };
}

/// Single-path cold wallet controller: keeps only public account metadata in
/// memory and delegates every sensitive operation to Rust behind a fresh OS
/// user-presence prompt.
class WalletController extends Notifier<WalletState> {
  static const _signPrompt = 'Sign this transaction';
  static const _revealPrompt = 'Show your recovery phrase';
  static const _confirmPrompt = 'Confirm your new signing key';
  static const _addAccountPrompt = 'Add an account';
  static const _otherWalletMessage = 'This recovery phrase belongs to a different wallet.';

  final HeldAccountStore _store = HeldAccountStore();
  final VaultService _vault = VaultService();

  HeldAccounts? _held;
  int _prompts = 0;

  ColdKeyService get _keys => ref.read(coldKeyServiceProvider);

  /// True while a system biometric/passcode prompt is in flight so lifecycle
  /// pause/resume transitions caused by the prompt overlay are ignored.
  bool get promptInProgress => _prompts > 0 || _vault.promptInProgress;

  Future<T> _prompting<T>(Future<T> Function() op) async {
    _prompts++;
    try {
      return await op();
    } finally {
      _prompts--;
    }
  }

  @override
  WalletState build() {
    _start();
    return const WalletState(status: WalletStatus.initializing);
  }

  Future<void> _start() async {
    try {
      state = await _load();
    } catch (e, st) {
      debugPrint('Wallet init failed reading secure storage: $e\n$st');
      state = WalletState(status: WalletStatus.initializing, error: 'Could not read secure storage.\n$e');
    }
  }

  Future<void> retryInit() async {
    state = const WalletState(status: WalletStatus.initializing);
    await _start();
  }

  Future<WalletState> _load() async {
    final held = await _store.read();
    final hasPhrase = await _use(_keys.hasSealedPhrase);
    if (held != null) {
      _held = held;
      if (hasPhrase) await _discardLegacyVault();
      return WalletState(status: hasPhrase ? WalletStatus.unlocked : WalletStatus.keyLost, accounts: held.coldAccounts);
    }
    if (hasPhrase) {
      debugPrint('Removing a sealed phrase whose creation never finished');
      await _use(_keys.delete);
    }
    if (!await _vault.hasWallet()) return const WalletState(status: WalletStatus.needsSetup);
    var interrupted = false;
    try {
      interrupted = await _vault.undoInterruptedMigration();
    } catch (e, st) {
      debugPrint('Could not finish cleaning up an interrupted migration at startup: $e\n$st');
      interrupted = true;
    }
    return WalletState(
      status: WalletStatus.needsMigration,
      legacyHasDeviceKey: !interrupted && await _legacyHasDeviceKey(),
    );
  }

  Future<bool> _legacyHasDeviceKey() async {
    if (await _vault.hasPlainKey()) return true;
    if (ref.read(legacyStorePromptsOnCheckProvider)) return true;
    try {
      return await _vault.hasProtectedKey();
    } on VaultAccessCancelled {
      return true;
    } catch (e, st) {
      debugPrint('Legacy protected key check failed at startup: $e\n$st');
      return false;
    }
  }

  Future<T> _use<T>(Future<T> Function() operation) async {
    try {
      return await operation();
    } on SealedKeyError catch (e) {
      debugPrint('Sealed key refused: ${e.failure.name}, ${e.detail}');
      switch (e.failure) {
        case SealedKeyFailure.cancelled:
          throw VaultAccessCancelled(PlatformException(code: e.failure.name, message: e.detail));
        case SealedKeyFailure.notRecognised:
          throw KeyRefused(notRecognisedMessage);
        case SealedKeyFailure.missing:
          if (_held != null) state = state.copyWith(status: WalletStatus.keyLost);
          throw KeyRefused(
            'This $deviceName no longer holds the signing key. Go back and restore it from your recovery phrase.',
          );
        case SealedKeyFailure.unavailable:
          throw KeyRefused(unavailableErrorMessage);
        case SealedKeyFailure.wrongAccount:
          throw const KeyRefused('This signing request does not match the account on this device.');
        case SealedKeyFailure.invalid:
          throw StateError('Signing key ${e.failure.name}: ${e.detail}');
        case SealedKeyFailure.platform:
          throw const KeyRefused('Secure storage could not complete that request. Try again.');
      }
    }
  }

  HeldAccount _holding(String address) =>
      _held?.accounts.where((held) => held.address == address).firstOrNull ??
      (throw StateError('Account $address is not in this wallet'));

  static HeldAccount _hold(ColdAccount account, AccountPublicKey key) =>
      HeldAccount(account: account, address: key.address, publicKey: key.publicKey);

  Map<String, ColdAccount> get addresses => {
    for (final held in _held?.accounts ?? const <HeldAccount>[]) held.address: held.account,
  };

  Uint8List publicKeyOf(String address) => _holding(address).publicKey;

  int get phraseWords => (_held ?? (throw StateError('No wallet on this device'))).phraseWords;

  Future<Uint8List> signExtrinsic(String address, Uint8List message, {required int specVersion}) => _prompting(
    () => _use(() => _keys.signExtrinsic(_holding(address).account, address, message, specVersion, _signPrompt)),
  );

  Future<Uint8List> signNear(String address, List<int> transaction) =>
      _prompting(() => _use(() => _keys.signNear(_holding(address).account, address, transaction, _signPrompt)));

  void _requireUnlockedForEncrypted() {
    if (state.status != WalletStatus.unlocked || _held == null || promptInProgress) {
      throw StateError('Encrypted account is unavailable');
    }
  }

  Future<Uint8List> exportZkViewingPage({
    required int startReceive,
    required int receive,
    required int startChange,
    required int change,
  }) {
    _requireUnlockedForEncrypted();
    return _prompting(
      () => _use(
        () => _keys.exportViewingPage(
          startReceive: startReceive,
          receive: receive,
          startChange: startChange,
          change: change,
          prompt: 'Share encrypted account viewing data',
        ),
      ),
    );
  }

  Future<Uint8List> exportZkNullifiers({required Uint8List account, required List<ViewingRange> ranges}) {
    _requireUnlockedForEncrypted();
    return _prompting(
      () => _use(() => _keys.exportNullifiers(account: account, ranges: ranges, prompt: 'Share deposit nullifiers')),
    );
  }

  Future<Uint8List> proveOfflinePayment({
    required Uint8List account,
    required Uint8List body,
    required String binsDir,
  }) {
    _requireUnlockedForEncrypted();
    return _prompting(
      () => _use(
        () => _keys.proveOfflinePayment(
          account: account,
          body: body,
          expectedFeeBps: wormholeVolumeFeeBps,
          binsDir: binsDir,
          prompt: 'Approve encrypted payment',
        ),
      ),
    );
  }

  Future<String?> revealPhrase() async {
    try {
      return await _prompting(() => _use(() => _keys.reveal(_revealPrompt)));
    } on VaultAccessCancelled {
      return null;
    }
  }

  Future<HeldAccounts> _derive(String phrase, List<ColdAccount> accounts) async {
    final keys = await _use(() => _keys.deriveKeys(phrase, accounts));
    final derived = HeldAccounts(
      phraseWords: RegExp(r'\S+').allMatches(phrase).length,
      accounts: [for (final (i, account) in accounts.indexed) _hold(account, keys[i])],
    );
    final lost = _held;
    if (lost != null && !listEquals(lost.addresses, derived.addresses)) throw const KeyRefused(_otherWalletMessage);
    return derived;
  }

  Future<void> checkPhrase(String phrase, List<ColdAccount> accounts) => _derive(phrase, accounts);

  Future<void> _seal(String phrase, List<ColdAccount> accounts) async {
    final held = await _derive(phrase, accounts);
    if (!await _use(_keys.isSealAvailable)) throw KeyRefused(lockRequiredMessage);
    await _use(() => _keys.seal(phrase));
    try {
      final released = await _prompting(() => _use(() => _keys.sealedKeys([accounts.first], _confirmPrompt)));
      if (released.single.address != held.accounts.first.address) {
        throw StateError('The sealed phrase derives another key than the phrase entered');
      }
    } catch (e, st) {
      debugPrint('The sealed phrase was not confirmed, removing it: $e\n$st');
      await _use(_keys.delete);
      rethrow;
    }
    await _publish(held);
  }

  Future<void> _publish(HeldAccounts held) async {
    await _store.write(held);
    _held = held;
    state = WalletState(status: WalletStatus.unlocked, accounts: held.coldAccounts);
  }

  Future<void> createWallet({required String mnemonic, required List<ColdAccount> accounts}) =>
      _seal(mnemonic, accounts);

  /// Moves a wallet left by an earlier vault-based version into the sealed store
  /// and discards the old vault only after read-back verification succeeds.
  Future<bool> migrateLegacy(String password) async {
    final withDeviceKey = state.legacyHasDeviceKey;
    final UnlockResult legacy;
    try {
      legacy = withDeviceKey
          ? await _prompting(_vault.unlockWithBiometricKey)
          : await _vault.unlockWithPassword(password);
    } on VaultAccessCancelled {
      rethrow;
    } catch (e) {
      final deviceKeyFailed = withDeviceKey && (e is StateError || e is PlatformException);
      if (e is! SecretBoxAuthenticationError && !deviceKeyFailed) rethrow;
      debugPrint('Migration: the old vault did not open with ${withDeviceKey ? 'its device key' : 'the password'}: $e');
      if (withDeviceKey) state = state.copyWith(legacyHasDeviceKey: false);
      return false;
    }
    await _seal(legacy.mnemonic, legacy.accounts);
    await _discardLegacyVault();
    return true;
  }

  Future<void> _discardLegacyVault() async {
    if (await _vault.hasWallet()) await _vault.discardVault();
  }

  Future<void> _saveAccounts(List<ColdAccount> accounts) async {
    final held = _held ?? (throw StateError('No wallet on this device'));
    HeldAccount? holding(ColdAccount account) =>
        held.accounts.where((h) => h.account.derivesSameKey(account)).firstOrNull;
    final added = accounts.where((account) => holding(account) == null).toList();
    final keys = added.isEmpty
        ? const <AccountPublicKey>[]
        : await _prompting(() => _use(() => _keys.sealedKeys(added, _addAccountPrompt)));
    await _publish(
      held.withAccounts([
        for (final account in accounts)
          holding(account)?.withAccount(account) ?? _hold(account, keys[added.indexOf(account)]),
      ]),
    );
  }

  Future<void> addAccount(ColdAccount account) => _saveAccounts([...state.accounts, account]);

  Future<void> renameAccount(ColdAccount account, String label) {
    _requireHeld(account);
    return _saveAccounts([for (final a in state.accounts) a.derivesSameKey(account) ? a.withLabel(label) : a]);
  }

  Future<void> removeAccount(ColdAccount account) {
    _requireHeld(account);
    final accounts = state.accounts.where((a) => !a.derivesSameKey(account)).toList();
    if (accounts.isEmpty) throw StateError('The last account cannot be removed');
    return _saveAccounts(accounts);
  }

  void _requireHeld(ColdAccount account) {
    if (!state.accounts.any(account.derivesSameKey)) throw StateError('Account ${account.label} is not in this wallet');
  }

  Future<void> wipe() async {
    await _use(_keys.delete);
    await _store.delete();
    await _discardLegacyVault();
    _held = null;
    state = const WalletState(status: WalletStatus.needsSetup);
  }
}

final walletControllerProvider = NotifierProvider<WalletController, WalletState>(WalletController.new);

final accountsProvider = Provider<List<ColdAccount>>((ref) => ref.watch(walletControllerProvider).accounts);

final addressesProvider = Provider<Map<String, ColdAccount>>((ref) {
  ref.watch(walletControllerProvider.select((s) => (s.status, s.accounts)));
  return ref.watch(walletControllerProvider.notifier).addresses;
});

final nearKeyOwnerProvider = Provider.family<String?, String>((ref, publicKeyHex) {
  final wallet = ref.watch(walletControllerProvider.notifier);
  for (final entry in ref.watch(addressesProvider).entries) {
    if (entry.value.scheme != DilithiumScheme.mlDsa65) continue;
    if (hex.encode(wallet.publicKeyOf(entry.key)) == publicKeyHex) return entry.key;
  }
  return null;
});
