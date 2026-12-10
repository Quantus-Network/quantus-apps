import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/session_type.dart';
import 'package:quantus_desktop_wallet/ui/components/notice_box.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// Above a field for the wallet password: says, in an X11 session, that any
/// app can see what is typed, followed by [gap]. Nothing at all in any other
/// session.
class X11Notice extends ConsumerWidget {
  const X11Notice({super.key, required this.gap});

  final double gap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(isX11SessionProvider)) return const SizedBox.shrink();
    final colors = context.colorsV3;
    return Padding(
      padding: EdgeInsets.only(bottom: gap),
      child: NoticeBox(
        tone: colors.semanticEmber,
        symbol: CupertinoIcons.exclamationmark_triangle,
        child: Text(
          ref.watch(l10nProvider).desktopWalletPasswordX11Notice,
          style: context.themeTextV3.caption.copyWith(color: colors.textContent, height: 1.45),
        ),
      ),
    );
  }
}
