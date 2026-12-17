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
    if (phrase == null || phrase.trim().isEmpty) throw StateError('Missing recovery phrase');
    return recoveryPhraseWords(phrase);
  } catch (error) {
    quantusPrint('Reading the recovery phrase failed: ${error.runtimeType}');
    rethrow;
  }
}, retry: (_, _) => null);

class RecoveryPhraseScreen extends ConsumerWidget {
  const RecoveryPhraseScreen({super.key, this.walletIndex = 0, this.prompt});

  final int walletIndex;
  final BackupPrompt? prompt;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final reminder = prompt;
    final wallet = reminder == null ? null : ref.watch(backupLabelProvider(reminder));
    final title = wallet ?? l10n.settingsRecoveryPhraseTitle;
    final simulated = kDebugMode && reminder?.simulated == true;
    final words = simulated ? AsyncData(BackupSimulation.words) : ref.watch(_wordsProvider(walletIndex));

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
          final respond = backupResponder(ref.read, walletIndex, simulated: simulated);
          return RecoveryPhraseBody(
            appBarTitle: title,
            words: words,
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
