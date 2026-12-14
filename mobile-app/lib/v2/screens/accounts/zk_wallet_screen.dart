import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/providers/zk_wallet_providers.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/zk_exchange_screen.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

bool _needsPage(EncryptedAccountState state) {
  final branches = state.coverage!.book.branches;
  return branches.first.length - state.nextIndex <= 5 || branches.last.length - state.nextChangeIndex <= 5;
}

class ZkSyncBanner extends ConsumerWidget {
  final Account account;
  const ZkSyncBanner({super.key, required this.account});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = ref.watch(l10nProvider);
    final result = ref.watch(encryptedStateProvider(account.walletIndex));
    final state = result.value;
    final coverage = state?.coverage;
    final message = switch (coverage) {
      _ when result.hasError => l.zkError,
      null => null,
      _ when coverage.unchecked > 0 => l.zkMissing(coverage.unchecked),
      _ when coverage.book.pending.isNotEmpty => l.zkPending,
      _ when _needsPage(state!) => l.zkExtend,
      _ when coverage.low => l.zkRefill,
      _ when coverage.updating => l.zkLag,
      _ => null,
    };
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: InkWell(
        onTap: () => ZkWalletScreen.open(context, account),
        child: QuantusBanner(tone: BannerTone.ember, label: l.zkSync, message: message),
      ),
    );
  }
}

class ZkWalletScreen extends ConsumerWidget {
  final Account? account;
  const ZkWalletScreen({super.key, this.account});

  static Future<void> open(BuildContext context, Account? account) =>
      Navigator.push<void>(context, MaterialPageRoute(builder: (_) => ZkWalletScreen(account: account)));

  Future<void> _run(BuildContext context, WidgetRef ref, Future<void> Function() action) async {
    final busy = ref.read(zkBusyProvider.notifier);
    if (busy.state) return;
    busy.state = true;
    try {
      await action();
    } on ClaimCancelled {
      quantusPrint('Offline exchange cancelled');
    } catch (e) {
      quantusPrint('Offline exchange stopped (${e.runtimeType})');
      if (context.mounted) context.showErrorToaster(message: ref.read(l10nProvider).zkError);
    } finally {
      if (context.mounted) busy.state = false;
    }
  }

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final page = await scanZk(context, ref, ZkKind.view);
    if (page == null || !context.mounted) return;
    final added = await importZkPage(ref, page, account);
    if (context.mounted && account == null) {
      ref.read(zkBusyProvider.notifier).state = false;
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ZkWalletScreen(account: added)));
    }
  }

  Future<void> _sync(
    BuildContext context,
    WidgetRef ref,
    ZkCoverage coverage, {
    String? address,
    int reserve = 20,
  }) async {
    final ranges = coverage.plan(preload: address, reserve: reserve);
    final l = ref.read(l10nProvider);
    if (ranges.isEmpty) {
      context.showSuccessToaster(message: l.zkReserveEmpty);
      return;
    }
    final request = coverage.book.request(ranges);
    await syncZkPages(ref, account!, request, (page, total) {
      if (!context.mounted) throw const ClaimCancelled();
      return page == 1
          ? ZkExchangeScreen.open(context, request)
          : scanZk(context, ref, ZkKind.nullifiers, label: l.zkPage(page, total));
    });
  }

  Future<void> _resume(BuildContext context, WidgetRef ref, ZkReservation p) async {
    final wallet = account!.walletIndex;
    final service = ref.read(encryptedAccountServiceProvider(wallet));
    final dir = await CircuitManager.getCircuitDirectory();
    if (!context.mounted) return;
    await service.completeOffline(
      p,
      (request) => ZkExchangeScreen.open(context, request),
      dir,
      () => !context.mounted,
      (_) {
        if (context.mounted) context.showSuccessToaster(message: ref.read(l10nProvider).zkSent);
      },
    );
    if (context.mounted) ref.invalidate(encryptedStateProvider(wallet));
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = ref.watch(l10nProvider);
    final text = context.themeTextV3;
    final busy = ref.watch(zkBusyProvider);
    final current = account;
    final status = current == null ? null : ref.watch(encryptedStateProvider(current.walletIndex));
    final state = status?.value;
    final coverage = state?.coverage;
    final book = coverage?.book;
    final index = current == null ? 0 : ref.watch(zkReceiveProvider(current.accountId));
    Widget button(String label, Future<void> Function() action) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: QuantusButton.simple(label: label, onTap: busy ? null : () => _run(context, ref, action)),
    );
    return ScaffoldBase(
      appBar: V2AppBar(title: l.zkTitle),
      mainContent: ListView(
        children: [
          if (busy || status?.isLoading == true) const Center(child: Loader(size: 24)),
          if (current == null) ...[
            Text(l.zkImport, style: text.bodyLarge),
            button(l.commonContinue, () => _import(context, ref)),
          ] else if (status!.hasError) ...[
            Text(l.zkError, style: text.body),
            button(l.commonRetry, () async => ref.invalidate(encryptedStateProvider(current.walletIndex))),
          ] else if (state != null && coverage != null && book != null) ...[
            Text(knownNetworks[book.genesis]!, style: text.headingRow),
            Text(book.account, style: text.dataAddress),
            const SizedBox(height: 20),
            Text(l.zkVerified, style: text.caption),
            Text(
              '${ref.watch(numberFormattingServiceProvider).formatBalance(state.availableToken)} ${AppConstants.tokenSymbol}',
              style: text.amountRow,
            ),
            if (coverage.updating) Text(l.zkLag, style: text.caption),
            if (coverage.unchecked > 0)
              Text(l.zkMissing(coverage.unchecked), style: text.body)
            else if (!coverage.updating)
              Text(l.zkCurrent, style: text.body),
            if (coverage.low) Text(l.zkRefill, style: text.body),
            if (coverage.unchecked > 0 || coverage.low) button(l.zkSync, () => _sync(context, ref, coverage)),
            for (final pending in book.pending) ...[
              Text(l.zkPending, style: text.bodyEmphasis),
              Text(l.zkWarning, style: text.caption),
              if (pending.transaction == null)
                button(l.zkResume, () => _resume(context, ref, pending))
              else
                Text(pending.transaction!, style: text.dataAddress),
            ],
            const SizedBox(height: 16),
            Text(l.zkIndex(book.branches.first.length), style: text.body),
            button(l.zkExtend, () => _import(context, ref)),
            const SizedBox(height: 16),
            Text(l.zkReserve, style: text.headingRow),
            Text(l.zkReserveInfo, style: text.body),
            DropdownButton<int>(
              value: index,
              isExpanded: true,
              items: [
                for (final (i, address) in book.branches.first.indexed)
                  DropdownMenuItem(
                    value: i,
                    child: Text('#$i  ${address.shortenedCryptoAddress()}', style: text.dataAddress),
                  ),
              ],
              onChanged: (i) {
                if (i != null) ref.read(zkReceiveProvider(current.accountId).notifier).state = i;
              },
            ),
            Text(book.branches.first[index], style: text.dataAddress),
            for (final reserve in [20, 100])
              button(
                l.zkPreload(reserve),
                () => _sync(context, ref, coverage, address: book.branches.first[index], reserve: reserve),
              ),
            QuantusButton.simple(
              label: l.commonDone,
              variant: ButtonVariant.underline,
              onTap: () => Navigator.pop(context),
            ),
          ],
        ],
      ),
    );
  }
}
