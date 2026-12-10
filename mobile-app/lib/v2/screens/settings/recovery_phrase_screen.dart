import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/shared/constants/e2e_keys.dart';
import 'package:resonance_network_wallet/v2/components/recovery_phrase_body.dart';

class RecoveryPhraseScreen extends ConsumerStatefulWidget {
  const RecoveryPhraseScreen({super.key, this.walletIndex = 0, this.revealedPhrase});

  final int walletIndex;

  /// Pre-released phrase from the sealed store so this screen does not read
  /// `FlutterSecureStorage` or prompt again.
  final String? revealedPhrase;

  @override
  ConsumerState<RecoveryPhraseScreen> createState() => _RecoveryPhraseScreenState();
}

class _RecoveryPhraseScreenState extends ConsumerState<RecoveryPhraseScreen> with WidgetsBindingObserver {
  final _settingsService = SettingsService();
  List<String> _words = [];
  bool _maskedForLifecycle = false;

  void _loadMnemonic() async {
    final revealed = widget.revealedPhrase;
    if (revealed != null) {
      setState(() => _words = revealed.split(' '));
      return;
    }
    final mnemonic = await _settingsService.getMnemonic(widget.walletIndex);
    if (mnemonic != null && mounted) {
      setState(() {
        _words = mnemonic.split(' ');
      });
    }
  }

  void _onPhraseExposed() {
    _settingsService.setRecoveryPhraseViewed(widget.walletIndex);
    ref.invalidate(recoveryPhraseViewedProvider(widget.walletIndex));
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadMnemonic();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive && !_maskedForLifecycle) {
      setState(() => _maskedForLifecycle = true);
    } else if (state == AppLifecycleState.resumed && _maskedForLifecycle) {
      setState(() => _maskedForLifecycle = false);
    } else if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) {
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);

    return KeyedSubtree(
      key: const Key(E2EKeys.recoveryPhraseScreen),
      child: RecoveryPhraseBody(
        appBarTitle: l10n.settingsRecoveryPhraseTitle,
        words: _maskedForLifecycle ? const [] : _words,
        primaryButtonLabel: l10n.settingsRecoveryPhraseDone,
        onPrimary: () => Navigator.of(context).pop(),
        onPhraseExposed: _onPhraseExposed,
      ),
    );
  }
}
