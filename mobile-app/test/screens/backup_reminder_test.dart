import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:resonance_network_wallet/providers/local_auth_provider.dart';
import 'package:resonance_network_wallet/services/local_auth_service.dart';
import 'package:resonance_network_wallet/services/secure_clipboard_service.dart';
import 'package:resonance_network_wallet/v2/screens/home/backup_reminder_banner.dart';
import 'package:resonance_network_wallet/v2/screens/settings/backup_debug_screen.dart';
import 'package:resonance_network_wallet/v2/screens/settings/recovery_phrase_confirmation_screen.dart';
import 'package:resonance_network_wallet/v2/screens/settings/recovery_phrase_screen.dart';
import 'package:resonance_network_wallet/v2/screens/welcome/welcome_screen.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/connectivity_provider.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

import '../extensions.dart';
import '../fakes.dart';

class _Settings extends FakeSettingsService {
  final stored = <String, String>{};
  late final phrase = Completer<String?>();
  int? readIndex;
  bool failWrites = false;

  @override
  bool recoveryPhraseViewed(int walletIndex) => false;

  @override
  String? getString(String key) => stored[key];

  @override
  Future<void> setString(String key, String value) async {
    if (failWrites) throw StateError('Failed to persist');
    stored[key] = value;
  }

  @override
  WalletOrigin? getWalletOrigin(int walletIndex) => WalletOrigin.created;

  @override
  Future<String?> getMnemonic(int walletIndex) {
    readIndex = walletIndex;
    return phrase.future;
  }
}

