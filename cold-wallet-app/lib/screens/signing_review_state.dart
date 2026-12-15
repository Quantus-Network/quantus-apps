import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/components/signature_qr_view.dart';
import 'package:quantus_cold_wallet/providers/wallet_providers.dart';
import 'package:quantus_cold_wallet/screens/rejected_screen.dart';
import 'package:quantus_cold_wallet/services/vault_service.dart';
import 'package:quantus_cold_wallet/ui/asker.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';

/// The approve and reject half of a signing review, the same for every chain.
mixin SigningReviewState<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool signing = false;
  bool signatureShown = false;
  String? signError;

  Future<void> approve(Future<Uint8List> Function(WalletController wallet) sign) async {
    if (signing) return;
    setState(() {
      signing = true;
      signError = null;
    });
    final Uint8List signed;
    try {
      signed = await sign(ref.read(walletControllerProvider.notifier));
    } on VaultAccessCancelled {
      _refuse('Cancelled. Nothing was signed.');
      return;
    } on KeyRefused catch (e) {
      _refuse(e.message);
      return;
    } catch (e, st) {
      debugPrint('Signing failed: $e\n$st');
      _refuse('Signing failed: $e');
      return;
    }
    if (!mounted) return;
    setState(() => signing = false);
    showSignature(signed);
  }

  void _refuse(String message) {
    if (!mounted) return;
    setState(() {
      signing = false;
      signError = message;
    });
  }

  /// The screen that shows [signed], the wallet's `signature ‖ public key`,
  /// to whoever asked for it.
  Widget signatureView(Uint8List signed) => SignatureQrView(signed: signed);

  /// Step 3. From here on, this device has handed out a signature.
  @visibleForTesting
  void showSignature(Uint8List signed) {
    setState(() => signatureShown = true);
    // Built once: a NEAR Signer answer keys its frames by its own identity.
    final view = signatureView(signed);
    Navigator.push(context, MaterialPageRoute(builder: (_) => view));
  }

  /// Who asked.
  Asker get asker => Asker.phone;

  /// What for, as the outcome screens name it.
  String get what => 'transaction';

  void reject() => Navigator.pushReplacement(
    context,
    MaterialPageRoute(
      builder: (_) => RejectedScreen(signatureShown: signatureShown, asker: asker, what: what),
    ),
  );

  /// Why the last approval signed nothing, for the end of a review.
  List<Widget> get signErrorRows => [
    if (signError case final error?) ...[
      const SizedBox(height: 16),
      Text(
        error,
        style: context.themeTextV3.caption.copyWith(color: context.colorsV3.semanticEmber),
        textAlign: TextAlign.center,
      ),
    ],
  ];

  /// Approve and reject, the same under every review. [onApprove] is null
  /// while there is nothing to approve yet.
  Widget reviewActions({required VoidCallback? onApprove}) => ScaffoldBaseBottomContent(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        QuantusButton.simple(
          label: 'Approve and Sign',
          padding: coldButtonPadding,
          isLoading: signing,
          onTap: signing ? null : onApprove,
        ),
        const SizedBox(height: 8),
        QuantusButton.simple(
          label: "It doesn't match",
          variant: ButtonVariant.underline,
          padding: const EdgeInsets.symmetric(vertical: 12),
          textStyle: context.themeTextV3.bodyEmphasis.copyWith(color: context.colorsV3.semanticEmber),
          onTap: reject,
        ),
      ],
    ),
  );
}
