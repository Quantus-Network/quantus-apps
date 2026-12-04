import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/push_registration.dart';
import 'package:wallet_core/services/telemetry.dart';
import 'package:wallet_core/utils/provider_reader.dart';

/// Registers this device (or one new address) for push notifications, and
/// never throws: registration must not fail the account flow that calls it.
///
/// When [insertAddress] is non-null, the address is registered for push
/// notifications on the existing device; otherwise the device itself is
/// registered for the first time.
Future<void> registerForRemoteNotificationsBestEffort(ProviderReader read, {String? insertAddress}) async {
  try {
    if (!read(remoteConfigProvider).enableRemoteNotifications) return;
    final pushRegistration = read(pushRegistrationProvider);
    if (insertAddress != null) {
      await pushRegistration.registerAddress(insertAddress);
    } else {
      await pushRegistration.registerDevice();
    }
  } catch (e) {
    quantusPrint('Failed to register for remote notifications: $e');
    read(telemetryProvider).sendError('registerForRemoteNotifications', error: e);
  }
}

/// Stops pushing to this device what the removed [accounts] and [multisigs]
/// receive, and never throws: removal must not fail the flow that calls it.
///
/// Called once they are removed: an address an account or multisig still on
/// the device has is kept, and an Encrypted account's address was never
/// registered. Each address is tried, whatever happened to the others.
Future<void> unregisterRemovedAddressesBestEffort(
  ProviderReader read, {
  List<Account> accounts = const [],
  List<MultisigAccount> multisigs = const [],
}) async {
  void report(Object e) {
    quantusPrint('Failed to unregister removed addresses from remote notifications: $e');
    read(telemetryProvider).sendError('unregisterRemovedAddresses', error: e);
  }

  try {
    if (!read(remoteConfigProvider).enableRemoteNotifications) return;
    final settings = read(settingsServiceProvider);
    final remaining = {
      for (final account in await settings.getAccounts()) account.accountId,
      for (final multisig in await settings.getMultisigAccounts()) multisig.accountId,
    };
    final pushRegistration = read(pushRegistrationProvider);
    for (final address in SenotiService.notifiableAddresses(accounts, multisigs).toSet()) {
      if (remaining.contains(address)) continue;
      try {
        await pushRegistration.unregisterAddress(address);
      } catch (e) {
        report(e);
      }
    }
  } catch (e) {
    report(e);
  }
}
