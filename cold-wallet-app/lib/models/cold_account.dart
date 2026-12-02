import 'package:quantus_sdk/quantus_sdk.dart';

/// One entry of the vault's account list: an account this build can derive,
/// or one a newer build stored with a scheme this build does not know.
sealed class VaultAccount {
  String get label;

  Map<String, dynamic> toJson();

  /// An unknown stored scheme name gives an [UnsupportedColdAccount], kept as
  /// stored; anything else a [ColdAccount].
  factory VaultAccount.fromJson(Map<String, dynamic> json) {
    final scheme = json['scheme'] as String?;
    if (DilithiumSchemeExtension.tryFromStorageName(scheme) == null) {
      return UnsupportedColdAccount(json);
    }
    return ColdAccount.fromJson(json);
  }
}

/// A vault entry whose scheme this build does not know. It cannot be derived
/// here, so it is not listed with the accounts and is written back unchanged.
class UnsupportedColdAccount implements VaultAccount {
  final Map<String, dynamic> stored;

  UnsupportedColdAccount(Map<String, dynamic> stored) : stored = Map.unmodifiable(stored);

  @override
  String get label => stored['label'] as String;

  /// The scheme name as stored.
  String get scheme => stored['scheme'] as String;

  @override
  Map<String, dynamic> toJson() => stored;
}

/// One account derived from the vault's single seed phrase.
///
/// Exactly one of [index] and [path] is set: an index fills the wallet's own
/// template for [scheme], a path is taken verbatim so a seed created elsewhere
/// can be used. [scheme] is the ML-DSA parameter set the key uses; accounts
/// stored before it was recorded are ML-DSA-87.
class ColdAccount implements VaultAccount {
  @override
  final String label;
  final int? index;
  final String? path;
  final DilithiumScheme scheme;

  /// Stored fields this build does not read, written back unchanged so a
  /// newer build's data survives a save here.
  final Map<String, dynamic> unknownFields;

  ColdAccount({required this.label, this.index, this.path, required this.scheme, this.unknownFields = const {}}) {
    if ((index == null) == (path == null)) {
      throw ArgumentError('ColdAccount needs exactly one of index or path, got index: $index, path: $path');
    }
    if (index != null && index! < 0) throw ArgumentError('Account index cannot be negative: $index');
    if (path != null && !HdWalletService.isValidPath(path!)) {
      throw ArgumentError('Not a derivation path: $path');
    }
  }

  String get derivationPath => path ?? HdWalletService.pathForIndex(index!, scheme);

  /// Whether [other] derives the same key, whatever either is called.
  bool derivesSameKey(ColdAccount other) => derivationPath == other.derivationPath && scheme == other.scheme;

  ColdAccount withLabel(String label) =>
      ColdAccount(label: label, index: index, path: path, scheme: scheme, unknownFields: unknownFields);

  /// The slot this account derives from: its index, or the index its path
  /// names when that path follows the wallet's own template for [scheme]. Null
  /// for a path from somewhere else, which the wallet's numbering says nothing
  /// about.
  ///
  /// Read by rebuilding the template rather than matching a pattern, so the
  /// template stays defined in exactly one place.
  int? get templateIndex => index ?? _templateIndexOf(derivationPath, scheme);

  static int? _templateIndexOf(String path, DilithiumScheme scheme) {
    for (final segment in path.split('/')) {
      final candidate = int.tryParse(segment.replaceAll("'", ''));
      if (candidate != null && HdWalletService.pathForIndex(candidate, scheme) == path) return candidate;
    }
    return null;
  }

  /// Scheme the signature type choice opens on for a new wallet or account.
  static const DilithiumScheme newAccountScheme = DilithiumScheme.mlDsa87;

  /// The account [text] names as an index at [scheme], or null when it is not an
  /// index. The label follows the index, so the wallet's own numbering stays
  /// predictable.
  static ColdAccount? atIndexText(String text, {required DilithiumScheme scheme}) {
    final index = int.tryParse(text.trim());
    if (index == null || index < 0) return null;
    return ColdAccount(label: 'Account ${index + 1}', index: index, scheme: scheme);
  }

  /// The account at [path] with [scheme], or null when [path] is not a
  /// derivation path. The scheme is the user's choice: a path alone does not
  /// decide it, since any path can be used with either scheme.
  static ColdAccount? atPath(String path, {required String label, required DilithiumScheme scheme}) {
    final trimmed = path.trim();
    if (!HdWalletService.isValidPath(trimmed)) return null;
    return ColdAccount(label: label, path: trimmed, scheme: scheme);
  }

  static const _schemeElements = {DilithiumScheme.mlDsa87: "0'", DilithiumScheme.mlDsa65: "1'"};

  /// The scheme a path's last element suggests — `0'` ML-DSA-87, `1'`
  /// ML-DSA-65, the convention of the wallet's own templates — or null for any
  /// other. Only a hint for the picker while a path is typed.
  static DilithiumScheme? schemeOfPath(String path) =>
      _schemeElements.entries.where((e) => e.value == path.trim().split('/').last).firstOrNull?.key;

  /// Throws [FormatException] for a scheme this build does not know; read a
  /// stored entry with [VaultAccount.fromJson], which keeps such an entry.
  factory ColdAccount.fromJson(Map<String, dynamic> json) {
    final storedScheme = json['scheme'] as String?;
    final scheme = DilithiumSchemeExtension.tryFromStorageName(storedScheme);
    if (scheme == null) throw FormatException('Unknown signature scheme: $storedScheme');
    return ColdAccount(
      label: json['label'] as String,
      index: json['index'] as int?,
      path: json['path'] as String?,
      scheme: scheme,
      unknownFields: {
        for (final entry in json.entries)
          if (!_readFields.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  static const _readFields = {'label', 'index', 'path', 'scheme'};

  /// The stored form. Known fields win over an unknown field of the same name.
  @override
  Map<String, dynamic> toJson() => {
    ...unknownFields,
    'label': label,
    if (index != null) 'index': index,
    if (path != null) 'path': path,
    'scheme': scheme.storageName,
  };
}
