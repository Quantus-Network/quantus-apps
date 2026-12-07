import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/models/notification_status.dart';
import 'package:quantus_desktop_wallet/providers/network_providers.dart';
import 'package:quantus_desktop_wallet/providers/notification_click_provider.dart';
import 'package:quantus_desktop_wallet/providers/notifications_provider.dart';
import 'package:quantus_desktop_wallet/services/mac_push.dart';
import 'package:quantus_desktop_wallet/services/mac_push_store.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/account_providers.dart';
import 'package:wallet_core/providers/multisig_providers.dart';
import 'package:wallet_core/providers/notification_config_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/services/push_registration.dart';
import 'package:wallet_core/services/telemetry.dart';
import 'package:wallet_core/services/wallet_session.dart';

/// The push notification service the desktop registers with.
final senotiClientProvider = Provider<SenotiAuthClient>((ref) => SenotiAuthClient(AppConstants.senotiEndpoint));

/// Registers this Mac with the push service, which then has Apple show what
/// the wallet's accounts receive while the app is closed.
///
/// Only while the person wants notifications and macOS allows them, only on a
/// network the push service follows (Mainnet and Testnet, not a custom one),
/// and only from a build signed to receive pushes: any other registers
/// nothing, as Windows and Linux do. A reset removes the Mac whatever they
/// are set to.
///
/// What is asked of the push service is sent one request at a time, in the
/// order asked, whoever asks: a reset's removal goes after a registration
/// already sent, never before it.
class MacPushRegistration implements PushRegistration {
  MacPushRegistration(this._ref);

  /// What the push service calls a Mac.
  static const platform = 'macos';

  final Ref _ref;

  /// Ends when the last request asked for is done, however it ended.
  Future<void> _requests = Future.value();

  /// The token and addresses the push service last took this Mac's
  /// registration with, in this run; null while it holds none from this run.
  /// A removal that went through, a reset's included, clears it.
  String? _registeredFor;

  /// Runs [request] once every request asked before it is done.
  Future<T> _inTurn<T>(Future<T> Function() request) {
    final turn = _requests.then((_) => request());
    _requests = turn.then((_) {}, onError: (_) {});
    return turn;
  }

  /// What the push service may hold of this Mac, as kept across launches;
  /// read once, at the first request that needs it.
  MacPushHold? _hold;

  Future<MacPushHold> _held() async => _hold ??= await _ref.read(macPushStoreProvider).read();

  Future<void> _keep(MacPushHold hold) async {
    _hold = hold;
    await _ref.read(macPushStoreProvider).write(hold);
  }

  /// Whether the person wants notifications, macOS allows them, remote
  /// notifications are on for everyone, and the app runs on a network the
  /// push service follows: of a custom one it could tell nothing, and would
  /// tell of the same addresses on the network it does follow.
  bool get isWanted =>
      _ref.read(networkInUseProvider).kind != NetworkKind.custom &&
      _ref.read(notificationConfigProvider).enabled &&
      _ref.read(desktopLocalNotificationsProvider) is NotificationsAllowed &&
      _ref.read(remoteConfigProvider).enableRemoteNotifications;

  /// The addresses the push service may be told of, once the wallet's
  /// accounts are known: never an Encrypted account's.
  List<String>? get notifiableAddresses {
    final accounts = _ref.read(accountsProvider).value;
    final multisigs = _ref.read(multisigAccountsProvider).value;
    if (accounts == null || multisigs == null) return null;
    return SenotiService.notifiableAddresses(accounts, multisigs);
  }

  /// Registers the Mac for every address that may be told of. Before the
  /// accounts are known there is nothing to register: [MacPushSync] does it
  /// when they are.
  ///
  /// Asked for the wallet there is now: if a reset wipes it meanwhile,
  /// nothing is registered. The addresses are read last, just before they
  /// are sent.
  @override
  Future<void> registerDevice() => register();

