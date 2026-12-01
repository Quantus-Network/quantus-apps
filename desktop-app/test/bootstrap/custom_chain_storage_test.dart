import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/bootstrap/app_bootstrap.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A custom chain whose node is at [rpcUrl].
ChainNetwork _customChain(String rpcUrl) => chainNetworkOf(
  NetworkSettings(
    kind: NetworkKind.custom,
    custom: CustomNetwork(rpcUrl: rpcUrl, indexerUrl: 'http://127.0.0.1:4350/v1/graphql'),
  ),
);

final _chainA = _customChain('http://localhost:9944');
final _chainB = _customChain('http://localhost:9955');

MultisigAccount _multisig(String accountId) => MultisigAccount(
  name: 'Vault $accountId',
  accountId: accountId,
  signers: const ['qzOwner'],
  threshold: 1,
  nonce: BigInt.zero,
  myMemberAccountId: 'qzOwner',
);

/// The app's settings as a launch on [network] finds them, in the storage
/// the device already holds.
Future<SettingsService> _startedOn(ChainNetwork network) async {
  ActiveNetwork.debugSet(network);
  final settings = SettingsService();
  await settings.initialize();
  return settings;
}

Future<List<String>> _multisigsOn(ChainNetwork network) async => [
  for (final multisig in await (await _startedOn(network)).getMultisigAccounts()) multisig.accountId,
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  tearDown(() => ActiveNetwork.debugSet(null));

  test('a multisig added on one custom chain is not listed on another, and each keeps its own: A, B, then A', () async {
    await (await _startedOn(_chainA)).addMultisigAccount(_multisig('qzOnA'));

    expect(await _multisigsOn(_chainB), isEmpty);
    await (await _startedOn(_chainB)).addMultisigAccount(_multisig('qzOnB'));

    expect(await _multisigsOn(_chainA), ['qzOnA']);
    expect(await _multisigsOn(_chainB), ['qzOnB']);
  });

  test('each custom chain has its own Encrypted account state file', () {
    ActiveNetwork.debugSet(_chainA);
    final onA = ActiveNetwork.fileName('encrypted_account_w0', '.json');
    ActiveNetwork.debugSet(_chainB);
    final onB = ActiveNetwork.fileName('encrypted_account_w0', '.json');

    expect(onA, isNot(onB));
    expect(onA, isNot('encrypted_account_w0.json'));
  });

  test('a launch on the same custom chain again finds what it kept', () async {
    await (await _startedOn(_customChain('http://localhost:9944'))).addMultisigAccount(_multisig('qzOnA'));

    expect(await _multisigsOn(_customChain('http://localhost:9944/')), ['qzOnA']);
  });
}
