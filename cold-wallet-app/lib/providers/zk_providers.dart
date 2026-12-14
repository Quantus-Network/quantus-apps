import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Parses and validates an offline ZK payment request inside Rust before the
/// cold device unlocks its sealed key.
final zkReviewProvider = FutureProvider.autoDispose.family<OfflineReview, ZkMessage>((ref, request) async {
  try {
    return await reviewOfflinePayment(body: request.body, expectedFeeBps: wormholeVolumeFeeBps);
  } catch (e) {
    quantusPrint('Rejected encrypted payment (${e.runtimeType})');
    rethrow;
  }
}, retry: (_, _) => null);