  /// As [registerDevice]: true once the push service holds the registration
  /// for the addresses there are now, as it already did or does from this
  /// request; false when there is none to register, or nothing was sent.
  /// Throws when it failed.
  ///
  /// With none to register, as in a wallet of Encrypted accounts only, the
  /// addresses held are still removed, under the token they are held for.
  Future<bool> register() {
    final session = _ref.read(walletSessionProvider);
    final ticket = session.ticket;
    return _inTurn(() async {
      if (!await _stillThisWallet(session, ticket)) return false;
      if (!isWanted) return false;
      final known = notifiableAddresses;
      if (known == null) return false;
      final push = _ref.read(macPushProvider);
      final environment = await push.environment();
      if (environment == null) {
        _notSignedForPushes();
        return false;
      }
      // A removal not yet made, a reset's whose wallet is gone among them,
      // is made before anything else is registered.
      if ((await _held()).removalOwed && !await _removeNow()) return false;
      if (known.isEmpty) {
        final heldToken = (await _held()).token;
        if (heldToken != null) await _removeAddressesGone(heldToken, const []);
        // The registration last sent may hold addresses removed since: one
        // added back is sent again.
        _registeredFor = null;
        return false;
      }
      final token = await push.requestToken();
      // Asked again after waiting for Apple: the person may have switched
      // notifications off meanwhile.
      if (!await _stillThisWallet(session, ticket) || !isWanted) return false;
      final addresses = notifiableAddresses;
      if (addresses == null || addresses.isEmpty) return false;
      final registration = _keyOf(token, addresses);
      if (registration != _registeredFor) {
        // Kept before it is sent: the push service may take a registration
        // whose answer never arrives, and must then be told to remove it.
        // What it holds under an earlier token is never removed under this
        // one.
        final held = await _held();
        await _keep(
          MacPushHold(token: token, addresses: {if (held.token == token) ...held.addresses, ...addresses}.toList()),
        );
        await _ref
            .read(senotiClientProvider)
            .registerDevice(addresses: addresses, deviceToken: token, platform: platform, apnsEnvironment: environment);
        _registeredFor = registration;
      }
      await _removeAddressesGone(token, addresses);
      return true;
    });
  }

  /// Removes from what the push service holds for [token] each address the
  /// wallet no longer has. One whose removal failed is reported, and stays
  /// held until one goes through: it is tried again at the next
  /// registration, in this launch or a later one.
  Future<void> _removeAddressesGone(String token, List<String> addresses) async {
    final gone = (await _held()).addresses.where((address) => !addresses.contains(address)).toList();
    for (final address in gone) {
      try {
        await _ref.read(senotiClientProvider).removeAddress(address: address, deviceToken: token);
        final held = await _held();
        await _keep(MacPushHold(token: held.token, addresses: [...held.addresses]..remove(address)));
      } catch (e) {
        quantusPrint('Removing an address from the push service failed: $e');
        _ref.read(telemetryProvider).sendError('desktop_push_remove_address_failed', error: e);
      }
    }
  }

  /// Waits out a reset under way: false once it wiped the wallet [ticket]
  /// was taken for, true if that wallet is still here.
  Future<bool> _stillThisWallet(WalletSession session, int ticket) =>
      session.survivesReset(ticket, dropping: "registering this Mac for a wiped wallet's addresses");

  /// Nothing to do here: [MacPushSync] registers the wallet's addresses
  /// whenever its accounts change, so that no account flow waits for Apple
  /// to answer with this Mac's token.
  @override
  Future<void> registerAddress(String address) async {}

  /// Nothing to do here either: [MacPushSync] removes the addresses the
  /// wallet no longer has whenever its accounts change.
  @override
  Future<void> unregisterAddress(String address) async {}

  /// A reset does not wait for this and cannot be failed by it, so a failure
  /// is reported here.
  @override
  Future<void> unregister() => remove();

  /// As [unregister]: true once the push service holds this Mac no more,
  /// false when the removal failed, which is reported. One that failed is
  /// owed, and made before the next registration, in this launch or a later
  /// one.
  Future<bool> remove() => _inTurn(() => _remove(onlyIfHeld: false));

  /// Removes the Mac if the push service may hold it, as it stands once every
  /// request asked before is done: a registration still on its way when the
  /// person switched notifications off is removed after it. True once the
  /// push service holds it no more.
  Future<bool> removeIfHeld() => _inTurn(() => _remove(onlyIfHeld: true));

