import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/providers/account_balance.dart';
import 'package:quantus_desktop_wallet/providers/balances_hidden.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/hidden_amount_text.dart';
import 'package:quantus_desktop_wallet/ui/components/panel.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/receive/receive_details.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/currency_display_provider.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';

/// [account]'s balance in a panel of its own: a small label with the eye
/// that hides and shows the amounts, then the amount large with the token's
/// symbol small after it, shrunk to fit rather than cut short, and under it
/// what that is worth in the selected fiat currency once QTC has a price.
/// While the balance loads, or when it could not be read, it says so in
/// place of the amount; while balances are hidden, both amounts are masked.
///
/// Where the account [receives], the panel holds where it is paid as well
/// ([ReceiveDetails]), past a hairline: beside the balance, which keeps a
/// third, while the other two thirds hold the QR code and the whole address
/// on one line; else under it.
class BalanceCard extends ConsumerWidget {
  const BalanceCard({super.key, required this.account, required this.receives});

  final BaseAccount account;
  final bool receives;

  /// The eye that hides and shows the amounts.
  static const hideBalancesKey = Key('balance-card-hide-balances');

  /// The hairline between the balance and the receive details.
  static const splitKey = Key('balance-card-split');

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final balance = _Balance(account: account);
    if (!receives) return Panel(fillsHeight: false, child: balance);

    final hairline = context.colorsV3.borderHairline;
    return Panel(
      fillsHeight: false,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final needed = ReceiveDetails.widthBeside(context, account.accountId);
          // One for each account: what it was paid at is its own.
          Widget details({required bool qrAbove}) =>
              ReceiveDetails(key: ValueKey(account.accountId), account: account, qrAbove: qrAbove);

          if ((width - 1) * 2 / 3 >= needed) {
            return IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: balance),
                  SizedBox(
                    width: 1,
                    child: ColoredBox(key: splitKey, color: hairline),
                  ),
                  Expanded(flex: 2, child: details(qrAbove: false)),
                ],
              ),
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              balance,
              SizedBox(
                height: 1,
                child: ColoredBox(key: splitKey, color: hairline),
              ),
              details(qrAbove: width < needed),
            ],
          );
        },
      ),
    );
  }
}

/// The balance's label, eye and amounts.
class _Balance extends ConsumerWidget {
  const _Balance({required this.account});

  final BaseAccount account;

  /// The space around the balance, inside its panel.
  static const double _padding = 20;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final formatting = ref.watch(numberFormattingServiceProvider);
    final amountStyle = text.displayBalance.copyWith(color: colors.textContent);
    final fiatStyle = text.body.copyWith(color: colors.textMuted2);
    final isHidden = ref.watch(isBalanceHiddenProvider);

    return Padding(
      padding: const EdgeInsets.all(_padding),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 12,
        children: [
          Row(
            children: [
              // As the sidebar's wallet headings are drawn.
              Expanded(
                child: CapsText(
                  l10n.desktopBalanceLabel,
                  style: text.labelChip.copyWith(color: colors.textMuted2, letterSpacing: 2, height: 1),
                ),
              ),
              ToolbarAction.symbol(
                key: BalanceCard.hideBalancesKey,
                symbol: isHidden ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
                label: isHidden ? l10n.desktopMenuShowBalances : l10n.desktopMenuHideBalances,
                iconOnly: true,
                onPressed: () => unawaited(toggleBalancesHidden(ref)),
              ),
            ],
          ),
          watchAccountBalance(ref, account).when(
            loading: () => Text(l10n.commonLoading, style: amountStyle.copyWith(color: colors.textMuted)),
            error: (_, _) =>
                Text(l10n.accountsSheetBalanceUnavailable, style: amountStyle.copyWith(color: colors.textMuted)),
            data: (balance) => isHidden
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      HiddenAmountText(style: amountStyle),
                      if (fiatAmountWith(ref.watch, balance) != null) HiddenAmountText(style: fiatStyle, prefix: '≈ '),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 8,
                    children: [
                      // A balance too long for its room is drawn smaller,
                      // whole, rather than cut short.
                      FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.baseline,
                          textBaseline: TextBaseline.alphabetic,
                          spacing: 8,
                          children: [
                            Text(formatting.formatBalance(balance), style: amountStyle, maxLines: 1),
                            Text(AppConstants.tokenSymbol, style: text.bodyLarge.copyWith(color: colors.textMuted)),
                          ],
                        ),
                      ),
                      if (fiatAmountWith(ref.watch, balance) case final fiat?) Text('≈ $fiat', style: fiatStyle),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}
