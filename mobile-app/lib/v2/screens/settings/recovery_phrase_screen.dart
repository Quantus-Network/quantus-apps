import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/shared/constants/e2e_keys.dart';
import 'package:resonance_network_wallet/v2/components/recovery_phrase_body.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/models/backup_simulation.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/recovery_phrase.dart';

final _wordsProvider = FutureProvider.autoDispose.family<List<String>, int>((ref, index) async {
  try {
    final phrase = await ref.read(settingsServiceProvider).getMnemonic(index);
    if (phrase == null || phrase.trim().isEmpty) throw StateError('Missing seed phrase');
    return recoveryPhraseWords(phrase);
  } catch (error) {
    quantusPrint('Reading the seed phrase failed: ${error.runtimeType}');
    rethrow;
  }
}, retry: (_, _) => null);

class RecoveryPhraseScreen extends ConsumerStatefulWidget {
  const RecoveryPhraseScreen({super.key, this.walletIndex = 0, this.prompt, this.revealedPhrase});

  final int walletIndex;
  final BackupPrompt? prompt;

  /// Pre-released phrase from the sealed store so this screen does not read
  /// `FlutterSecureStorage` or prompt again.
  final String? revealedPhrase;

  @override
  ConsumerState<RecoveryPhraseScreen> createState() => _RecoveryPhraseScreenState();
}

class _RecoveryPhraseScreenState extends ConsumerState<RecoveryPhraseScreen> with WidgetsBindingObserver {
  bool _maskedForLifecycle = false;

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
    final reminder = widget.prompt;
    final wallet = reminder == null ? null : ref.watch(backupLabelProvider(reminder));
    final title = wallet ?? l10n.settingsRecoveryPhraseTitle;
    final simulated = kDebugMode && reminder?.simulated == true;
    final revealed = widget.revealedPhrase;
    final words = simulated
        ? AsyncData(BackupSimulation.words)
        : revealed != null
        ? AsyncData(recoveryPhraseWords(revealed))
        : ref.watch(_wordsProvider(widget.walletIndex));

    return KeyedSubtree(
      key: const Key(E2EKeys.recoveryPhraseScreen),
      child: words.when(
        loading: () => ScaffoldBase(
          appBar: V2AppBar(title: title),
          mainContent: const Center(child: Loader()),
        ),
        error: (_, _) => ScaffoldBase(
          appBar: V2AppBar(title: title),
          mainContent: Center(child: Text(l10n.desktopRecoveryPhraseUnreadable, style: context.themeTextV3.body)),
        ),
        data: (words) {
          final respond = backupResponder(ref.read, widget.walletIndex, simulated: simulated);
          return RecoveryPhraseBody(
            appBarTitle: title,
            words: _maskedForLifecycle ? const [] : words,
            simulated: simulated,
            primaryButtonLabel: l10n.settingsRecoveryPhraseDone,
            onPrimary: () => Navigator.of(context).pop(),
            onPhraseExposed: () async {
              final saved = await respond(BackupAction.confirm);
              if (!saved && context.mounted) context.showErrorToaster(message: l10n.backupSaveFailed);
            },
          );
        },
      ),
    );
  }
}