  Future<bool> _remove({required bool onlyIfHeld}) async {
    try {
      final push = _ref.read(macPushProvider);
      if (await push.environment() == null) {
        // Such a build was never registered: there is nothing to remove.
        _notSignedForPushes();
        return true;
      }
      final held = await _held();
      if (onlyIfHeld && held.token == null && !held.removalOwed) return true;
      await _keep(MacPushHold(token: held.token, removalOwed: true));
      return await _removeNow();
    } catch (e) {
      return _removalFailed(e);
    }
  }

  /// Makes the removal owed: of the token the push service holds, or of the
  /// Mac's token now when it is not known.
  Future<bool> _removeNow() async {
    try {
      final token = (await _held()).token ?? await _ref.read(macPushProvider).requestToken();
      await _ref.read(senotiClientProvider).unregisterDevice(deviceToken: token);
      _registeredFor = null;
      await _keep(MacPushHold.none);
      return true;
    } catch (e) {
      return _removalFailed(e);
    }
  }

  bool _removalFailed(Object e) {
    quantusPrint('Removing this Mac from the push service failed: $e');
    _ref.read(telemetryProvider).sendError('desktop_push_unregister_failed', error: e);
    return false;
  }

  static String _keyOf(String token, List<String> addresses) => [token, ...addresses].join('\n');

  void _notSignedForPushes() => quantusPrint('This build was not signed to receive pushes: nothing to register');
}

final macPushRegistrationProvider = Provider<MacPushRegistration>(MacPushRegistration.new);

/// Keeps this Mac's registration as the person's choices and the wallet's
/// accounts are: registered while notifications are wanted and allowed, for
/// the accounts the wallet has now, and removed once they are switched off,
/// or at the start of a run on a custom network.
/// Clicks on what was pushed open what it was about.
class MacPushSync {
  MacPushSync(this._ref) {
    _ref.listen(desktopLocalNotificationsProvider, (_, _) => _changed());
    _ref.listen(notificationConfigProvider.select((config) => config.enabled), (_, _) => _changed());
    _ref.listen(remoteConfigProvider.select((config) => config.enableRemoteNotifications), (_, _) => _changed());
    _ref.listen(accountsProvider, (_, _) => _changed());
    _ref.listen(multisigAccountsProvider, (_, _) => _changed());
    unawaited(_listenToClicks());
    _changed();
  }

  final Ref _ref;

  /// Whether a look at what changed is already waiting its turn.
  var _isQueued = false;
  Future<void> _turn = Future.value();

  Future<void> _listenToClicks() async {
    try {
      await _ref.read(macPushProvider).listenToClicks((payload) => _ref.read(notificationClickProvider).open(payload));
    } catch (e) {
      quantusPrint('Listening for clicks on pushed notifications failed: $e');
      if (_ref.mounted) _ref.read(telemetryProvider).sendError('desktop_push_clicks_unavailable', error: e);
    }
  }

  /// One registration or removal at a time, each for the state it finds.
  void _changed() {
    if (_isQueued) return;
    _isQueued = true;
    _turn = _turn.then((_) {
      _isQueued = false;
      return _reconcile();
    });
  }

  /// Brings the push service to what is wanted now. [MacPushRegistration]
  /// knows what it holds, and changes that only once it said so: a change
  /// that failed is tried again at the next change looked at, or at the next
  /// launch.
  Future<void> _reconcile() async {
    if (!_ref.mounted) return;
    final registration = _ref.read(macPushRegistrationProvider);
    if (!registration.isWanted) {
      await registration.removeIfHeld();
      return;
    }
    try {
      await registration.register();
    } catch (e) {
      quantusPrint('Registering this Mac with the push service failed: $e');
      if (_ref.mounted) _ref.read(telemetryProvider).sendError('desktop_push_register_failed', error: e);
    }
  }
}

/// Started with the app, on a Mac: Windows and Linux have no push service
/// that reaches a closed app.
final macPushSyncProvider = Provider<MacPushSync?>(
  (ref) => defaultTargetPlatform == TargetPlatform.macOS ? MacPushSync(ref) : null,
);
