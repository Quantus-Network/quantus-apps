import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/services/sealed_key_migration_service.dart';
import 'package:resonance_network_wallet/services/sealed_key_user_approval.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet_core/services/user_approval.dart';

String _fakeAddress(String phrase, String path) => 'addr_${phrase.hashCode}_$path';

class _FakeHdWalletService extends Fake implements HdWalletService {
  @override
  Keypair keyPairAtPath(String mnemonic, String path, DilithiumScheme scheme) => Keypair(
    publicKey: Uint8List.fromList(_fakeAddress(mnemonic, path).codeUnits),
    secretKey: Uint8List(0),
    scheme: scheme,
  );

  @override
  String addressOf(Keypair keypair) => String.fromCharCodes(keypair.publicKey);

  @override
  Future<List<String>> deriveWormholeAddresses({
    required String mnemonic,
    required List<int> indices,
    bool isChange = false,
  }) async => [for (final i in indices) 'wh_${mnemonic.hashCode}_${isChange ? 1 : 0}_$i'];
}

class FakeSealedWalletKeyStore implements SealedWalletKeyStore {
  bool available;
  final Map<int, String> phrases = {};
  final List<String> prompts = [];
  SealedKeyFailure? nextFailure;
  int _inFlight = 0;

  FakeSealedWalletKeyStore({this.available = true});

  @override
  bool get promptInProgress => _inFlight > 0;

  Future<T> _prompting<T>(String prompt, Future<T> Function() action) async {
    _inFlight++;
    prompts.add(prompt);
    try {
      final failure = nextFailure;
      if (failure != null) {
        nextFailure = null;
        throw SealedKeyError(failure: failure, detail: 'Simulated ${failure.name}');
      }
      return await action();
    } finally {
      _inFlight--;
    }
  }

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<bool> hasPhrase(int walletIndex) async => phrases.containsKey(walletIndex);

  @override
  Future<void> sealPhrase(int walletIndex, String phrase) async {
    if (!available) {
      throw const SealedKeyError(failure: SealedKeyFailure.unavailable, detail: 'No screen lock');
    }
    phrases[walletIndex] = phrase;
  }

  @override
  Future<void> deletePhrase(int walletIndex) async {
    phrases.remove(walletIndex);
  }

  @override
  Future<void> deleteAll(Iterable<int> walletIndices) async {
    for (final i in walletIndices) {
      phrases.remove(i);
    }
  }

  @override
  Future<List<AccountPublicKey>> deriveAccountKeys(
    int walletIndex,
    List<AccountPath> accounts, {
    required String prompt,
  }) => _prompting(prompt, () async {
    final phrase = phrases[walletIndex];
    if (phrase == null) throw const SealedKeyError(failure: SealedKeyFailure.missing, detail: 'Missing');
    return [for (final a in accounts) AccountPublicKey(address: _fakeAddress(phrase, a.path), publicKey: Uint8List(0))];
  });

  @override
  Future<Uint8List> signExtrinsic(
    Account account,
    Uint8List message, {
    required int specVersion,
    required String prompt,
  }) => _prompting(prompt, () async => Uint8List(0));

  @override
  Future<String> revealPhrase(int walletIndex, {required String prompt}) => _prompting(prompt, () async {
    final phrase = phrases[walletIndex];
    if (phrase == null) throw const SealedKeyError(failure: SealedKeyFailure.missing, detail: 'Missing');
    return phrase;
  });

  @override
  Future<List<String>> deriveWormholeAddresses(int walletIndex, List<String> paths, {required String prompt}) =>
      _prompting(prompt, () async {
        final phrase = phrases[walletIndex];
        if (phrase == null) throw const SealedKeyError(failure: SealedKeyFailure.missing, detail: 'Missing');
        return [for (final p in paths) 'wh_${phrase.hashCode}_$p'];
      });

  @override
  Future<String> deriveWormholeFirstHash(int walletIndex, String path, {required String prompt}) =>
      _prompting(prompt, () async => '0x00');

