import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/root_gate.dart';
import 'package:quantus_cold_wallet/components/connectivity_guard.dart';
import 'package:quantus_cold_wallet/components/lock_overlay.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';

class ColdWalletApp extends ConsumerStatefulWidget {
  const ColdWalletApp({super.key});

  @override
  ConsumerState<ColdWalletApp> createState() => _ColdWalletAppState();
}

class _ColdWalletAppState extends ConsumerState<ColdWalletApp> with WidgetsBindingObserver {
  final _navigatorKey = GlobalKey<NavigatorState>();

  /// Set on [AppLifecycleState.paused] only when no biometric/passcode prompt
  /// is active, so returning from a system prompt overlay never invalidates
  /// security providers or triggers UI churn/re-prompts.
  bool _pausedOutsidePrompt = false;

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
    final wallet = ref.read(walletControllerProvider.notifier);
    // Re-lock whenever the app leaves the foreground so the mnemonic never
    // sits unlocked in the background. Ignore pauses caused by a system
    // biometric/passcode prompt overlay.
    if (state == AppLifecycleState.paused) {
      if (!wallet.promptInProgress) {
        _pausedOutsidePrompt = true;
        wallet.lockOnBackground();
      }
    }
    if (state == AppLifecycleState.resumed && _pausedOutsidePrompt) {
      _pausedOutsidePrompt = false;
      ref.invalidate(sealPolicyProvider);
      ref.invalidate(biometryKindProvider);
      ref.invalidate(keyProtectionProvider);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Quantus Cold Wallet',
      debugShowCheckedModeBanner: false,
      theme: coldTheme(context),
      darkTheme: coldTheme(context),
      themeMode: ThemeMode.dark,
      home: const RootGate(),
      builder: (context, child) => Stack(
        children: [
          ?child,
          LockOverlay(navigatorKey: _navigatorKey),
          const ConnectivityGuard(),
        ],
      ),
    );
  }
}
