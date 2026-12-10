import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/ui/components/account_label.dart';
import 'package:quantus_desktop_wallet/ui/components/approval_marks.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/summary_row.dart';
import 'package:quantus_desktop_wallet/ui/send/send_form_parts.dart';
import 'package:quantus_desktop_wallet/ui/send/send_styles.dart';
import 'package:quantus_desktop_wallet/utils/fiat_worth.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/send/send_review_row.dart';

/// Who a send pays and what it costs, as the review shows it before the send
/// and the receipt after: the recipient's whole address, then its
/// checkphrase under a label, then the account it leaves and, ruled off from
/// it, what the send costs. What is paid in all stands under them, apart
/// ([SendTotal]). Each cost says under it what it is [worth], where QTC has a
/// price.
///
/// The lines are the send's [rows]. The recipient and the amount among them
/// are left out, since they are shown above, and the total, which is
/// [SendTotal]'s; the fee gets this app's own label, [feeLabel].
///
/// A multisig's proposal is signed and paid for by a member's account, its
/// [signer], not by the multisig it leaves. Its review names that account,
/// how many approvals it needs and when it expires, then, apart, what
/// proposing costs. Its receipt, which knows how many [approvals] it has,
/// shows those in place of how many are needed, and leaves the costs to the
/// total.
class SendSummary extends StatelessWidget {
  const SendSummary({
    super.key,
    required this.l10n,
    required this.recipient,
    required this.from,
    required this.rows,
    required this.feeLabel,
    this.signer,
    this.approvals,
    this.worth,
  });

  final AppLocalizations l10n;
  final String recipient;

  /// The account the send leaves.
  final BaseAccount from;
  final List<SendReviewRow> rows;
  final String feeLabel;

  /// The account that signs a proposal and pays what it costs.
  final Account? signer;

  /// How many approvals a submitted proposal has.
  final int? approvals;

  /// What the costs are worth; null where QTC has no price.
  final FiatWorth? worth;

  /// A submitted proposal's receipt.
  bool get _isProposalReceipt => signer != null && approvals != null;

  /// What a proposal's lines need of its signer.
  Account get _signer => signer ?? (throw StateError('A proposal\'s rows were given no account that signs it.'));

  static bool _isCost(SendReviewRow row) =>
      row.kind == SendReviewRowKind.fee ||
      row.kind == SendReviewRowKind.deposit ||
      row.kind == SendReviewRowKind.charge;

  /// The figure of [row], with what it is [worth] under it where both are
  /// known.
  static Widget _figureWithWorth(BuildContext context, SendReviewRow row, FiatWorth? worth, {bool isStrong = false}) {
    final raw = _raw(row);
    final figure = FigureText(_figure(row), isStrong: isStrong);
    if (raw == null || worth == null) return figure;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        figure,
        const SizedBox(height: 2),
        Text(worth(raw), style: context.themeTextV3.caption.copyWith(color: context.colorsV3.textMuted2)),
      ],
    );
  }

  /// The amount of [row] in planck, where it has one to be worth something.
  static BigInt? _raw(SendReviewRow row) => row is SendReviewText ? row.raw : null;

  /// The figure of a line that is one.
  static String _figure(SendReviewRow row) => switch (row) {
    SendReviewText(:final value) => value,
    SendReviewAddress() ||
    SendReviewExpiry() ||
    SendReviewThreshold() => throw UnsupportedError('The desktop app draws no figure for $row.'),
  };

  /// The line of [row], or null for a row this summary leaves out.
  Widget? _line(BuildContext context, SendReviewRow row) {
    final colors = context.colorsV3;

    switch (row) {
      case SendReviewThreshold(:final threshold, :final signers):
        final approved = approvals;
        return SummaryRow(
          label: Text(
            approved == null ? l10n.desktopProposeApprovalsNeeded : l10n.desktopProposeApprovals,
            style: context.sendBody(),
          ),
          value: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ApprovalMarks(approved: approved ?? 0, needed: threshold),
              const SizedBox(width: 9),
              FigureText(
                approved == null
                    ? l10n.desktopProposeCountOf(threshold, signers)
                    : l10n.desktopProposeCountOf(approved, threshold),
              ),
            ],
          ),
        );
      case SendReviewExpiry(:final expiry):
        final date = expiry.estimatedDateTime;
        return SummaryRow(
          label: Text(l10n.desktopProposeExpires, style: context.sendBody()),
          // The date it stands for leads; until it is known the block does.
          value: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (date != null) ...[Flexible(child: FigureText(date)), const SizedBox(width: 10)],
              Text(
                expiry.blockLabel,
                style: context.sendBody(color: date == null ? colors.textContent : colors.textMuted2),
              ),
            ],
          ),
        );
      case SendReviewAddress() || SendReviewText():
        break;
    }

    switch (row.kind) {
      case SendReviewRowKind.recipient || SendReviewRowKind.amount || SendReviewRowKind.total:
        return null;
      case SendReviewRowKind.signer:
        if (_isProposalReceipt) return null;
        return SummaryRow(
          label: Text(l10n.desktopProposeProposedBy, style: context.sendBody()),
          value: AccountLabel(account: _signer, revealsAddress: true),
        );
      case SendReviewRowKind.fee:
        if (_isProposalReceipt) return null;
        return _costRow(context, feeLabel, row);
      case SendReviewRowKind.deposit:
        if (_isProposalReceipt) return null;
        return _costLine(
          row,
          SummaryRow(
            label: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(l10n.desktopProposeDeposit, style: context.sendBody()),
                const SizedBox(width: 10),
                QuantusBadge(label: l10n.multisigProposeDepositRefundableNote, tone: BadgeTone.sage),
              ],
            ),
            value: _figureWithWorth(context, row, worth),
          ),
        );
      case SendReviewRowKind.charge:
        if (_isProposalReceipt) return null;
        return _costRow(context, l10n.desktopProposeFee, row);
      case SendReviewRowKind.detail:
        return FigureRow(label: row.label, value: _figure(row));
    }
  }

  /// A cost's line: its [label], and its figure with what it is worth.
  Widget _costRow(BuildContext context, String label, SendReviewRow row) => _costLine(
    row,
    SummaryRow(
      label: Text(label, style: context.themeTextV3.body.copyWith(color: context.colorsV3.textMuted)),
      value: _figureWithWorth(context, row, worth),
    ),
  );

  /// A cost's [line], with room above its figure and below its worth where it
  /// has one, so the worth does not touch the figure of the next cost.
  Widget _costLine(SendReviewRow row, Widget line) =>
      worth != null && _raw(row) != null ? Padding(padding: SummaryRow.padding, child: line) : line;

  @override
  Widget build(BuildContext context) {
    // What the send costs stands apart from who sends it.
    final firstCost = rows.where(_isCost).firstOrNull;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CapsText(l10n.sendTxSubmittedToLabel, style: context.sendCaps()),
        const SizedBox(height: 10),
        SendRecipient(address: recipient, checkphraseLabel: l10n.desktopSendCheckphrase),
        const SizedBox(height: 20),
        const MenuDivider(),
        const SizedBox(height: 4),
        SummaryRow(
          label: Text(l10n.activityTxFrom, style: context.sendBody()),
          value: AccountLabel(account: from, revealsAddress: true),
        ),
        for (final row in rows)
          if (_line(context, row) case final line?) ...[
            if (identical(row, firstCost)) ...[const MenuDivider(), const SizedBox(height: 4)],
            line,
          ],
      ],
    );
  }
}

