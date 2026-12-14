import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_cold_wallet/providers/connectivity_provider.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

final zkNetworkProvider = StateProvider.autoDispose<String>((ref) => knownNetworks.keys.first);
final zkStartProvider = Provider.autoDispose<TextEditingController>((ref) {
  final controller = TextEditingController(text: '0');
  ref.onDispose(controller.dispose);
  return controller;
});

final zkReviewProvider = FutureProvider.autoDispose.family<OfflineReview, ZkMessage>((ref, request) async {
  try {
    return await reviewOfflinePayment(body: request.body);
  } catch (e) {
    quantusPrint('Rejected encrypted payment (${e.runtimeType})');
    rethrow;
  }
}, retry: (_, _) => null);

typedef ViewingPage = ({String genesis, String start, int size});

final zkPageProvider = StateProvider.autoDispose.family<int, Object>((ref, key) => 0);

/// A new route represents one explicit approval. Rebuilds and QR page changes
/// must never unlock the device again or start a second prover.
final zkOutputProvider = FutureProvider.autoDispose.family<List<ZkMessage>, Object>((ref, action) async {
  void requireOffline() {
    if (!ref.mounted || ref.read(isOnlineProvider)) throw StateError('Offline operation stopped');
  }

  try {
    requireOffline();
    final wallet = ref.read(walletControllerProvider.notifier);
    if (action is ViewingPage) {
      final start = int.parse(action.start);
      final size = action.size;
      zkCheck(start >= 0 && start + size <= 1 << 31, 'Invalid address range');
      final data = await wallet.useEncryptedKey(
        () => sealedViewPage(
          startReceive: start,
          receive: size,
          startChange: start,
          change: size,
          prompt: 'Share encrypted account viewing data',
        ),
      );
      final account = AddressExtension.ss58AddressFromBytes(data.sublist(0, 32));
      final spec = [...zkNumber(start, 4), ...zkNumber(size, 2)];
      return [
        ZkMessage(ZkKind.view, action.genesis, account, Uint8List.fromList([...spec, ...spec, ...data.sublist(32)])),
      ];
    }
    final request = action as ZkMessage;
    final account = AddressExtension.accountIdFromSs58(request.account);
    if (request.kind == ZkKind.sync) {
      return request.replies(
        await wallet.useEncryptedKey(
          () => sealedViewSync(account: account, ranges: request.ranges(), prompt: 'Share deposit nullifiers'),
        ),
      );
    }
    zkCheck(request.kind == ZkKind.payment, 'Expected a payment');
    final dir = await CircuitManager.getCircuitDirectory();
    await CircuitManager().ensureAt(dir);
    requireOffline();
    final proof = await wallet.useEncryptedKey(
      () =>
          sealedOfflinePayment(account: account, body: request.body, binsDir: dir, prompt: 'Approve encrypted payment'),
    );
    return [request.reply(ZkKind.proof, proof)];
  } catch (e) {
    quantusPrint('Offline wallet operation failed (${e.runtimeType})');
    rethrow;
  }
}, retry: (_, _) => null);

final zkFramesProvider = Provider.autoDispose.family<List<String>, ZkMessage>(
  (ref, page) => encodeUrForQr(data: page.encode(), maxFragmentLength: page.kind == ZkKind.proof ? 800 : 300),
);
