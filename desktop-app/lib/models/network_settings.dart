import 'package:flutter/foundation.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// The networks the app can run on.
enum NetworkKind { mainnet, testnet, custom }

/// A chain of the person's own: one node and one indexer.
@immutable
class CustomNetwork {
  const CustomNetwork({required this.rpcUrl, required this.indexerUrl});

  factory CustomNetwork.fromJson(Map<String, dynamic> json) =>
      CustomNetwork(rpcUrl: json['rpcUrl'] as String, indexerUrl: json['indexerUrl'] as String);

  final String rpcUrl;
  final String indexerUrl;

  Map<String, Object?> toJson() => {'rpcUrl': rpcUrl, 'indexerUrl': indexerUrl};

  @override
  bool operator ==(Object other) => other is CustomNetwork && other.rpcUrl == rpcUrl && other.indexerUrl == indexerUrl;

  @override
  int get hashCode => Object.hash(rpcUrl, indexerUrl);
}

/// The network the person chose, and whether the setting that chooses it is
/// shown. The app runs on the one stored when it starts; another choice takes
/// a relaunch.
@immutable
class NetworkSettings {
  const NetworkSettings({required this.kind, this.custom, this.isRevealed = false})
    : assert(kind != NetworkKind.custom || custom != null, 'A custom network has its URLs');

  /// What a stored file holds; a [FormatException] when it is not that.
  factory NetworkSettings.fromJson(Map<String, dynamic> json) {
    final name = json['network'];
    final kind = NetworkKind.values.where((kind) => kind.name == name).firstOrNull;
    if (kind == null) throw FormatException('Unknown network "$name"');
    final custom = json['custom'] as Map<String, dynamic>?;
    if (kind == NetworkKind.custom && custom == null) throw const FormatException('The custom network has no URLs');
    return NetworkSettings(
      kind: kind,
      custom: custom == null ? null : CustomNetwork.fromJson(custom),
      isRevealed: json['revealed'] as bool,
    );
  }

  /// The network the build was made for (`RUN_ON_TESTNET`): the one the app
  /// runs on until another is chosen.
  static const buildKind = AppConstants.runOnTestnet ? NetworkKind.testnet : NetworkKind.mainnet;

  /// With nothing stored.
  static const ofBuild = NetworkSettings(kind: buildKind);

  final NetworkKind kind;

  /// The custom network last entered, kept while a built-in one is chosen.
  final CustomNetwork? custom;

  /// Whether Settings shows the network on mainnet too.
  final bool isRevealed;

  /// These with [kind] chosen, and [custom] in place of the URLs kept.
  NetworkSettings choosing(NetworkKind kind, {CustomNetwork? custom}) {
    final urls = custom ?? this.custom;
    if (kind == NetworkKind.custom && urls == null) throw ArgumentError('A custom network has its URLs');
    return NetworkSettings(kind: kind, custom: urls, isRevealed: isRevealed);
  }

  NetworkSettings revealed() => NetworkSettings(kind: kind, custom: custom, isRevealed: true);

  Map<String, Object?> toJson() => {'network': kind.name, 'custom': custom?.toJson(), 'revealed': isRevealed};

  @override
  bool operator ==(Object other) =>
      other is NetworkSettings && other.kind == kind && other.custom == custom && other.isRevealed == isRevealed;

  @override
  int get hashCode => Object.hash(kind, custom, isRevealed);
}
