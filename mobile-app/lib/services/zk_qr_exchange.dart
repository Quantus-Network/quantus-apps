import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/scanner_labels_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/account_utils.dart';

/// Opens the shared animated QR scanner for a [ZkMessage] of [kind] and, for
/// viewing/nullifier messages, prompts the user to verify the fingerprint.
Future<ZkMessage?> scanZkMessage(BuildContext context, WidgetRef ref, ZkKind kind, {String? label}) async {
  final l10n = ref.read(l10nProvider);
  final message = await Navigator.push<ZkMessage>(
    context,
    MaterialPageRoute(
      builder: (ctx) => AnimatedQrScanner(
        labels: ref.read(scannerLabelsProvider),
        progressLabel: label ?? l10n.zkTitle,
        caption: Text(label ?? (kind == ZkKind.view ? l10n.zkImport : l10n.zkScan), style: ctx.themeTextV3.body),
        onComplete: (bytes) async {
          final msg = ZkMessage.decode(bytes);
          zkCheck(msg.kind == kind, 'Wrong QR type');
          if (ctx.mounted) Navigator.pop(ctx, msg);
        },
        onError: (e) {
          quantusPrint('Rejected ZK QR (${e.runtimeType})');
          if (ctx.mounted) ctx.showErrorToaster(message: l10n.zkError);
        },
      ),
    ),
  );
  if (message == null || !context.mounted || kind == ZkKind.proof) return message;
  final approved = await showConfirmActionSheet(
    context,
    title: message.fingerprint,
    message: '${l10n.zkPrivacy}\n\n${zkNetworkLabel(message.genesis)}\n${message.account}',
    confirmLabel: l10n.zkCompare,
    cancelLabel: l10n.commonCancel,
  );
  return approved ? message : null;
}

/// Pairs a new cold-backed encrypted account or extends an existing one with
/// the next viewing page.
Future<Account> importZkViewingPage(WidgetRef ref, ZkMessage page, Account? existing) async {
  if (existing != null) {
    await ref
        .read(encryptedAccountServiceProvider(existing.walletIndex))
        .updateViewingBook(existing.accountId, (book) => book.addPage(page));
    if (ref.context.mounted) ref.invalidate(encryptedStateProvider(existing.walletIndex));
    return existing;
  }

  final book = ZkBook(page.genesis, page.account)..addPage(page);
  final name = ref.read(l10nProvider).createAccountEncryptedDefaultName;
  await ref.read(wormholeUtxoServiceProvider).checkNetwork(book.genesis);
  final store = ref.read(settingsServiceProvider);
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
  await ref.read(accountsServiceProvider).pairViewingAccount(account, book);
  if (ref.context.mounted) {
    invalidateAccountProviders(ref);
    ref.invalidate(encryptedAccountServiceProvider(slot));
    ref.invalidate(encryptedStateProvider(slot));
  }
  return account;
}

/// Scans every reply page for a frozen nullifier sync [request], atomically
/// persisting each validated page as it arrives.
Future<void> syncZkNullifierPages(
  WidgetRef ref,
  Account account,
  ZkMessage request,
  Future<ZkMessage?> Function(int page, int total) scan,
) async {
  final service = ref.read(encryptedAccountServiceProvider(account.walletIndex));
  final total = request.syncPageCount;
  for (int page = 1; page <= total; page++) {
    final reply = await scan(page, total);
    if (reply == null) return;
    await service.updateViewingBook(account.accountId, (book) {
      final result = book.addReply(request, reply);
      zkCheck(result.page == page && result.total == total, 'Unexpected reply page');
    });
    if (!ref.context.mounted) return;
    ref.invalidate(encryptedStateProvider(account.walletIndex));
  }
}
