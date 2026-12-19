import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/utils/multisig_local_signers.dart';

const _main = Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'qzMain');
const _savings = Account(walletIndex: 0, index: 1, name: 'Savings', accountId: 'qzSavings');
const _vault = Account(
  walletIndex: 1,
  index: 0,
  name: 'Vault',
  accountId: 'qzVault',
  accountType: AccountType.keystone,
);
const _watched = Account(
  walletIndex: 2,
  index: 0,
  name: 'Watched',
  accountId: 'qzWatched',
  accountType: AccountType.external,
);
const _encrypted = Account(
  walletIndex: 0,
  index: 0,
  name: 'Encrypted',
  accountId: 'qzEncrypted',
  accountType: AccountType.encrypted,
);

MultisigAccount _multisig(List<String> signers, {required String member}) => MultisigAccount(
  name: 'Team',
  accountId: 'qzTeam',
  signers: signers,
  threshold: 2,
  nonce: BigInt.zero,
  myMemberAccountId: member,
);

void main() {
  group('proposersFor', () {
    test('lists the member first, then its other signers here in the wallet\'s order', () {
      final multisig = _multisig(['qzVault', 'qzOther', 'qzSavings', 'qzMain'], member: 'qzSavings');

      expect(proposersFor(multisig, const [_main, _savings, _vault]).map((a) => a.accountId), [
        'qzSavings',
        'qzMain',
        'qzVault',
      ]);
    });

    test('leaves out an account that is no signer, and a signer whose key cannot sign a proposal', () {
      final multisig = _multisig(['qzMain', 'qzWatched', 'qzEncrypted'], member: 'qzMain');

      expect(proposersFor(multisig, const [_main, _savings, _watched, _encrypted]), [_main]);
    });

    test('with the member gone, lists the other signers here', () {
      final multisig = _multisig(['qzGone', 'qzSavings'], member: 'qzGone');

      expect(proposersFor(multisig, const [_main, _savings]), [_savings]);
    });

    test('is empty once the last signer has left the wallet', () {
      final multisig = _multisig(['qzVault', 'qzOther'], member: 'qzVault');

      expect(proposersFor(multisig, const [_main, _savings]), isEmpty);
      expect(proposersFor(multisig, const []), isEmpty);
    });
  });
}
