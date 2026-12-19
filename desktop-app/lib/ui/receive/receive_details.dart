import 'dart:async';
import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/share_service.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/checkphrase_info.dart';
import 'package:quantus_desktop_wallet/ui/components/copy_action.dart';
import 'package:quantus_desktop_wallet/ui/components/notice_box.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/utils/receive_address.dart';

/// Where [account] is paid, as Home shows it beside or under the balance: its
/// QR code, the address with Share and Copy, and the address's checkphrase
/// with its explainer and Copy. The address is never shortened: it wraps.
///
/// The encrypted account is paid at its next unused deposit address, and
/// says why that address changes; once the one shown has been paid, the
/// next one takes its place, the one shown staying until it is known.
///
/// It is for one account: give each account its own (a key).
class ReceiveDetails extends ConsumerStatefulWidget {
  const ReceiveDetails({super.key, required this.account, this.qrAbove = false});

  final BaseAccount account;

  /// The QR code above the text, where the whole address does not fit beside
  /// it ([widthBeside]).
  final bool qrAbove;

  static const copyAddressKey = Key('receive-copy-address');
  static const copyCheckphraseKey = Key('receive-copy-checkphrase');
  static const shareKey = Key('receive-share');
  static const encryptedNoticeKey = Key('receive-encrypted-notice');

  /// The room around the details, inside their part of the panel.
  static const padding = EdgeInsets.fromLTRB(22, 16, 22, 18);

  static const double _qrSize = 112;
  static const double _qrGap = 24;

  /// The least width of the text beside the QR code, which holds each
  /// label with its actions at the end of its line (Share and Copy).
  static const double _textLeast = 300;

  /// How the address and the checkphrase are drawn.
  static TextStyle valueStyle(BuildContext context) => context.themeTextV3.dataAddressLarge.copyWith(height: 1.4);

  /// The width the details need to show [address] whole on one line, with
  /// the QR code beside it, and no less than room for the labels' actions.
  static double widthBeside(BuildContext context, String address) {
    final painter = TextPainter(
      text: TextSpan(text: address, style: valueStyle(context)),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width.ceilToDouble();
    painter.dispose();
    return padding.horizontal + _qrSize + _qrGap + math.max(width, _textLeast);
  }

  @override
  ConsumerState<ReceiveDetails> createState() => _ReceiveDetailsState();
}

class _ReceiveDetailsState extends ConsumerState<ReceiveDetails> {
  /// The address shown; null until the first is known.
  String? _address;

  /// Why the address could not be worked out. A paid address is not shown
  /// in its place: it is not to be paid again.
  Object? _error;

  /// The latest lookup: an earlier one that ends after it is not shown.
  int _lookup = 0;

  /// The encrypted account's next deposit index the address shown is for.
  int? _depositIndex;

  /// The address's checkphrase, once it has been looked up.
  String? _checkphrase;

  bool get _isEncrypted => isEncryptedAccount(widget.account);

  int get _walletIndex => (widget.account as Account).walletIndex;

  @override
  void initState() {
    super.initState();
    if (_isEncrypted) {
      _depositIndex = ref.read(encryptedStateProvider(_walletIndex)).value?.nextIndex;
      unawaited(_lookUp());
    } else {
      // Any other account is paid at its own address, known at once.
      _address = widget.account.accountId;
    }
  }

