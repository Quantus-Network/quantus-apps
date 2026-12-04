import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/utils/window_return.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';

/// Asks again where swaps are allowed each time the window comes back to the
/// front, as the phone does on each return to the app: the computer may have
/// moved since the answer in hand was given, asleep in a bag. The app's start
/// asks by itself, so nothing is asked here until the window has been away.
final locationRecheckProvider = Provider<void>((ref) {
  final window = listenForWindowReturn(() => unawaited(ref.read(remoteConfigProvider.notifier).syncConfig()));
  ref.onDispose(window.dispose);
});
