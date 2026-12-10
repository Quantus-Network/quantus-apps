import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/onboarding_button.dart';
import 'package:quantus_desktop_wallet/ui/onboarding/wave_page.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// What the window shows when Windows Hello was cancelled at start: the
/// wallet is there, but its recovery phrase stays sealed until Windows Hello
/// lets it out. [onUnlock] asks Windows Hello again; [onQuit] quits.
class WalletLockedPage extends ConsumerStatefulWidget {
  const WalletLockedPage({super.key, required this.onUnlock, required this.onQuit});

  final Future<void> Function() onUnlock;
  final VoidCallback onQuit;

  @override
  ConsumerState<WalletLockedPage> createState() => _WalletLockedPageState();
}

class _WalletLockedPageState extends ConsumerState<WalletLockedPage> {
  bool _isUnlocking = false;

  Future<void> _unlock() async {
    if (_isUnlocking) return;
    setState(() => _isUnlocking = true);
    try {
      await widget.onUnlock();
    } finally {
      if (mounted) setState(() => _isUnlocking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);

    return WavePage(
      eyebrow: l10n.desktopWalletLockedEyebrow,
      title: l10n.desktopWalletLockedTitle,
      body: l10n.desktopWalletLockedBody,
      actions: [
        OnboardingButton(label: l10n.desktopWalletLockedUnlock, onTap: _unlock, isLoading: _isUnlocking),
        OnboardingButton(label: l10n.desktopSystemQuit, onTap: widget.onQuit, isSecondary: true),
      ],
    );
  }
}