  Future<void> _lookUp() async {
    final lookup = ++_lookup;
    try {
      final address = await receiveAddress(ref.read, widget.account);
      if (!mounted || lookup != _lookup) return;
      setState(() {
        if (address != _address) _checkphrase = null;
        _address = address;
        _error = null;
      });
    } catch (error) {
      if (!mounted || lookup != _lookup) return;
      setState(() {
        _address = null;
        _checkphrase = null;
        _error = error;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isEncrypted) {
      // A deposit to the address shown moves the account on to its next
      // one: look it up then, and not on every reading of the account. The
      // first reading counts too: the address shown before it is the one
      // saved last, which the account's load may since have found paid. A
      // lookup that failed is tried again at the next reading, a refresh's.
      ref.listen(encryptedStateProvider(_walletIndex), (_, next) {
        final index = next.value?.nextIndex;
        if (index == null || (index == _depositIndex && _error == null)) return;
        _depositIndex = index;
        unawaited(_lookUp());
      });
    }

    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final address = _address;

    final Widget body;
    if (address != null) {
      body = _details(context, address);
    } else if (_error case final error?) {
      body = Text(l10n.receiveErrorLoadingAccount('$error'), style: text.body.copyWith(color: colors.semanticEmber));
    } else {
      body = const SizedBox(
        height: ReceiveDetails._qrSize,
        child: Center(child: Loader()),
      );
    }
    return Padding(padding: ReceiveDetails.padding, child: body);
  }

  Widget _details(BuildContext context, String address) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final labelStyle = text.labelChip.copyWith(color: colors.textMuted2, letterSpacing: 2, height: 1);
    final valueStyle = ReceiveDetails.valueStyle(context);
    // Only macOS has a share picker to hand the address to.
    final canShare = defaultTargetPlatform == TargetPlatform.macOS;
    final checkphrase = _checkphrase;

    final texts = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _LabelRow(
          label: CapsText(
            _isEncrypted ? l10n.desktopReceiveDepositAddressLabel : l10n.receiveYourAddressLabel,
            style: labelStyle,
          ),
          actions: [
            if (canShare)
              Builder(
                builder: (button) => ToolbarAction.symbol(
                  key: ReceiveDetails.shareKey,
                  symbol: CupertinoIcons.square_arrow_up,
                  label: l10n.componentShare,
                  onPressed: () => ref.read(shareTextProvider)(address, origin: button.sharePositionRect()),
                ),
              ),
            CopyAction(
              actionKey: ReceiveDetails.copyAddressKey,
              text: address,
              copyLabel: l10n.receiveCopy,
              copiedLabel: l10n.desktopCopied,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(address, style: valueStyle.copyWith(color: colors.textContent)),
        const SizedBox(height: 14),
        _LabelRow(
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(child: CapsText(l10n.componentCheckphraseLabel, style: labelStyle)),
              if (checkphrase != null)
                CheckphraseInfoButton(
                  phrase: checkphrase,
                  body: l10n.desktopCheckphraseInfoBody,
                  advice: l10n.desktopCheckphraseInfoAdvice,
                ),
            ],
          ),
          actions: [
            CopyAction(
              actionKey: ReceiveDetails.copyCheckphraseKey,
              text: checkphrase,
              copyLabel: l10n.receiveCopy,
              copiedLabel: l10n.desktopCopied,
            ),
          ],
        ),
        const SizedBox(height: 6),
        CheckphraseText(
          address,
          key: ValueKey(address),
          style: valueStyle.copyWith(color: colors.semanticLilac),
          onResolved: (phrase) {
            // Not a phrase for an address no longer shown, drawn till the next frame.
            if (mounted && address == _address) setState(() => _checkphrase = phrase);
          },
        ),
        const SizedBox(height: 6),
        Text(l10n.receiveCheckphraseFootnote, style: text.caption.copyWith(color: colors.textMuted)),
      ],
    );
    final qr = SizedBox.square(
      dimension: ReceiveDetails._qrSize,
      child: FittedBox(child: QuantusQr(accountId: address)),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.qrAbove) ...[
          Align(alignment: Alignment.centerLeft, child: qr),
          const SizedBox(height: 16),
          texts,
        ] else
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: ReceiveDetails._qrGap,
            children: [
              qr,
              Expanded(child: texts),
            ],
          ),
        if (_isEncrypted) ...[
          const SizedBox(height: 12),
          NoticeBox(
            key: ReceiveDetails.encryptedNoticeKey,
            tone: colors.accentFlare,
            symbol: CupertinoIcons.lock_fill,
            child: Text(l10n.desktopReceiveEncryptedNotice, style: text.caption.copyWith(color: colors.textContent)),
          ),
        ],
      ],
    );
  }
}

/// A value's label with its actions at the end of its line.
class _LabelRow extends StatelessWidget {
  const _LabelRow({required this.label, required this.actions});

  final Widget label;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Align(alignment: Alignment.centerLeft, child: label),
        ),
        ToolbarActionRow(edge: ToolbarActionEdge.trailing, spacing: 0, children: actions),
      ],
    );
  }
}