void main() {
  late _Settings settings;
  late FakeLocalAuthentication auth;
  final first = makeAccount(1);
  final second = makeAccount(2).copyWith(walletIndex: 1);
  final words = List.generate(24, (index) => 'word$index').join(' ');

  setUp(() {
    settings = _Settings()..activeAccount = RegularAccount(first);
    auth = FakeLocalAuthentication();
  });

  Future<ProviderContainer> open(WidgetTester tester, {bool harness = false}) async {
    await tester.pumpApp(
      harness
          ? const BackupDebugScreen(fromWelcome: true)
          : Consumer(
              builder: (context, ref, _) {
                final prompt = ref.watch(backupReminderProvider);
                return Scaffold(body: prompt == null ? const SizedBox() : BackupReminderBanner(prompt: prompt));
              },
            ),
      overrides: [
        settingsServiceProvider.overrideWithValue(settings),
        accountsProvider.overrideWith((ref) => AccountsNotifier(AccountsService(), initialAccounts: [first, second])),
        isOnlineProvider.overrideWithValue(true),
        localAuthServiceProvider.overrideWithValue(
          LocalAuthService.withDependencies(localAuth: auth, settingsService: settings),
        ),
        balanceProviderFamily.overrideWith((ref, id) => id == second.accountId ? BigInt.one : BigInt.zero),
        tokenUsdPriceProvider.overrideWith((_) => const Stream.empty()),
      ],
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(tester.element(find.byType(harness ? BackupDebugScreen : BackupReminderBanner)));
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('an inactive wallet opens its own first prompt and Back consumes nothing', (tester) async {
    final c = await open(tester);
    expect(find.text('Back up your recovery phrase · Wallet 2'), findsOneWidget);
    await tap(tester, find.byType(BackupReminderBanner));
    expect(find.text('Remind me later'), findsOneWidget);
    expect(find.textContaining('already secured'), findsNothing);
    await tester.tap(find.byType(AppBackButton));
    await tester.pumpAndSettle();
    expect(find.byType(BackupReminderBanner), findsOneWidget);
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
    expect(settings.readIndex, isNull);
  });

  testWidgets('authentication declined does not read or confirm a phrase', (tester) async {
    auth.authenticateResult = false;
    final c = await open(tester);
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.text('Show my recovery phrase'));
    expect(find.byType(RecoveryPhraseConfirmationScreen), findsOneWidget);
    expect(auth.authenticateCalls, 1);
    ToastController.instance.dismiss();
    expect(settings.readIndex, isNull);
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
  });

  testWidgets('the phrase must load and be revealed before it counts', (tester) async {
    final c = await open(tester);
    await tap(tester, find.byType(BackupReminderBanner));
    await tester.tap(find.text('Show my recovery phrase'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(settings.readIndex, 1);
    expect(find.byType(RecoveryPhraseScreen), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    expect(find.byType(MnemonicRevealGrid), findsNothing);
    settings.phrase.complete(words);
    await tester.pumpAndSettle();
    expect(find.textContaining('cameras'), findsOneWidget);
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
    await tap(tester, find.text('Tap to reveal'));
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNotNull);
    expect(c.read(backupHistoryProvider(0)).confirmedAt, isNull);
    await tap(tester, find.text('Done'));
    expect(find.byType(BackupReminderBanner), findsNothing);
  });

  testWidgets('a failed backup write keeps the reminder and permits retrying in place', (tester) async {
    settings.phrase.complete(words);
    final c = await open(tester);
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.text('Show my recovery phrase'));
    settings.failWrites = true;
    await tap(tester, find.text('Tap to reveal'));
    expect(c.read(backupHistoryProvider(1)).hasPending, isTrue);
    ToastController.instance.dismiss();
    settings.failWrites = false;
    await tap(tester, find.text('Tap to hide'));
    await tap(tester, find.text('Tap to reveal'));
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNotNull);
    expect(c.read(backupReminderProvider), isNull);
  });

  testWidgets('copying only counts after the clipboard accepts the words', (tester) async {
    settings.phrase.complete(words);
    final c = await open(tester);
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.text('Show my recovery phrase'));
    var calls = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        if (++calls == 1) throw PlatformException(code: 'refused');
        expect(call.arguments['text'], words);
      }
      return null;
    });
    addTearDown(() {
      SecureClipboardService.instance.cancel();
      messenger.setMockMethodCallHandler(SystemChannels.platform, null);
    });
    await tap(tester, find.text('Copy'));
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
    await tap(tester, find.text('Copy'));
    expect(calls, 2);
    ToastController.instance.dismiss();
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNotNull);
    SecureClipboardService.instance.cancel();
  });

  testWidgets('Welcome opens Nudge Testing without a wallet and ends the simulation on Back', (tester) async {
    final empty = _Settings();
    await tester.pumpApp(
      const WelcomeScreenV2(),
      overrides: [settingsServiceProvider.overrideWithValue(empty), isOnlineProvider.overrideWithValue(true)],
    );
    await tester.pumpAndSettle();
    final welcome = tester.element(find.byType(WelcomeScreenV2));
    final c = ProviderScope.containerOf(welcome);
    const logo = AssetImage('assets/v2/quantus_orange_logo.png');
    await tester.runAsync(() => precacheImage(logo, welcome));
    await tester.pumpAndSettle();
    await tester.longPress(find.image(logo));
    await tester.pumpAndSettle();
    await tap(tester, find.text('First deposit'));
    expect(find.byType(BackupReminderBanner), findsOneWidget);
    expect(find.text('Show on Home'), findsNothing);
    expect(c.read(backupHarnessProvider), isNotNull);
    await tap(tester, find.byType(AppBackButton));
    expect(find.byType(WelcomeScreenV2), findsOneWidget);
    expect(c.read(backupHarnessProvider), isNull);
    expect(empty.readIndex, isNull);
    expect(empty.stored, isEmpty);
  });

  testWidgets('debug controls exercise the banner and recovery flow without real words or storage', (tester) async {
    final c = await open(tester, harness: true);
    await tap(tester, find.text('First deposit'));
    expect(find.textContaining('PASS'), findsOneWidget);
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.text('Remind me later'));
    expect(find.byType(BackupReminderBanner), findsNothing);
    await tap(tester, find.text('+24 hours'));
    final followUp = find.text('Is your recovery phrase backed up? · TEST · Wallet 1');
    expect(followUp, findsOneWidget);
    await tap(tester, find.byType(BackupReminderBanner));
    expect(find.textContaining('already secured'), findsOneWidget);
    await tap(tester, find.text('Show my recovery phrase'));
    await tap(tester, find.text('Tap to reveal'));
    expect(find.text('test1'), findsOneWidget);
    await tap(tester, find.text('Done'));
    expect(c.read(backupHarnessProvider)?.history.confirmedAt, isNotNull);
    await tap(tester, find.text('+6 months'));
    expect(followUp, findsOneWidget);
    await tap(tester, find.text('Import with 101 QTC'));
    expect(followUp, findsOneWidget);
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.textContaining('already secured'));
    expect(find.byType(BackupReminderBanner), findsNothing);
    expect(c.read(backupHarnessProvider)?.history.milestones[BackupMilestone.hundred], BackupStatus.confirmed);
    expect(auth.authenticateCalls, 0);
    expect(settings.readIndex, isNull);
    expect(settings.stored, isEmpty);
  });

  testWidgets('custom notifications, threshold changes and reset work on a small phone', (tester) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final c = await open(tester, harness: true);
    await tap(tester, find.text('Start simulation'));
    await tap(tester, find.text('Imported'));
    await tester.enterText(find.byType(QuantusTextField), '100.000000000001');
    await tap(tester, find.text('Send balance notification'));
    expect(c.read(backupHarnessProvider)?.prompt?.canAcknowledge, isTrue);
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.textContaining('already secured'));
    await tap(tester, find.text('Clear all flags and recheck balances'));
    expect(c.read(backupHarnessProvider)?.history.hasPending, isTrue);
    await tap(tester, find.text('Exit simulation'));
    expect(c.read(backupHarnessProvider), isNull);
    expect(settings.stored, isEmpty);
  });
}
