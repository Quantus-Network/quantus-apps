import 'dart:async';

import 'package:quantus_desktop_wallet/models/network_settings.dart';
import 'package:quantus_desktop_wallet/services/network_probe.dart';
import 'package:quantus_desktop_wallet/services/network_settings_store.dart';

/// A network file kept in memory. [writes] holds what was written, in order;
/// with a [writeFailure] nothing is.
class FakeNetworkSettingsStore implements NetworkSettingsStore {
  FakeNetworkSettingsStore([this.stored = NetworkSettings.ofBuild]);

  NetworkSettings stored;
  Object? writeFailure;
  final List<NetworkSettings> writes = [];

  @override
  Future<NetworkSettings> read() async => stored;

  @override
  Future<void> write(NetworkSettings settings) async {
    if (writeFailure case final failure?) throw failure;
    writes.add(settings);
    stored = settings;
  }
}

/// A node on the chain "Quantus Local" at block 1204, and an indexer, that
/// both answer.
const answeringNetwork = NetworkCheck(node: NodeAnswer(chain: 'Quantus Local', block: 1204), indexerAnswers: true);

/// A node that answers and an indexer that does not.
const indexerDown = NetworkCheck(node: NodeAnswer(chain: 'Quantus Local', block: 1204), indexerAnswers: false);

/// A node that gives no answer, so that the indexer is not asked.
const nodeDown = NetworkCheck(node: null, indexerAnswers: null);

/// Answers every check with [answer], once [hold] has completed if one is
/// set. [checked] holds the networks it was asked about.
class FakeNetworkProbe implements NetworkProbe {
  FakeNetworkProbe([this.answer = answeringNetwork]);

  NetworkCheck answer;
  Completer<void>? hold;
  final List<CustomNetwork> checked = [];

  @override
  Duration get timeout => Duration.zero;

  @override
  Future<NetworkCheck> check(CustomNetwork network) async {
    checked.add(network);
    await hold?.future;
    return answer;
  }
}
