import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// Shown when the user attempts to create, import, or restore a wallet on a
/// device without an OS passcode / screen lock. Re-checks on resume and pops
/// with `true` once a screen lock is detected.
class DeviceLockRequiredScreen extends ConsumerStatefulWidget {
  const DeviceLockRequiredScreen({super.key});

  /// Returns `true` if the device now has a screen lock (or no sealed store is
  /// configured), `false` if the user backed out without setting one.
  static Future<bool> ensureDeviceLock(BuildContext context, WidgetRef ref) async {
    final sealed = ref.read(sealedKeyStoreProvider);
    if (sealed == null) return true;
    try {
      if (await sealed.isAvailable()) return true;
    } catch (e) {
      quantusPrint('Checking device lock availability failed: $e');
    }
    if (!context.mounted) return false;
    final unlocked = await Navigator.of(
      context,
    ).push<bool>(MaterialPageRoute(builder: (_) => const DeviceLockRequiredScreen()));
    return unlocked ?? false;
  }

  @override
  ConsumerState<DeviceLockRequiredScreen> createState() => _DeviceLockRequiredScreenState();
}

class _DeviceLockRequiredScreenState extends ConsumerState<DeviceLockRequiredScreen> with WidgetsBindingObserver {
  bool _checking = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _checkAgain();
    }
  }

  Future<void> _checkAgain() async {
    if (_checking) return;
    final sealed = ref.read(sealedKeyStoreProvider);
    if (sealed == null) {
      if (mounted) Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
    });
    try {
      final available = await sealed.isAvailable();
      if (!mounted) return;
      if (available) {
        Navigator.of(context).pop(true);
        return;
      }
      setState(() => _checking = false);
    } catch (e) {
      quantusPrint('Re-checking device lock availability failed: $e');
      if (!mounted) return;
      setState(() {
        _checking = false;
        _error = ref.read(l10nProvider).sealedKeySecurityCheckError;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.sealedKeyLockRequiredTitle),
      mainContent: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Spacer(flex: 2),
          Center(child: Icon(Icons.lock_outline, size: 60, color: colors.semanticSand)),
          const SizedBox(height: 24),
          Text(
            l10n.sealedKeyLockRequiredTitle,
            style: text.titleHero.copyWith(color: colors.textContent),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 12),
          Text(
            l10n.sealedKeyLockRequiredBody,
            style: text.body.copyWith(color: colors.textMuted),
            textAlign: TextAlign.center,
          ),
          if (_error != null) ...[
            const SizedBox(height: 16),
            Text(
              _error!,
              style: text.caption.copyWith(color: colors.semanticEmber),
              textAlign: TextAlign.center,
            ),
          ],
          const Spacer(flex: 3),
        ],
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(
          label: l10n.sealedKeyCheckAgain,
          onTap: _checking ? null : _checkAgain,
          isLoading: _checking,
        ),
      ),
    );
  }
}
