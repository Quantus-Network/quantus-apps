import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/services/sealed_key_migration_service.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// One-time startup migration that moves existing `FlutterSecureStorage`
/// recovery phrases into the Rust hardware-backed sealed store, verifying
/// read-back via OS user presence before deleting the legacy entries.
class MigrateSealedKeyScreen extends ConsumerStatefulWidget {
  const MigrateSealedKeyScreen({super.key, required this.walletIndices, required this.onComplete});

  final List<int> walletIndices;
  final VoidCallback onComplete;

  @override
  ConsumerState<MigrateSealedKeyScreen> createState() => _MigrateSealedKeyScreenState();
}

class _MigrateSealedKeyScreenState extends ConsumerState<MigrateSealedKeyScreen> with WidgetsBindingObserver {
  final _migration = const SealedKeyMigrationService();

  bool? _sealAvailable;
  bool _checking = true;
  bool _migrating = false;
  String? _statusMessage;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _checkAvailability();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final prompting = ref.read(sealedKeyStoreProvider)?.promptInProgress ?? false;
    if (state == AppLifecycleState.resumed && !prompting && !_migrating) {
      _checkAvailability();
    }
  }

  Future<void> _checkAvailability() async {
    final sealed = ref.read(sealedKeyStoreProvider);
    if (sealed == null) {
      widget.onComplete();
      return;
    }
    setState(() {
      _checking = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      final available = await sealed.isAvailable();
      if (!mounted) return;
      setState(() {
        _sealAvailable = available;
        _checking = false;
      });
    } catch (e) {
      quantusPrint('[MigrateSealedKey] availability check failed: $e');
      if (!mounted) return;
      setState(() {
        _sealAvailable = null;
        _checking = false;
        _statusMessage = ref.read(l10nProvider).sealedKeySecurityCheckError;
        _isError = true;
      });
    }
  }

  Future<void> _migrate() async {
    if (_migrating) return;
    final l10n = ref.read(l10nProvider);
    final settings = ref.read(settingsServiceProvider);
    setState(() {
      _migrating = true;
      _statusMessage = null;
      _isError = false;
    });
    try {
      final remaining = await _migration.walletsNeedingMigration(settings);
      final backfillEncrypted = ref.read(remoteConfigProvider).enableEncryptedAccount;
      final accountsService = ref.read(accountsServiceProvider);
      for (final walletIndex in remaining) {
        await _migration.migrateWallet(
          settings: settings,
          encryptedServiceFor: (idx) => ref.read(encryptedAccountServiceProvider(idx)),
          walletIndex: walletIndex,
          confirmPrompt: l10n.sealedKeyMigrateConfirmPrompt,
          accountsService: backfillEncrypted ? accountsService : null,
          encryptedAccountName: backfillEncrypted ? l10n.createAccountEncryptedDefaultName : null,
        );
      }
      if (!mounted) return;
      if (backfillEncrypted) {
        ref.invalidate(accountsProvider);
      }
      widget.onComplete();
    } on SealedKeyError catch (e) {
      if (!mounted) return;
      if (e.failure == SealedKeyFailure.cancelled || e.failure == SealedKeyFailure.notRecognised) {
        setState(() {
          _migrating = false;
          _statusMessage = l10n.sealedKeyMigrateCancelled;
          _isError = false;
        });
        return;
      }
      if (e.failure == SealedKeyFailure.unavailable) {
        setState(() {
          _migrating = false;
          _sealAvailable = false;
        });
        return;
      }
      quantusPrint('[MigrateSealedKey] sealed error: ${e.failure.name}: ${e.detail}');
      setState(() {
        _migrating = false;
        _statusMessage = l10n.sealedKeyMigrateFailed;
        _isError = true;
      });
    } catch (e, st) {
      quantusPrint('[MigrateSealedKey] failed: $e\n$st');
      if (!mounted) return;
      setState(() {
        _migrating = false;
        _statusMessage = l10n.sealedKeyMigrateFailed;
        _isError = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    final lockMissing = _sealAvailable == false;
    final lookupFailed = !_checking && _sealAvailable == null;
    final needsCheckAgain = lockMissing || lookupFailed;

    return ScaffoldBase(
      appBar: V2AppBar(title: l10n.sealedKeyMigrateAppBarTitle, showBackButton: false),
      mainContent: _checking && _sealAvailable == null
          ? const Center(child: Loader())
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Spacer(flex: 2),
                Center(
                  child: Icon(
                    needsCheckAgain ? Icons.warning_amber_outlined : Icons.verified_user_outlined,
                    size: 60,
                    color: needsCheckAgain ? colors.semanticSand : colors.accentFlare,
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  lockMissing ? l10n.sealedKeyLockRequiredTitle : l10n.sealedKeyMigrateTitle,
                  style: text.titleHero.copyWith(color: colors.textContent),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                Text(
                  lockMissing ? l10n.sealedKeyLockRequiredBody : l10n.sealedKeyMigrateBody,
                  style: text.body.copyWith(color: colors.textMuted),
                  textAlign: TextAlign.center,
                ),
                if (_statusMessage != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    _statusMessage!,
                    style: text.caption.copyWith(color: _isError ? colors.semanticEmber : colors.textMuted),
                    textAlign: TextAlign.center,
                  ),
                ],
                const Spacer(flex: 3),
              ],
            ),
      bottomContent: _checking && _sealAvailable == null
          ? null
          : ScaffoldBaseBottomContent(
              child: QuantusButton.simple(
                label: needsCheckAgain ? l10n.sealedKeyCheckAgain : l10n.commonContinue,
                isLoading: _migrating || _checking,
                onTap: (_migrating || _checking)
                    ? null
                    : needsCheckAgain
                    ? _checkAvailability
                    : _migrate,
              ),
            ),
    );
  }
}