  @override
  Future<List<String>> computeWormholeNullifiers(
    int walletIndex,
    List<WormholeNullifierTarget> targets, {
    required String prompt,
  }) => _prompting(prompt, () async => [for (final _ in targets) '0x00']);

  @override
  Future<List<ProofOutput>> generateWormholeProofs(
    int walletIndex,
    List<SealedWormholeProofInput> inputs, {
    required String prompt,
  }) => _prompting(prompt, () async => const []);

  @override
  void cancelWormholeProve() {}
}

class _InMemoryLegacySettings extends Fake implements SettingsService {
  SealedWalletKeyStore? _sealed;
  final Map<int, String> legacyPhrases = {};
  final List<Account> storedAccounts = [];

  @override
  SealedWalletKeyStore? get sealedKeyStore => _sealed;

  @override
  void useSealedKeyStore(SealedWalletKeyStore? store) {
    _sealed = store;
  }

  @override
  Future<List<Account>> getAccounts() async => List.of(storedAccounts);

  @override
  Future<bool> hasLegacySecureStorageMnemonic(int walletIndex) async => legacyPhrases.containsKey(walletIndex);

  @override
  Future<String?> readLegacySecureStorageMnemonic(int walletIndex) async => legacyPhrases[walletIndex];

  @override
  Future<void> deleteLegacySecureStorageMnemonic(int walletIndex) async {
    legacyPhrases.remove(walletIndex);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fakeHd = _FakeHdWalletService();
  final service = SealedKeyMigrationService(hdWalletService: fakeHd);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('SealedKeyUserApproval reflects availability without prompting', () async {
    final store = FakeSealedWalletKeyStore(available: true);
    final approval = SealedKeyUserApproval(store);

    expect(await approval.availability(), ApprovalAvailability.available);
    expect(await approval.approve(reason: 'Sign'), ApprovalResult.approved);
    expect(store.prompts, isEmpty);

    store.available = false;
    expect(await approval.availability(), ApprovalAvailability.notSetUp);
    expect(await approval.approve(reason: 'Sign'), ApprovalResult.notSetUp);
    expect(store.prompts, isEmpty);
  });

  test('walletsNeedingMigration finds unsealed legacy software wallets only', () async {
    final store = FakeSealedWalletKeyStore(available: true);
    final settings = _InMemoryLegacySettings()..useSealedKeyStore(store);
    settings.storedAccounts.addAll([
      const Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'addr0'),
      const Account(walletIndex: 1, index: 0, name: 'Second', accountId: 'addr1'),
      const Account(walletIndex: 2, index: 0, name: 'Keystone', accountId: 'addr2', accountType: AccountType.keystone),
    ]);
    settings.legacyPhrases[0] = 'legacy phrase 0';
    settings.legacyPhrases[1] = 'legacy phrase 1';
    store.phrases[1] = 'already sealed 1';

    expect(await service.walletsNeedingMigration(settings), [0]);

    await service.cleanUpMigratedLegacyPhrases(settings);
    expect(settings.legacyPhrases.containsKey(1), isFalse);
    expect(settings.legacyPhrases.containsKey(0), isTrue);
  });

