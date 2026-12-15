import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/services/zk_qr_exchange.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:resonance_network_wallet/v2/screens/accounts/zk_exchange_screen.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// Pairs, syncs, extends, preloads mining payout checks, and resumes pending
/// payments for a cold-backed encrypted account.
class ZkWalletScreen extends ConsumerStatefulWidget {
  final Account? account;

  const ZkWalletScreen({super.key, this.account});

  static Future<void> open(BuildContext context, Account? account) =>
      Navigator.push<void>(context, MaterialPageRoute(builder: (_) => ZkWalletScreen(account: account)));

  @override
  ConsumerState<ZkWalletScreen> createState() => _ZkWalletScreenState();
}

class _ZkWalletScreenState extends ConsumerState<ZkWalletScreen> {
  bool _busy = false;
  int _selectedReceiveIndex = 0;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } on ClaimCancelled {
      quantusPrint('Offline exchange cancelled');
    } catch (e) {
      quantusPrint('Offline exchange stopped (${e.runtimeType})');
      if (mounted) context.showErrorToaster(message: ref.read(l10nProvider).zkError);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final page = await scanZkMessage(context, ref, ZkKind.view);
    if (page == null || !mounted) return;
    final added = await importZkViewingPage(ref, page, widget.account);
    if (mounted && widget.account == null) {
      await Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => ZkWalletScreen(account: added)));
    }
  }

  Future<void> _sync(ZkCoverage coverage, {String? address, int reserve = 20}) async {
    final ranges = coverage.plan(preload: address, reserve: reserve);
    final l10n = ref.read(l10nProvider);
    if (ranges.isEmpty) {
      context.showSuccessToaster(message: l10n.zkReserveEmpty);
      return;
    }
    final request = coverage.book.request(ranges);
    await syncZkNullifierPages(ref, widget.account!, request, (page, total) {
      if (!mounted) throw const ClaimCancelled();
      return page == 1
          ? ZkExchangeScreen.open(context, request)
          : scanZkMessage(context, ref, ZkKind.nullifiers, label: l10n.zkPage(page, total));
    });
  }

  Future<void> _resume(ZkReservation pending) async {
    final wallet = widget.account!.walletIndex;
    final service = ref.read(encryptedAccountServiceProvider(wallet));
    final dir = await CircuitManager.getCircuitDirectory();
    if (!mounted) return;
    await service.completeOffline(
      pending: pending,
      exchange: (request) => ZkExchangeScreen.open(context, request),
      circuitBinsDir: dir,
      isCancelled: () => !mounted,
      onTransactionSubmitted: (_) {
        if (mounted) context.showSuccessToaster(message: ref.read(l10nProvider).zkSent);
      },
    );
    if (mounted) ref.invalidate(encryptedStateProvider(wallet));
  }

  Future<void> _pickReceiveAddress(List<String> addresses) async {
    final text = context.themeTextV3;
    final colors = context.colorsV3;
    final picked = await BottomSheetContainer.show<int>(
      context,
      builder: (ctx) => BottomSheetContainer(
        title: ref.read(l10nProvider).zkReserve,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 360),
          child: ListView.builder(
            shrinkWrap: true,
            itemCount: addresses.length,
            itemBuilder: (_, i) => InkWell(
              onTap: () => Navigator.pop(ctx, i),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('#$i  ${addresses[i].shortenedCryptoAddress()}', style: text.dataAddress),
                    if (i == _selectedReceiveIndex) Icon(Icons.check, size: 18, color: colors.accentFlare),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (picked != null && mounted) setState(() => _selectedReceiveIndex = picked);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final current = widget.account;
    final status = current == null ? null : ref.watch(encryptedStateProvider(current.walletIndex));
    final state = status?.value;
    final coverage = state?.coverage;
    final book = coverage?.book;
    final receiveAddresses = book?.branches.first ?? const <String>[];
    final safeIndex = receiveAddresses.isEmpty ? 0 : _selectedReceiveIndex.clamp(0, receiveAddresses.length - 1);

    Widget button(String label, Future<void> Function() action) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: QuantusButton.simple(label: label, onTap: _busy ? null : () => _run(action)),
    );

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.zkTitle),
      mainContent: ListView(
        children: [
          if (_busy || status?.isLoading == true)
            const Padding(
              padding: EdgeInsets.only(bottom: 16),
              child: Center(child: Loader(size: 24)),
            ),
          if (current == null) ...[
            Text(l10n.zkImport, style: text.bodyLarge),
            const SizedBox(height: 16),
            button(l10n.commonContinue, _import),
          ] else if (status!.hasError) ...[
            Text(l10n.zkError, style: text.body),
            const SizedBox(height: 12),
            button(l10n.commonRetry, () async => ref.invalidate(encryptedStateProvider(current.walletIndex))),
          ] else if (state != null && coverage != null && book != null) ...[
            Text(zkNetworkLabel(book.genesis), style: text.headingRow),
            const SizedBox(height: 4),
            Text(book.account, style: text.dataAddress.copyWith(color: colors.textMuted)),
            const SizedBox(height: 20),
            Text(l10n.zkVerified, style: text.caption.copyWith(color: colors.textMuted)),
            const SizedBox(height: 4),
            Text(
              '${ref.watch(numberFormattingServiceProvider).formatBalance(state.availableToken, smartDecimals: AppConstants.decimals)} ${AppConstants.tokenSymbol}',
              style: text.amountRow,
            ),
            const SizedBox(height: 8),
            if (coverage.updating)
              Text(l10n.zkLag, style: text.caption.copyWith(color: colors.textMuted))
            else if (coverage.unchecked > 0)
              Text(l10n.zkMissing(coverage.unchecked), style: text.body)
            else
              Text(l10n.zkCurrent, style: text.body.copyWith(color: colors.textMuted)),
            if (coverage.low) ...[const SizedBox(height: 4), Text(l10n.zkRefill, style: text.body)],
            if (!coverage.updating && (coverage.unchecked > 0 || coverage.low)) ...[
              const SizedBox(height: 8),
              button(l10n.zkSync, () => _sync(coverage)),
            ],
            for (final pending in book.pending) ...[
              const SizedBox(height: 16),
              Text(l10n.zkPending, style: text.bodyEmphasis),
              const SizedBox(height: 4),
              Text(l10n.zkWarning, style: text.caption.copyWith(color: colors.textMuted)),
              if (pending.transaction != null) ...[
                const SizedBox(height: 4),
                Text(pending.transaction!, style: text.dataAddress),
              ],
              const SizedBox(height: 8),
              button(l10n.zkResume, () => _resume(pending)),
            ],
            const SizedBox(height: 20),
            Text(l10n.zkIndex(receiveAddresses.length), style: text.body.copyWith(color: colors.textMuted)),
            const SizedBox(height: 8),
            button(l10n.zkExtend, _import),
            if (receiveAddresses.isNotEmpty) ...[
              const SizedBox(height: 20),
              Text(l10n.zkReserve, style: text.headingRow),
              const SizedBox(height: 4),
              Text(l10n.zkReserveInfo, style: text.body.copyWith(color: colors.textMuted)),
              const SizedBox(height: 12),
              InkWell(
                borderRadius: context.radiusV3.smBorder,
                onTap: _busy ? null : () => _pickReceiveAddress(receiveAddresses),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: colors.bgSurface,
                    border: Border.all(color: colors.borderHairline),
                    borderRadius: context.radiusV3.smBorder,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '#$safeIndex  ${receiveAddresses[safeIndex].shortenedCryptoAddress()}',
                        style: text.dataAddress,
                      ),
                      Icon(Icons.chevron_right, color: colors.textMuted),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(receiveAddresses[safeIndex], style: text.dataAddress.copyWith(color: colors.textMuted)),
              const SizedBox(height: 8),
              for (final reserve in [20, 100])
                button(
                  l10n.zkPreload(reserve),
                  () => _sync(coverage, address: receiveAddresses[safeIndex], reserve: reserve),
                ),
            ],
            const SizedBox(height: 12),
            QuantusButton.simple(
              label: l10n.commonDone,
              variant: ButtonVariant.underline,
              onTap: () => Navigator.pop(context),
            ),
          ],
        ],
      ),
    );
  }
}
