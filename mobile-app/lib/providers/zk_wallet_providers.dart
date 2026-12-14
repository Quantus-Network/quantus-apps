import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/account_utils.dart';

final zkBusyProvider = StateProvider.autoDispose<bool>((ref) => false);
final zkReceiveProvider = StateProvider.autoDispose.family<int, String>((ref, account) => 0);
final zkFramesProvider = Provider.autoDispose.family<List<String>, ZkMessage>(
  (ref, m) => encodeUrForQr(data: m.encode(), maxFragmentLength: 300),
);
final zkPaymentProvider = FutureProvider.autoDispose.family<OfflineReview, ZkMessage>((ref, m) async {
  try {
    return await reviewOfflinePayment(body: m.body);
  } catch (e) {
    quantusPrint('Invalid payment request (${e.runtimeType})');
    rethrow;
  }
}, retry: (_, _) => null);

Future<Account> importZkPage(WidgetRef ref, ZkMessage page, Account? existing) async {
  final store = ref.read(settingsServiceProvider);
  if (existing != null) {
    await ref
        .read(encryptedAccountServiceProvider(existing.walletIndex))
        .updateBook(existing.accountId, (book) => book.addPage(page));
    if (ref.context.mounted) ref.invalidate(encryptedStateProvider(existing.walletIndex));
    return existing;
  }
  final book = ZkBook(page.genesis, page.account)..addPage(page);
  final name = ref.read(l10nProvider).createAccountEncryptedDefaultName;
  await ref.read(wormholeUtxoServiceProvider).checkNetwork(book.genesis);
  final slot = nextWalletIndex(await store.getAccounts());
  final account = Account(
    walletIndex: slot,
    index: AppConstants.encryptedAccountIndex,
    accountId: book.account,
    name: name,
    accountType: AccountType.encrypted,
    coldGenesis: book.genesis,
  );
  if (!ref.context.mounted) throw const ClaimCancelled();
  await store.pairViewingBook(account, book);
  if (ref.context.mounted) {
    invalidateAccountProviders(ref);
    ref.invalidate(encryptedAccountServiceProvider(slot));
    ref.invalidate(encryptedStateProvider(slot));
  }
  return account;
}

Future<void> syncZkPages(
  WidgetRef ref,
  Account account,
  ZkMessage request,
  Future<ZkMessage?> Function(int page, int total) scan,
) async {
  final service = ref.read(encryptedAccountServiceProvider(account.walletIndex));
  final count = request.ranges().fold<int>(0, (sum, r) => sum + r.count);
  final total = (count + ZkMessage.pageSize - 1) ~/ ZkMessage.pageSize;
  for (int page = 1; page <= total; page++) {
    final reply = await scan(page, total);
    if (reply == null) return;
    await service.updateBook(account.accountId, (book) {
      final result = book.addReply(request, reply);
      zkCheck(result.page == page && result.total == total, 'Unexpected reply page');
    });
    if (!ref.context.mounted) return;
    ref.invalidate(encryptedStateProvider(account.walletIndex));
  }
}
