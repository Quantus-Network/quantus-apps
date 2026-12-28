import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart' hide ScaffoldBase;
import 'package:resonance_network_wallet/providers/encrypted_account_renames_provider.dart';
import 'package:resonance_network_wallet/services/sealed_key_migration_service.dart';
import 'package:resonance_network_wallet/v2/components/scaffold_base.dart';
import 'package:resonance_network_wallet/v2/screens/auth/migrate_sealed_key_screen.dart';
import 'package:resonance_network_wallet/v2/screens/auth/restore_sealed_key_screen.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/mainnet_migration_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/v2/screens/home/home_screen.dart';
import 'package:resonance_network_wallet/v2/screens/welcome/mainnet_migration_screen.dart';
import 'package:resonance_network_wallet/v2/screens/welcome/welcome_screen.dart';
import 'package:resonance_network_wallet/v2/screens/welcome/logout_flow.dart';
import 'package:resonance_network_wallet/services/telemetry_service.dart';
import 'package:wallet_core/services/wallet_creation_service.dart';

class WalletInitializer extends ConsumerStatefulWidget {
  const WalletInitializer({super.key});

  @override
  ConsumerState<WalletInitializer> createState() => WalletInitializerState();
}

class WalletInitializerState extends ConsumerState<WalletInitializer> {
  bool _loading = true;
  bool _walletExists = false;
  bool _migrationPending = false;
  List<int> _sealedMigrationWallets = const [];
  List<int> _sealedLostWallets = const [];
  final SettingsService _settingsService = SettingsService();
  final SealedKeyMigrationService _sealedMigration = const SealedKeyMigrationService();

  @override
  void initState() {
    super.initState();
    _checkWallet();
  }

  Future<void> _checkWallet() async {
    final hasWallet = await _settingsService.getHasWallet();

    if (hasWallet) {
      final sealed = ref.read(sealedKeyStoreProvider);
      if (sealed != null) {
        try {
          final pendingMigration = await _sealedMigration.walletsNeedingMigration(_settingsService);
          if (pendingMigration.isNotEmpty) {
            if (!mounted) return;
            setState(() {
              _walletExists = true;
              _sealedMigrationWallets = pendingMigration;
              _sealedLostWallets = const [];
              _loading = false;
            });
            return;
          }
          final lostWallets = await _sealedMigration.walletsWithLostKeys(_settingsService);
          if (lostWallets.isNotEmpty) {
            TelemetryService().sendEvent('user_lost_mnemonic');
            if (!mounted) return;
            setState(() {
              _walletExists = true;
              _sealedMigrationWallets = const [];
              _sealedLostWallets = lostWallets;
              _loading = false;
            });
            return;
          }
          unawaited(_sealedMigration.cleanUpMigratedLegacyPhrases(_settingsService));
        } catch (e) {
          _reportPhraseReadFailure('Checking sealed seed phrase failed', e);
          if (mounted) await _askAboutLostPhrase();
          return;
        }
      } else {
        final String? mnemonic;
        try {
          mnemonic = await _settingsService.getMnemonic(0);
        } catch (e) {
          _reportPhraseReadFailure('Reading the seed phrase failed', e);
          if (mounted) await _askAboutLostPhrase();
          return;
        }
        if (mnemonic == null) {
          TelemetryService().sendEvent('user_lost_mnemonic');
          if (mounted) await _askAboutLostPhrase();
          return;
        }
      }
    }
    _open(hasWallet: hasWallet);
  }

  /// Shows the wallet, or Welcome when there is none.
  void _open({required bool hasWallet}) {
    if (hasWallet) unawaited(_finishWalletSetup());
    setState(() {
      _walletExists = hasWallet;
      _sealedMigrationWallets = const [];
      _sealedLostWallets = const [];
      _migrationPending = hasWallet && ref.read(mainnetMigrationPendingProvider);
      _loading = false;
    });
  }

  /// The Encrypted accounts take the chosen language's name first, then the
  /// account scans an earlier run left resume: one after the other, as both
  /// change the stored accounts.
  Future<void> _finishWalletSetup() async {
    final creation = ref.read(walletCreationServiceProvider);
    await _renameEncryptedAccounts();
    await _resumePendingAccountScans(creation);
  }

  /// An Encrypted account cannot be renamed: its name follows the language,
  /// which may have changed since it was saved. The rename waits for one for
  /// a language chosen meanwhile ([encryptedAccountRenamesProvider]).
  Future<void> _renameEncryptedAccounts() async {
    try {
      final renamed = await ref
          .read(encryptedAccountRenamesProvider)
          .run(() async => mounted && await renameEncryptedAccounts(ref));
      if (renamed && mounted) invalidateAccountProviders(ref);
    } catch (e) {
      quantusPrint('Renaming the Encrypted accounts failed: $e');
      TelemetryService().sendError('Renaming the Encrypted accounts failed', error: e);
    }
  }

