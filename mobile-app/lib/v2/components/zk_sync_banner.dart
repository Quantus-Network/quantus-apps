import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/screens/accounts/zk_wallet_screen.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

bool _needsMoreAddresses(EncryptedAccountState state) {
  final branches = state.coverage!.book.branches;
  return branches.first.length - state.nextIndex <= 5 || branches.last.length - state.nextChangeIndex <= 5;
}

/// Persistent banner for cold-backed encrypted accounts surfacing indexer lag,
/// unchecked deposits, pending offline batches, address exhaustion, and refill
/// hints without opening the camera automatically.
class ZkSyncBanner extends ConsumerWidget {
  final Account account;

  const ZkSyncBanner({super.key, required this.account});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final result = ref.watch(encryptedStateProvider(account.walletIndex));
    final state = result.value;
    final coverage = state?.coverage;
    final message = switch (coverage) {
      _ when result.hasError => l10n.zkError,
      null => null,
      // Wait for indexer catch-up before declaring missing-nullifier gaps.
      _ when coverage.updating => l10n.zkLag,
      _ when coverage.unchecked > 0 => l10n.zkMissing(coverage.unchecked),
      _ when coverage.book.pending.isNotEmpty => l10n.zkPending,
      _ when _needsMoreAddresses(state!) => l10n.zkExtend,
      _ when coverage.low => l10n.zkRefill,
      _ => null,
    };
    if (message == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: InkWell(
        borderRadius: context.radiusV3.smBorder,
        onTap: () => ZkWalletScreen.open(context, account),
        child: QuantusBanner(tone: BannerTone.ember, label: l10n.zkSync, message: message),
      ),
    );
  }
}
