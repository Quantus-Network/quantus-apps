import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/encrypted_send_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/account_menu.dart';
import 'package:wallet_core/utils/account_utils.dart';
import 'package:wallet_core/utils/accounts_grouping.dart';

class _FakeColdService extends EncryptedAccountService {
  final EncryptedAccountState _state;
  _FakeColdService(this._state) : super(walletIndex: 1, getMnemonic: () async => null);

  @override
  Future<EncryptedAccountState> load({WormholeProgressCallback? onProgress, IsCancelledCallback? isCancelled}) async =>
      _state;
}

void main() {
  final software = const Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'qzSoft');
  final coldEncrypted = Account(
    walletIndex: 1,
    index: AppConstants.encryptedAccountIndex,
    name: 'Encrypted',
    accountId: 'qzColdEnc',
    accountType: AccountType.encrypted,
    coldGenesis: knownNetworks.keys.first,
  );

  test('cold-backed encrypted account uses unified hardware custody rules', () {
    final accounts = [software, coldEncrypted];
    expect(coldEncrypted.isHardware, isTrue);
    expect(getNonHardwareWalletIndices(accounts), [0]);
    expect(walletIndexForActiveAccount(accounts, RegularAccount(coldEncrypted)), 0);
    expect(accountMenuOf(coldEncrypted, accounts), [AccountMenuItem.showAddress, AccountMenuItem.disconnect]);
    expect(disconnectPlanOf(coldEncrypted, accounts), DisconnectHardware(coldEncrypted));

    final grouping = groupWallets(accounts: accounts, multisigs: const []);
    final coldGroup = grouping.wallets.singleWhere((w) => w.walletIndex == 1);
    expect(coldGroup.kind, WalletKind.keystone);
    expect(coldGroup.encryptedAccount, coldEncrypted);
  });

  test('EncryptedSendController fails cleanly when cold-backed send omits exchange', () async {
    final transfer = WormholeTransfer(
      id: 't1',
      blockHeight: 5,
      timestamp: DateTime(2026),
      fromId: '',
      toId: coldEncrypted.accountId,
      amount: wormholeTokenFromScaled(100),
      toHash: '',
      leafIndex: BigInt.one,
      transferCount: BigInt.zero,
      extrinsicId: '',
      viaWormhole: false,
    );
    final utxo = WormholeUtxo(
      transfer: transfer,
      owner: WormholeAddressInfo(index: 0, address: coldEncrypted.accountId, secretHex: ''),
      nullifierHex: '0x${'aa' * 32}',
    );
    final state = EncryptedAccountState(
      accountId: coldEncrypted.accountId,
      ownAddresses: {coldEncrypted.accountId},
      received: [utxo],
      spends: const {},
      utxos: [utxo],
      pendingChangeToken: BigInt.zero,
      nextIndex: 1,
      nextChangeIndex: 0,
    );
    final plan = selectWormholeInputs(utxos: [utxo], amountToken: wormholeTokenFromScaled(50));
    final container = ProviderContainer(
      overrides: [encryptedAccountServiceProvider(1).overrideWithValue(_FakeColdService(state))],
    );
    addTearDown(container.dispose);

    await container
        .read(encryptedSendControllerProvider.notifier)
        .start(account: coldEncrypted, plan: plan, amount: plan.amountToken, recipientAddress: 'qzDest');

    final result = container.read(encryptedSendControllerProvider);
    expect(result.phase, EncryptedSendPhase.failed);
    expect(result.errorMessage, contains('Offline QR exchange is required'));
  });
}