  Future<void> _resumePendingAccountScans(WalletCreationService creation) async {
    try {
      if (await creation.resumePendingAccountScans() && mounted) invalidateAccountProviders(ref);
    } catch (e) {
      quantusPrint('Resuming pending account scans failed: $e');
      TelemetryService().sendError('Resuming pending account scans failed', error: e);
    }
  }

  /// Logs and reports a read of the first wallet's seed phrase that threw,
  /// as a locked keychain does. The phrase is then treated as unreadable.
  void _reportPhraseReadFailure(String failure, Object error) {
    quantusPrint('$failure: $error');
    TelemetryService().sendError(failure, error: error);
  }

  /// Says the first wallet's seed phrase cannot be read, and asks until
  /// the person chooses: Try Again reads it again (a read that fails asks
  /// again too), and the wallet is wiped
  /// only when its removal is confirmed. The phrase may still be on the
  /// device, hidden from the app for now. A sheet dismissed without a choice
  /// is shown again.
  Future<void> _askAboutLostPhrase() async {
    final l10n = ref.read(l10nProvider);

    while (true) {
      if (!mounted) return;
      final choice = await BottomSheetContainer.show<_LostPhraseChoice>(
        context,
        builder: (ctx) => BottomSheetContainer(
          title: l10n.walletInitErrorTitle,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(l10n.walletInitErrorMessage, style: ctx.themeTextV3.body),
              const SizedBox(height: 32),
              QuantusButton.simple(
                label: l10n.commonTryAgain,
                onTap: () => Navigator.pop(ctx, _LostPhraseChoice.tryAgain),
              ),
              const SizedBox(height: 12),
              QuantusButton.simple(
                label: l10n.walletInitErrorRemoveWallet,
                variant: ButtonVariant.danger,
                onTap: () => Navigator.pop(ctx, _LostPhraseChoice.removeWallet),
              ),
            ],
          ),
        ),
      );
      if (!mounted) return;
      switch (choice) {
        case _LostPhraseChoice.tryAgain:
          final sealed = ref.read(sealedKeyStoreProvider);
          if (sealed != null) {
            try {
              final pendingMigration = await _sealedMigration.walletsNeedingMigration(_settingsService);
              if (pendingMigration.isNotEmpty) {
                if (mounted) {
                  setState(() {
                    _walletExists = true;
                    _sealedMigrationWallets = pendingMigration;
                    _sealedLostWallets = const [];
                    _loading = false;
                  });
                }
                return;
              }
              final lostWallets = await _sealedMigration.walletsWithLostKeys(_settingsService);
              if (lostWallets.isNotEmpty) {
                if (mounted) {
                  setState(() {
                    _walletExists = true;
                    _sealedMigrationWallets = const [];
                    _sealedLostWallets = lostWallets;
                    _loading = false;
                  });
                }
                return;
              }
              unawaited(_sealedMigration.cleanUpMigratedLegacyPhrases(_settingsService));
              if (mounted) _open(hasWallet: true);
              return;
            } catch (e) {
              _reportPhraseReadFailure('Checking sealed seed phrase again failed', e);
              continue;
            }
          } else {
            final String? mnemonic;
            try {
              mnemonic = await _settingsService.getMnemonic(0);
            } catch (e) {
              // Still unreadable: asked again, as when it reads as missing.
              _reportPhraseReadFailure('Reading the seed phrase again failed', e);
              continue;
            }
            if (mnemonic != null) {
              if (mounted) _open(hasWallet: true);
              return;
            }
          }
        case _LostPhraseChoice.removeWallet:
          final confirmed = await showQuantusDialog(
            context,
            title: l10n.walletInitErrorRemoveTitle,
            body: l10n.walletInitErrorRemoveBody,
            actionLabel: l10n.walletInitErrorRemoveConfirm,
            cancelLabel: l10n.commonCancel,
            isDestructive: true,
          );
          if (confirmed && mounted) {
            await logoutAndReturnToWelcome(context, ref);
            return;
          }
        case null:
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const ScaffoldBase(mainContent: Center(child: Loader()));
    }

    if (!_walletExists) return const WelcomeScreenV2();
    if (_sealedMigrationWallets.isNotEmpty) {
      return MigrateSealedKeyScreen(walletIndices: _sealedMigrationWallets, onComplete: _checkWallet);
    }
    if (_sealedLostWallets.isNotEmpty) {
      return RestoreSealedKeyScreen(walletIndex: _sealedLostWallets.first, onRestored: _checkWallet);
    }
    if (_migrationPending) {
      return MainnetMigrationScreen(onFinished: () => setState(() => _migrationPending = false));
    }
    return const HomeScreen();
  }
}

/// What the person chose on the sheet saying the seed phrase cannot be read.
enum _LostPhraseChoice { tryAgain, removeWallet }