/// What a send's [rows] say is paid in all, under a line of its own: the
/// figure after [label], or after the name of the [signer] and [label] where
/// another account than the one the send leaves pays it, a proposal's member.
/// What it is [worth] stands under the figure, where QTC has a price.
class SendTotal extends StatelessWidget {
  const SendTotal({super.key, required this.rows, required this.label, this.signer, this.updating = false, this.worth})
    : _loading = false;

  /// What is paid, not known yet: its line, turning where the figure will
  /// stand.
  const SendTotal.loading({super.key, required this.label, this.signer})
    : rows = const [],
      _loading = true,
      updating = false,
      worth = null;

  final List<SendReviewRow> rows;
  final String label;
  final Account? signer;

  /// What the total is worth; null where QTC has no price.
  final FiatWorth? worth;

  /// What is paid is the figure before, standing while the new one is
  /// worked out: it turns beside it.
  final bool updating;
  final bool _loading;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final signer = this.signer;
    // Null for the figure not known yet.
    final totals = _loading
        ? const <SendReviewRow?>[null]
        : [for (final row in rows.where((row) => row.kind == SendReviewRowKind.total)) row];
    if (totals.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const MenuDivider(),
        const SizedBox(height: 4),
        for (final total in totals)
          if (signer == null)
            switch (total) {
              null => FigureRow.loading(label: label, isStrong: true),
              _ when updating || worth == null => FigureRow(
                label: label,
                value: SendSummary._figure(total),
                isStrong: true,
                updating: updating,
              ),
              _ => SummaryRow(
                label: Text(label, style: text.body.copyWith(color: colors.textContent)),
                value: SendSummary._figureWithWorth(context, total, worth, isStrong: true),
              ),
            }
          else
            // The figure is whole whatever the account is called: the name
            // takes what is left of the line, and is cut short there.
            Padding(
              padding: SummaryRow.padding,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Flexible(
                          child: AccountLabel(
                            account: signer,
                            style: text.bodyEmphasis.copyWith(color: colors.textContent),
                            revealsAddress: true,
                          ),
                        ),
                        // A word's space after the name.
                        const SizedBox(width: 4),
                        Text(label, style: text.bodyEmphasis.copyWith(color: colors.textContent)),
                      ],
                    ),
                  ),
                  const SizedBox(width: SummaryRow.gap),
                  if (total == null)
                    const FigureLoader()
                  else if (updating)
                    Flexible(child: UpdatingFigure(SendSummary._figure(total), isStrong: true))
                  else
                    SendSummary._figureWithWorth(context, total, worth, isStrong: true),
                ],
              ),
            ),
      ],
    );
  }
}
