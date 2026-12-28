import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/shared/utils/share_utils.dart';
import 'package:resonance_network_wallet/v2/components/copyable_data_item.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:resonance_network_wallet/v2/components/share_account_button.dart';
import 'package:resonance_network_wallet/v2/components/split_card.dart';

/// Inner hash of the encrypted account's current receive address: the value a
/// miner passes as `--rewards-inner-hash` so block rewards land on this account.
class InnerHashScreen extends ConsumerStatefulWidget {
  const InnerHashScreen({super.key, required this.walletIndex});

  final int walletIndex;

  @override
  ConsumerState<InnerHashScreen> createState() => _InnerHashScreenState();
}

class _InnerHashScreenState extends ConsumerState<InnerHashScreen> {
  String? _innerHash;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final innerHash = await ref
          .read(encryptedAccountServiceProvider(widget.walletIndex))
          .receiveInnerHash(prompt: ref.read(l10nProvider).innerHashTitle);
      if (mounted) setState(() => _innerHash = innerHash);
    } on SealedKeyError catch (e) {
      if (e.failure == SealedKeyFailure.cancelled) {
        if (mounted) Navigator.of(context).pop();
        return;
      }
      quantusPrint('[InnerHashScreen] sealed key error: ${e.failure.name}: ${e.detail}');
      if (mounted) context.showErrorToaster(message: ref.read(l10nProvider).innerHashLoadError);
    } catch (e, st) {
      quantusPrint('[InnerHashScreen] load failed: $e\n$st');
      if (mounted) context.showErrorToaster(message: ref.read(l10nProvider).innerHashLoadError);
    }
  }

  void _share() {
    final innerHash = _innerHash;
    if (innerHash == null) return;
    shareText(context, innerHash);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.innerHashTitle),
      mainContent: SplitCard.single(
        child: CopyableDataItem(
          label: l10n.innerHashLabel,
          value: _innerHash ?? l10n.commonLoading,
          copiedMessage: l10n.innerHashCopied,
          enabled: _innerHash != null,
        ),
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: ShareAccountButton(onTap: _share, isDisabled: _innerHash == null),
      ),
    );
  }
}
