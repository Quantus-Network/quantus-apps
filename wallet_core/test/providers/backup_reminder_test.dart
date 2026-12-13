import 'dart:async';

import 'package:clock/clock.dart';
import 'package:decimal/decimal.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/models/backup_reminder.dart';
import 'package:wallet_core/models/backup_simulation.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/backup_reminder_provider.dart';
import 'package:wallet_core/providers/controllers/backup_harness_controller.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/providers/wallet_settings_providers.dart';
import 'package:wallet_core/utils/polling_refresh_scope.dart';

import '../fakes.dart';

final _unit = NumberFormattingService.scaleFactorBigInt;
BigInt _qtc(int amount) => BigInt.from(amount) * _unit;

const _main = Account(walletIndex: 0, index: 0, name: 'Main', accountId: 'main');
const _savings = Account(walletIndex: 0, index: 1, name: 'Savings', accountId: 'savings');
const _other = Account(walletIndex: 1, index: 0, name: 'Second', accountId: 'second');
const _encrypted = Account(
  walletIndex: 1,
  index: AppConstants.encryptedAccountIndex,
  name: 'Encrypted',
  accountId: 'encrypted',
  accountType: AccountType.encrypted,
);

void main() {
  late FakeSettingsService settings;
  late Map<String, BigInt> balances;
  late StreamController<Decimal> prices;
  final refProvider = Provider<Ref>((ref) => ref);

  setUp(() {
    settings = FakeSettingsService()
      ..accounts.add(_main)
      ..activeAccount = const RegularAccount(_main);
    balances = {};
    prices = StreamController.broadcast();
    addTearDown(prices.close);
  });

  Future<ProviderContainer> start({FutureOr<BigInt> Function(String)? fetch}) async {
    final container = ProviderContainer(
      overrides: [
        settingsServiceProvider.overrideWithValue(settings),
        accountsServiceProvider.overrideWithValue(FakeAccountsService(settings)),
        tokenUsdPriceProvider.overrideWith((ref) => prices.stream),
        balanceProviderFamily.overrideWith((ref, id) => fetch == null ? balances[id] ?? BigInt.zero : fetch(id)),
        encryptedBalanceProvider.overrideWith((ref, index) => AsyncData(balances['encrypted'] ?? BigInt.zero)),
      ],
    );
    addTearDown(container.dispose);
    container.listen(backupReminderProvider, (_, _) {});
    await pumpEventQueue();
    return container;
  }

  Future<void> update(ProviderContainer container, int amount) async {
    balances['main'] = _qtc(amount);
    container.invalidate(balanceProviderFamily('main'));
    await pumpEventQueue();
  }

  for (final level in BackupMilestone.values.where((m) => m.qtc != null)) {
    test('strict boundary at ${level.qtc} QTC, down to the smallest unit', () {
      final limit = _qtc(level.qtc!);
      expect(BackupBalance(amount: limit, imported: false).reached, isNot(contains(level)));
      expect(BackupBalance(amount: limit + BigInt.one, imported: false).reached, contains(level));
    });
  }

  test('created and legacy wallets start with a single first prompt, even for a large deposit', () async {
    balances['main'] = _qtc(150);
    final container = await start();
    expect(container.read(backupReminderProvider), (walletIndex: 0, canAcknowledge: false, simulated: false));
    await container.read(backupHistoryProvider(0).notifier).respond(BackupAction.confirm);
    expect(container.read(backupReminderProvider), isNull);
    expect(container.read(backupHistoryProvider(0)).milestones, {
      BackupMilestone.funded: BackupStatus.covered,
      BackupMilestone.ten: BackupStatus.covered,
      BackupMilestone.hundred: BackupStatus.confirmed,
    });
    await update(container, 1001);
    expect(container.read(backupReminderProvider)?.canAcknowledge, isTrue);
  });

  test('99 → 101 → 90 → 110 prompts once, with a separate snooze, across restarts', () async {
    balances['main'] = _qtc(99);
    final c = await start();
    await c.read(backupHistoryProvider(0).notifier).respond(BackupAction.confirm);
    await update(c, 101);
    expect(c.read(backupReminderProvider)?.canAcknowledge, isTrue);
    final restarted = await start();
    expect(restarted.read(backupHistoryProvider(0)).milestones[BackupMilestone.hundred], BackupStatus.pending);
    await restarted.read(backupHistoryProvider(0).notifier).respond(BackupAction.later);
    await update(restarted, 90);
    expect(restarted.read(backupReminderProvider), isNull);
    await update(restarted, 110);
    await update(restarted, 110);
    expect(restarted.read(backupReminderProvider), isNull);
    final again = await start();
    expect(again.read(backupReminderProvider), isNull);
    expect(again.read(backupHistoryProvider(0)).milestones[BackupMilestone.hundred], BackupStatus.deferred);
  });

  test('imported wallets need more than 100 QTC even for USD and time reminders', () async {
    settings.origins[0] = WalletOrigin.imported;
    balances['main'] = _qtc(100);
    final c = await start();
    prices.add(Decimal.fromInt(101));
    await pumpEventQueue();
    expect(c.read(backupReminderProvider), isNull);
    await update(c, 101);
    expect(c.read(backupReminderProvider)?.canAcknowledge, isTrue);
    expect(c.read(backupHistoryProvider(0)).milestones.keys, [BackupMilestone.hundred, BackupMilestone.usd]);
    await c.read(backupHistoryProvider(0).notifier).respond(BackupAction.confirm);
    await update(c, 99);
    final due = c.read(backupHistoryProvider(0)).nextReminder!;
    await withClock(Clock.fixed(due), () async {
      final restarted = await start();
      expect(restarted.read(backupReminderProvider), isNull);
      await update(restarted, 100);
      expect(restarted.read(backupReminderProvider), isNull);
      await update(restarted, 101);
      expect(restarted.read(backupReminderProvider)?.canAcknowledge, isTrue);
      expect(restarted.read(backupHistoryProvider(0)).hasPending, isFalse);
    });
  });

  test('USD has an independent exact threshold, including a late price and price-only changes', () async {
    balances['main'] = _qtc(10);
    final c = await start();
    await c.read(backupHistoryProvider(0).notifier).respond(BackupAction.confirm);
    prices.add(Decimal.fromInt(1000));
    await pumpEventQueue();
    expect(c.read(backupReminderProvider), isNull);
    prices.add(Decimal.parse('1000.00001'));
    await pumpEventQueue();
    expect(c.read(backupReminderProvider)?.canAcknowledge, isTrue);
    await c.read(backupHistoryProvider(0).notifier).respond(BackupAction.confirm);
    prices.add(Decimal.one);
    prices.add(Decimal.fromInt(1200));
    await pumpEventQueue();
    expect(c.read(backupReminderProvider), isNull);
  });

  test('a notification refreshes an inactive wallet while each phrase keeps its own history', () async {
    settings.accounts.addAll([_savings, _other, _encrypted]);
    balances['savings'] = _qtc(10);
    balances['main'] = BigInt.one;
    balances['encrypted'] = _qtc(50);
    final c = await start();
    expect(c.read(backupReminderProvider)?.walletIndex, 0);
    expect(c.read(backupHistoryProvider(0)).milestones.keys, contains(BackupMilestone.ten));
    await c.read(backupHistoryProvider(0).notifier).respond(BackupAction.confirm);
    expect(c.read(backupReminderProvider)?.walletIndex, 1);
    await c.read(backupHistoryProvider(1).notifier).respond(BackupAction.confirm);
    expect(c.read(backupReminderProvider), isNull);
    balances['second'] = _qtc(51);
    invalidateShownAccountBalances(c.read(refProvider));
    await pumpEventQueue();
    expect(c.read(backupReminderProvider)?.walletIndex, 1);
    expect(c.read(backupHistoryProvider(1)).milestones[BackupMilestone.hundred], BackupStatus.pending);
    expect(c.read(activeAccountProvider).value?.account.accountId, 'main');
  });

  test('hardware and external funds do not count and cannot hide other funded wallets', () async {
    final cold = _main.copyWith(accountType: AccountType.keystone);
    settings.accounts
      ..clear()
      ..addAll([cold, _savings.copyWith(accountType: AccountType.external), _other]);
    settings.activeAccount = RegularAccount(cold);
    balances.addAll({'main': _qtc(1), 'savings': _qtc(1000)});
    final c = await start();
    expect(c.read(backupReminderProvider), isNull);
    balances['second'] = BigInt.one;
    c.invalidate(balanceProviderFamily('second'));
    await pumpEventQueue();
    expect(c.read(backupReminderProvider)?.walletIndex, 1);
  });

  test('a transfer between accounts cannot trip a milestone while the debit is still refreshing', () async {
    settings.accounts.add(_savings);
    balances.addAll({'main': _qtc(99), 'savings': BigInt.zero});
    final debit = Completer<BigInt>();
    var transferring = false;
    final c = await start(fetch: (id) => transferring && id == 'main' ? debit.future : balances[id]!);
    await c.read(backupHistoryProvider(0).notifier).respond(BackupAction.confirm);
    transferring = true;
    balances['savings'] = _qtc(90);
    c.invalidate(balanceProviderFamily);
    await pumpEventQueue();
    expect(c.read(backupReminderProvider), isNull);
    debit.complete(_qtc(9));
    await pumpEventQueue();
    expect(c.read(backupReminderProvider), isNull);
    expect(c.read(backupHistoryProvider(0)).milestones, isNot(contains(BackupMilestone.hundred)));
  });

  test('legacy viewed flag covers the first nudge once without silencing future levels', () async {
    settings.viewedPhrases.add(0);
    balances['main'] = _qtc(1);
    final c = await start();
    expect(c.read(backupReminderProvider), isNull);
    final migrated = c.read(backupHistoryProvider(0)).confirmedAt;
    expect(migrated, isNotNull);
    final restarted = await start();
    expect(restarted.read(backupHistoryProvider(0)).confirmedAt, migrated);
    await update(restarted, 11);
    expect(restarted.read(backupReminderProvider)?.canAcknowledge, isTrue);
  });

  test('a late copy cannot confirm a wallet that replaced the original', () async {
    balances['main'] = _qtc(1);
    final c = await start();
    final respond = backupResponder(c.read, 0);
    settings.storedStrings.clear();
    walletSettingsProviders(0).forEach(c.invalidate);
    expect(await respond(BackupAction.confirm), isFalse);
    await pumpEventQueue();
    expect(c.read(backupReminderProvider)?.canAcknowledge, isFalse);
  });

  test('calendar months clamp to the end of February, and snoozing replaces the due date', () {
    final now = DateTime.utc(2027, 8, 31, 10);
    final due = DateTime.utc(2028, 2, 29, 10);
    final backed = const BackupHistory().respond(BackupAction.confirm, now);
    expect(backed.nextReminder, due);
    expect(backed.isDue(due.subtract(const Duration(seconds: 1))), isFalse);
    expect(backed.isDue(due), isTrue);
    final later = backed.respond(BackupAction.later, due);
    expect(later.isDue(due), isFalse);
    expect(later.isDue(due.add(const Duration(hours: 24))), isTrue);
    expect(later.respond(BackupAction.confirm, due).nextReminder, DateTime.utc(2028, 8, 29, 10));
  });

  testWidgets('while the wallet stays open the follow-up appears exactly on time', (tester) async {
    final now = clock.now().toUtc();
    settings.storedStrings[SettingsService.backupHistoryKey(0)] = const BackupHistory()
        .respond(BackupAction.later, now)
        .encode();
    balances['main'] = BigInt.one;
    final c = ProviderContainer(
      overrides: [
        settingsServiceProvider.overrideWithValue(settings),
        accountsServiceProvider.overrideWithValue(FakeAccountsService(settings)),
        tokenUsdPriceProvider.overrideWith((ref) => prices.stream),
        balanceProviderFamily.overrideWith((ref, id) => balances[id]!),
      ],
    );
    addTearDown(c.dispose);
    c.listen(backupReminderProvider, (_, _) {});
    await tester.pump();
    await tester.pump();
    await c.read(backupHistoryProvider(0).notifier).respond(BackupAction.later);
    expect(c.read(backupReminderProvider), isNull);
    await tester.pump(const Duration(hours: 24));
    expect(c.read(backupReminderProvider)?.canAcknowledge, isTrue);
  });

  for (final scenario in BackupScenario.values) {
    testWidgets('debug scenario ${scenario.name} uses no wallet or storage', (tester) async {
      final c = ProviderContainer();
      addTearDown(c.dispose);
      c.read(backupHarnessProvider.notifier).run(scenario);
      if (scenario == BackupScenario.duringSwap) {
        expect(c.read(backupReminderProvider), isNull);
        await tester.pump(const Duration(seconds: 10));
      }
      final simulation = c.read(backupHarnessProvider)!;
      expect(simulation.actual, scenario.expected);
      expect(simulation.report, startsWith('PASS'));
      expect(c.read(backupReminderProvider), simulation.prompt);
      expect(c.exists(settingsServiceProvider), isFalse);
    });
  }

  test('a simulation never writes over a real wallet, even when both have the same index', () async {
    balances['main'] = _qtc(11);
    final c = await start();
    final original = Map.of(settings.storedStrings);
    final harness = c.read(backupHarnessProvider.notifier);
    harness.run(BackupScenario.largeImport);
    expect(c.read(backupReminderProvider)?.simulated, isTrue);
    await backupResponder(c.read, 0, simulated: true)(BackupAction.confirm);
    harness.notifyAmount('1001');
    await pumpEventQueue();
    expect(c.read(backupHarnessProvider)?.history.milestones[BackupMilestone.thousand], BackupStatus.pending);
    harness.exit();
    await pumpEventQueue();
    expect(settings.storedStrings, original);
    expect(c.read(backupReminderProvider), (walletIndex: 0, canAcknowledge: false, simulated: false));
  });
}
