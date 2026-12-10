import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wallet_core/models/app_locale.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/providers/encrypted_account_renames_provider.dart';
import 'package:resonance_network_wallet/v2/screens/settings/settings_picker_screen.dart';

class LanguagePickerScreenV2 extends ConsumerWidget {
  const LanguagePickerScreenV2({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final selected = ref.watch(selectedAppLocaleProvider);

    return SettingsPickerScreen<AppLocale>(
      title: l10n.settingsLanguageTitle,
      searchHint: l10n.settingsLanguageSearchHint,
      emptyMessage: l10n.settingsLanguageNoMatch,
      items: AppLocale.values,
      selected: selected,
      labelBuilder: (locale) => locale.displayName,
      filter: (locale, query) {
        return locale.displayName.toLowerCase().contains(query) || locale.languageCode.toLowerCase().contains(query);
      },
      onSelect: (locale) => selectAppLocale(ref, locale, inQueue: ref.read(encryptedAccountRenamesProvider).run),
      errorMessageBuilder: l10n.settingsLanguageError,
    );
  }
}
