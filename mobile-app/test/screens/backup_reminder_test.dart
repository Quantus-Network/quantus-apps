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
import 'package:resonance_network_wallet/v2/screens/settings/settings_checkbox.dart';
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
  late final phrase = Completer<String?>();
  int? readIndex;
  bool failWrites = false;
  Completer<void>? holdWrite;
  int writeCalls = 0;

  @override
  Future<void> setString(String key, String value) async {
    writeCalls++;
    await holdWrite?.future;
    if (failWrites) throw StateError('Failed to persist');
    await super.setString(key, value);
  }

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
          ? const BackupDebugScreen()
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

  final showPrivately = find.text("I'm in a private place, show it");

  Future<void> openCaution(WidgetTester tester) async {
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.text('Show my seed phrase'));
    await tap(tester, find.byType(SettingsCheckbox));
  }

  testWidgets('an inactive wallet opens its own first prompt and Back consumes nothing', (tester) async {
    final c = await open(tester);
    expect(find.text('Back up your seed phrase · Wallet 2'), findsOneWidget);
    await tap(tester, find.byType(BackupReminderBanner));
    expect(find.text('Back up your seed phrase · Wallet 2'), findsNWidgets(2));
    expect(find.text('Remind me later'), findsOneWidget);
    expect(find.text('I already backed it up'), findsNothing);
    await tap(tester, find.text('Show my seed phrase'));
    expect(find.text('Wallet 2'), findsOneWidget);
    expect(find.text('Remind me later'), findsNothing);
    await tester.tap(find.byType(AppBackButton));
    await tester.pumpAndSettle();
    expect(find.byType(BackupReminderBanner), findsOneWidget);
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
    expect(settings.readIndex, isNull);
  });

  testWidgets('authentication declined does not read or confirm a phrase', (tester) async {
    auth.authenticateResult = false;
    final c = await open(tester);
    await openCaution(tester);
    await tap(tester, showPrivately);
    expect(find.byType(RecoveryPhraseConfirmationScreen), findsOneWidget);
    expect(auth.authenticateCalls, 1);
    ToastController.instance.dismiss();
    expect(settings.readIndex, isNull);
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
  });

  testWidgets('the phrase must load and be revealed before it counts', (tester) async {
    final c = await open(tester);
    await openCaution(tester);
    await tester.tap(showPrivately);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(settings.readIndex, 1);
    expect(find.byType(RecoveryPhraseScreen), findsOneWidget);
    expect(find.text('Copy'), findsNothing);
    expect(find.byType(MnemonicRevealGrid), findsNothing);
    settings.phrase.complete(words);
    await tester.pumpAndSettle();
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
    await tap(tester, find.text('Tap to reveal'));
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNotNull);
    expect(c.read(backupHistoryProvider(0)).confirmedAt, isNull);
    await tap(tester, find.byType(MnemonicRevealGrid));
    await tap(tester, find.text('Done'));
    expect(find.byType(RecoveryPhraseScreen), findsNothing);
    expect(find.byType(BackupReminderBanner), findsNothing);
  });

  testWidgets('the reminder sheet ignores repeat taps while saving', (tester) async {
    await open(tester);
    await tap(tester, find.byType(BackupReminderBanner));
    settings.writeCalls = 0;
    settings.holdWrite = Completer<void>();
    await tester.tap(find.text('Remind me later'));
    await tester.pump();
    await tester.tap(find.text('Remind me later'));
    await tester.pump();
    expect(settings.writeCalls, 1);
    settings.holdWrite!.complete();
    await tester.pumpAndSettle();
    expect(find.byType(BackupReminderBanner), findsNothing);
  });

  testWidgets('a failed backup write keeps the reminder and permits retrying in place', (tester) async {
    settings.phrase.complete(words);
    final c = await open(tester);
    await openCaution(tester);
    await tap(tester, showPrivately);
    settings.failWrites = true;
    await tap(tester, find.text('Tap to reveal'));
    expect(c.read(backupHistoryProvider(1)).hasPending, isTrue);
    ToastController.instance.dismiss();
    settings.failWrites = false;
    await tap(tester, find.byType(MnemonicRevealGrid));
    await tap(tester, find.text('Tap to reveal'));
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNotNull);
    expect(c.read(backupReminderProvider), isNull);
  });

  testWidgets('Copy and Done wait for the words and a refused clipboard can be retried', (tester) async {
    settings.phrase.complete(words);
    final c = await open(tester);
    await openCaution(tester);
    await tap(tester, showPrivately);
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
    await tap(tester, find.text('Done'));
    expect(calls, 0);
    expect(find.byType(RecoveryPhraseScreen), findsOneWidget);
    expect(c.read(backupHistoryProvider(1)).confirmedAt, isNull);
    await tap(tester, find.text('Tap to reveal'));
    await tap(tester, find.text('Copy'));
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
    await tap(tester, find.text('Balance exceeds 0 QTC for the first time'));
    expect(find.byType(BackupReminderBanner), findsOneWidget);
    expect(find.text('Show on Home'), findsNothing);
    expect(c.read(backupHarnessProvider), isNotNull);
    await tap(tester, find.byType(AppBackButton));
    expect(find.byType(WelcomeScreenV2), findsOneWidget);
    expect(c.read(backupHarnessProvider), isNull);
    expect(empty.readIndex, isNull);
    expect(empty.stored, isEmpty);
  });

  testWidgets('the preview uses the recovery flow without real words or storage', (tester) async {
    final c = await open(tester, harness: true);
    await tap(tester, find.text('Balance exceeds 0 QTC for the first time'));
    expect(find.text('Back up your seed phrase'), findsOneWidget);
    expect(find.text('Your seed phrase recovers your funds if you lose this device'), findsOneWidget);
    await tap(tester, find.byType(BackupReminderBanner));
    expect(find.text('I already backed it up'), findsNothing);
    await tap(tester, find.text('Remind me later'));
    expect(find.byType(BackupReminderBanner), findsNothing);
    final hundred = find.text('Balance exceeds 100 QTC for the first time');
    await tap(tester, hundred);
    expect(find.text('Is your seed phrase backed up?'), findsOneWidget);
    await tap(tester, find.byType(BackupReminderBanner));
    expect(find.text('I already backed it up'), findsOneWidget);
    await tap(tester, find.text('Show my seed phrase'));
    await tap(tester, showPrivately);
    expect(find.byType(RecoveryPhraseConfirmationScreen), findsOneWidget);
    await tap(tester, find.byType(SettingsCheckbox));
    await tap(tester, showPrivately);
    expect(find.text('Seed Phrase'), findsOneWidget);
    await tap(tester, find.text('Tap to reveal'));
    expect(find.text('word1'), findsOneWidget);
    final messenger = tester.binding.defaultBinaryMessenger;
    var clipboardWrites = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') clipboardWrites++;
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tap(tester, find.text('Copy'));
    expect(clipboardWrites, 0);
    expect(ToastController.instance.value?.message, 'Seed phrase copied to clipboard');
    ToastController.instance.dismiss();
    await tap(tester, find.text('Done'));
    expect(c.read(backupHarnessProvider)?.history.milestones[BackupMilestone.hundred], BackupStatus.confirmed);
    await tap(tester, hundred);
    await tap(tester, find.byType(BackupReminderBanner));
    await tap(tester, find.text('I already backed it up'));
    expect(find.byType(BackupReminderBanner), findsNothing);
    expect(c.read(backupHarnessProvider)?.history.milestones[BackupMilestone.hundred], BackupStatus.confirmed);
    expect(auth.authenticateCalls, 0);
    expect(settings.readIndex, isNull);
    expect(settings.stored, isEmpty);
  });

  testWidgets('only six balance tests appear and switching levels replaces the preview on a small phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(375, 667);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(tester, harness: true);
    expect(find.byType(QuantusButton), findsNWidgets(6));
    expect(find.byType(QuantusTextField), findsNothing);
    for (final amount in ['1,000 QTC', '50 QTC', 'USD 10,000', '100 QTC', '10 QTC', '0 QTC', '50 QTC']) {
      await tap(tester, find.text('Balance exceeds $amount for the first time'));
      if (amount == '50 QTC') {
        expect(find.text('No reminder'), findsOneWidget);
        expect(find.byType(BackupReminderBanner), findsNothing);
      } else {
        final text = amount == '0 QTC' ? 'Back up your seed phrase' : 'Is your seed phrase backed up?';
        expect(find.text(text).hitTestable(), findsOneWidget);
        expect(find.text('No reminder'), findsNothing);
      }
    }
    expect(settings.stored, isEmpty);
  });
}