  test('migrateWallet keeps legacy phrase intact when user cancels read-back prompt', () async {
    final store = FakeSealedWalletKeyStore(available: true)..nextFailure = SealedKeyFailure.cancelled;
    final settings = _InMemoryLegacySettings()..useSealedKeyStore(store);
    settings.storedAccounts.add(const Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'addr0'));
    settings.legacyPhrases[0] = 'test phrase words';

    await expectLater(
      service.migrateWallet(
        settings: settings,
        encryptedServiceFor: (_) => EncryptedAccountService(walletIndex: 0, getMnemonic: () async => null),
        walletIndex: 0,
        confirmPrompt: 'Confirm',
      ),
      throwsA(isA<SealedKeyError>().having((e) => e.failure, 'failure', SealedKeyFailure.cancelled)),
    );

    // Rollback must delete the unconfirmed sealed entry and keep the legacy phrase.
    expect(store.phrases.containsKey(0), isFalse);
    expect(settings.legacyPhrases[0], 'test phrase words');
  });

  test('migrateWallet seals, verifies read-back, and deletes legacy phrase on success', () async {
    const phrase = 'test phrase words for migration';
    const path = "m/44'/189189'/0'/0'/0'";
    final expectedAddress = _fakeAddress(phrase, path);

    final store = FakeSealedWalletKeyStore(available: true);
    final settings = _InMemoryLegacySettings()..useSealedKeyStore(store);
    settings.storedAccounts.add(
      Account(
        walletIndex: 0,
        index: 0,
        name: 'Main',
        accountId: expectedAddress,
        scheme: DilithiumScheme.mlDsa87,
        derivationPath: path,
      ),
    );
    settings.legacyPhrases[0] = phrase;

    await service.migrateWallet(
      settings: settings,
      encryptedServiceFor: (_) =>
          EncryptedAccountService(walletIndex: 0, getMnemonic: () async => null, hdWalletService: fakeHd),
      walletIndex: 0,
      confirmPrompt: 'Confirm migration',
    );

    expect(store.phrases[0], phrase);
    expect(store.prompts, ['Confirm migration']);
    expect(settings.legacyPhrases.containsKey(0), isFalse);
  });

  test('walletsWithLostKeys detects wallets with neither sealed nor legacy phrase', () async {
    final store = FakeSealedWalletKeyStore(available: true);
    final settings = _InMemoryLegacySettings()..useSealedKeyStore(store);
    settings.storedAccounts.addAll([
      const Account(walletIndex: 0, index: 0, name: 'Lost', accountId: 'addr0'),
      const Account(walletIndex: 1, index: 0, name: 'Sealed', accountId: 'addr1'),
      const Account(walletIndex: 2, index: 0, name: 'Legacy', accountId: 'addr2'),
      const Account(walletIndex: 3, index: 0, name: 'Keystone', accountId: 'addr3', accountType: AccountType.keystone),
    ]);
    store.phrases[1] = 'sealed phrase';
    settings.legacyPhrases[2] = 'legacy phrase';

    expect(await service.walletsWithLostKeys(settings), [0]);
  });

  test('restoreWalletKey rejects wrong phrase and restores matching phrase', () async {
    const expectedPhrase = 'correct recovery phrase words';
    const path = "m/44'/189189'/0'/0'/0'";
    final expectedAddress = _fakeAddress(expectedPhrase, path);

    final store = FakeSealedWalletKeyStore(available: true);
    final settings = _InMemoryLegacySettings()..useSealedKeyStore(store);
    settings.storedAccounts.add(
      Account(
        walletIndex: 0,
        index: 0,
        name: 'Main',
        accountId: expectedAddress,
        scheme: DilithiumScheme.mlDsa87,
        derivationPath: path,
      ),
    );

    await expectLater(
      service.restoreWalletKey(
        settings: settings,
        encryptedServiceFor: (_) =>
            EncryptedAccountService(walletIndex: 0, getMnemonic: () async => null, hdWalletService: fakeHd),
        walletIndex: 0,
        phrase: 'wrong recovery phrase words',
        confirmPrompt: 'Confirm restore',
      ),
      throwsA(isA<WrongWalletRecoveryPhraseException>()),
    );
    expect(store.phrases.containsKey(0), isFalse);
    expect(store.prompts, isEmpty);

    await service.restoreWalletKey(
      settings: settings,
      encryptedServiceFor: (_) =>
          EncryptedAccountService(walletIndex: 0, getMnemonic: () async => null, hdWalletService: fakeHd),
      walletIndex: 0,
      phrase: expectedPhrase,
      confirmPrompt: 'Confirm restore',
    );
    expect(store.phrases[0], expectedPhrase);
    expect(store.prompts, ['Confirm restore']);
  });
}
