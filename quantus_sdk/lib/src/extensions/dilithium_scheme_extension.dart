import 'package:quantus_sdk/generated/bell/types/qp_dilithium_crypto/types/dilithium65_signature_with_public.dart';
import 'package:quantus_sdk/generated/bell/types/qp_dilithium_crypto/types/dilithium87_signature_with_public.dart';
import 'package:quantus_sdk/src/rust/api/crypto.dart';

/// Scheme-dependent constants, in one place. Conventions match quantus-cli.
extension DilithiumSchemeExtension on DilithiumScheme {
  /// Scheme new wallets and accounts use.
  static const DilithiumScheme current = DilithiumScheme.mlDsa87;

  /// Variant index of the chain's `DilithiumSignatureScheme`, written into every signed extrinsic.
  int get signatureTypeByte => switch (this) {
    DilithiumScheme.mlDsa87 => 0,
    DilithiumScheme.mlDsa65 => 1,
  };

  /// Trailing hardened index of the transparent derivation path (`.../0'` for 87, `.../1'` for 65).
  int get derivationAddressIndex => switch (this) {
    DilithiumScheme.mlDsa87 => 0,
    DilithiumScheme.mlDsa65 => 1,
  };

  /// Name persisted in account storage, same as quantus-cli's `scheme` field.
  String get storageName => switch (this) {
    DilithiumScheme.mlDsa65 => 'ml-dsa-65',
    DilithiumScheme.mlDsa87 => 'ml-dsa-87',
  };

  /// The scheme stored as [name], or null when this build does not know it (a
  /// newer build wrote it). Accounts stored before the scheme was recorded are
  /// ML-DSA-87.
  static DilithiumScheme? tryFromStorageName(String? name) {
    if (name == null) return DilithiumScheme.mlDsa87;
    return DilithiumScheme.values.where((s) => s.storageName == name).firstOrNull;
  }

  /// Bytes of `signature ++ publicKey`, the payload every signed extrinsic
  /// carries. Read from the chain metadata's fixed-size codec, so it always
  /// matches the wire format the runtime expects.
  int get signatureWithPublicKeyBytes => switch (this) {
    DilithiumScheme.mlDsa65 => Dilithium65SignatureWithPublic.codec.sizeHint(
      const Dilithium65SignatureWithPublic(bytes: []),
    ),
    DilithiumScheme.mlDsa87 => Dilithium87SignatureWithPublic.codec.sizeHint(
      const Dilithium87SignatureWithPublic(bytes: []),
    ),
  };

  /// The scheme whose `signature ++ publicKey` is [length] bytes long.
  static DilithiumScheme forSignatureWithPublicKeyLength(int length) => DilithiumScheme.values.firstWhere(
    (s) => s.signatureWithPublicKeyBytes == length,
    orElse: () => throw FormatException('No ML-DSA scheme has a $length-byte signature with public key'),
  );
}
