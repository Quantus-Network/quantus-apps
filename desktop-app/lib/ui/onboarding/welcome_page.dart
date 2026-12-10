import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/windows_hello_ready_provider.dart';
import 'package:quantus_desktop_wallet/services/external_links.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_button.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/wave_page.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// The first page on a device with no wallet: create one or import one, over
/// the website's moving wave field.
///
/// On a Windows PC without Windows Hello, which seals the recovery phrase,
/// it says how to set it up instead, and offers no wallet until it is.
class WelcomePage extends ConsumerWidget {
  const WelcomePage({
    super.key,
    required this.isCreating,
    required this.error,
    required this.onCreateWallet,
    required this.onImportWallet,
  });

  /// Where Windows Settings lets the person add a PIN.
  static final signInOptionsUrl = Uri.parse('ms-settings:signinoptions');

  /// Whether a wallet is being created right now.
  final bool isCreating;

  /// Why the last attempt to create a wallet failed, if it did.
  final String? error;
  final VoidCallback onCreateWallet;
  final VoidCallback onImportWallet;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final ready = ref.watch(windowsHelloReadyProvider);
    final title = '${l10n.desktopWelcomeTitleLine1}\n${l10n.desktopWelcomeTitleLine2}';

    if (ready case AsyncData(value: false) || AsyncError()) {
      return WavePage(
        eyebrow: l10n.desktopWelcomeEyebrow,
        title: title,
        body: l10n.desktopWindowsHelloNeededBody,
        actions: [
          OnboardingButton(
            label: l10n.desktopWindowsHelloOpenSignInOptions,
            onTap: () => unawaited(ref.read(openExternalUrlProvider)(signInOptionsUrl)),
          ),
          OnboardingButton(
            label: l10n.desktopWindowsHelloCheckAgain,
            onTap: () => unawaited(ref.read(windowsHelloReadyProvider.notifier).checkAgain()),
            isSecondary: true,
          ),
        ],
        error: ready.error?.toString(),
      );
    }

    // Until the first answer comes, no wallet is offered.
    final isChecking = !ready.hasValue;
    return WavePage(
      eyebrow: l10n.desktopWelcomeEyebrow,
      title: title,
      body: l10n.desktopWelcomeBody,
      actions: [
        OnboardingButton(
          label: l10n.welcomeCreateNewWallet,
          onTap: onCreateWallet,
          isLoading: isCreating,
          isDisabled: isChecking,
        ),
        OnboardingButton(
          label: l10n.welcomeImportWallet,
          onTap: onImportWallet,
          isSecondary: true,
          isDisabled: isCreating || isChecking,
        ),
      ],
      error: error,
    );
  }
}
