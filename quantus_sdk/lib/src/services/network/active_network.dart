import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:quantus_sdk/src/constants/app_constants.dart';

/// A chain the wallet can run on: the nodes and indexers it reads and sends
/// through, and where it keeps what belongs to that chain alone.
@immutable
class ChainNetwork {
  const ChainNetwork({required this.rpcEndpoints, required this.graphQlEndpoints, this.storageScope = ''});

  /// The network the build was made for.
  static const ofBuild = ChainNetwork(
    rpcEndpoints: AppConstants.rpcEndpoints,
    graphQlEndpoints: AppConstants.graphQlEndpoints,
  );

  final List<String> rpcEndpoints;
  final List<String> graphQlEndpoints;

  /// Names this network in the keys and files of what belongs to one chain:
  /// multisigs, the active account, swaps, pending actions. Empty for the
  /// keys and files as they have always been named.
  final String storageScope;
}

/// The network this run of the app is on. It is the build's unless an app
/// that lets the person choose sets another with [use], once, at boot,
/// before anything has read it: nothing switches network while running.
abstract final class ActiveNetwork {
  static ChainNetwork _current = ChainNetwork.ofBuild;
  static bool _wasRead = false;

  static ChainNetwork get current {
    _wasRead = true;
    return _current;
  }

  /// Makes [network] the one this run is on. Throws once the network has
  /// been read: what read it is already on another.
  static void use(ChainNetwork network) {
    if (_wasRead) {
      throw StateError('The network is set once, at boot, before anything reads it; it was already read');
    }
    _current = network;
  }

  /// The preferences key that holds [key]'s data for this network.
  static String key(String key) => '$key$_suffix';

  /// The name of the file that holds this network's data, of those named
  /// [name] and ending in [extension].
  static String fileName(String name, String extension) => '$name$_suffix$extension';

  static String get _suffix {
    final scope = current.storageScope;
    return scope.isEmpty ? '' : '@$scope';
  }

  /// Puts a test on [network], or on the build's when null, as a new run of
  /// the app would be.
  @visibleForTesting
  static void debugSet(ChainNetwork? network) {
    _current = network ?? ChainNetwork.ofBuild;
    _wasRead = false;
  }
}
