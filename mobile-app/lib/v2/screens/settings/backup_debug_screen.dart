import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:resonance_network_wallet/v2/screens/home/backup_reminder_banner.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';
import 'package:wallet_core/ui/components/backup_debug_panel.dart';

class BackupDebugScreen extends ConsumerWidget {
  const BackupDebugScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return ScaffoldBase(
      appBar: const V2AppBar(title: BackupDebugPanel.title),
      mainContent: SingleChildScrollView(
        child: BackupDebugPanel(
          simulation: ref.watch(backupHarnessProvider),
          preview: (prompt) => BackupReminderBanner(prompt: prompt),
        ),
      ),
    );
  }
}
