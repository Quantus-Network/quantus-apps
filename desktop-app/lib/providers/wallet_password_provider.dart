import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/wallet_password_seal.dart';

/// The app's one wallet password seal. On Linux start hands this same one
/// to the SDK's settings, so the password typed into the app opens the
/// recovery phrases the settings read.
final appWalletPasswordSeal = WalletPasswordSeal();

/// The seal the wallet password opens: [appWalletPasswordSeal].
final walletPasswordSealProvider = Provider<WalletPasswordSeal>((ref) => appWalletPasswordSeal);
