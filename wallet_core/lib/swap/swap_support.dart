import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/swap/swap_progress.dart';

/// Maximum characters accepted by the `description` field on near.com/support
/// and by Senoti's `POST /api/swap-support-reports`.
const swapSupportMaxDescriptionLength = 5000;

/// Maximum characters accepted by Senoti for the user's free-form note.
const swapSupportMaxUserNoteLength = 2000;

/// Maximum characters accepted by Senoti for error/reason strings.
const _maxErrorLength = 500;

/// Maximum tx hashes sent per side to Senoti.
const _maxTxHashes = 20;

/// Maximum encoded size of `signed_quote` accepted by Senoti.
const _maxSignedQuoteBytes = 16384;

/// How long the app waits on Senoti to record a support receipt before
/// continuing to the 1Click support form anyway.
const swapSupportReceiptTimeout = Duration(seconds: 8);

/// Opens the description of a request made from the swap test harness.
const swapSupportTestNotice = 'TEST REQUEST, PLEASE IGNORE: not a real swap';

/// Link to [swap] on the NEAR Intents explorer, keyed by its deposit address.
String swapExplorerUrl(ActiveSwap swap) =>
    '${AppConstants.nearIntentsExplorerBaseUrl}/transactions/${Uri.encodeComponent(swap.order.depositAddress)}';

/// What [quote] swaps, as its support sheet names it: the exact amount paid
/// and the amount quoted for it.
String swapSupportPair(AppLocalizations l10n, NumberFormattingService fmt, SwapQuote quote) =>
    '${formatSwapAmount(l10n, fmt, quote.amountIn, quote.fromToken, exact: true)} → '
    '${formatSwapAmount(l10n, fmt, quote.amountOut, quote.toToken)}';

/// Prepared 1Click support form link and matching Senoti receipt for one swap.
@immutable
class SwapSupportReport {
  const SwapSupportReport({
    required this.explorerUrl,
    required this.description,
    required this.formUri,
    required this.senotiPayload,
  });

  final String explorerUrl;
  final String description;
  final Uri formUri;
  final Map<String, Object?> senotiPayload;
}

/// Removes characters rejected by near.com/support (`<` and `>` fail its
/// `/^[^<>]*$/` check) and disallowed ASCII control characters, then caps to
/// [maxLength].
String sanitizeForOneClickForm(String text, {int maxLength = swapSupportMaxDescriptionLength}) {
  final cleaned = _stripDisallowedControlChars(text).replaceAll('<', '(').replaceAll('>', ')').trim();
  return _truncate(cleaned, maxLength);
}

/// Builds the pre-filled 1Click support form URL (`https://near.com/support`)
/// and the matching Senoti receipt payload from everything the app knows about
/// [swap]. One for a swap the test harness made up ([isTest]) says so first, so
/// that NEAR can tell it from a real request.
SwapSupportReport buildSwapSupportReport({
  required ActiveSwap swap,
  required NumberFormattingService fmt,
  required String app,
  required DateTime now,
  String? appVersion,
  String? userNote,
  Map<String, dynamic>? signedQuote,
  bool isTest = false,
}) {
  final order = swap.order;
  final quote = order.quote;
  final from = quote.fromToken;
  final to = quote.toToken;
  final explorerUrl = swapExplorerUrl(swap);
  final trimmedNote = _optionalText(userNote, maxLength: swapSupportMaxUserNoteLength);
  final cleanAppVersion = _optionalSingleLine(appVersion, maxLength: 64);
  final cleanRefundReason = _optionalText(order.refundReason, maxLength: _maxErrorLength);
  final cleanPollError = _optionalText(swap.pollError, maxLength: _maxErrorLength);

  final fromAmount = '${fmt.formatExactAmount(quote.amountIn, decimals: from.decimals)} ${from.symbol}';
  final toAmountExpected = '${fmt.formatAmount(quote.amountOut, decimals: to.decimals)} ${to.symbol}';
  final toAmountActual = order.amountOut == null
      ? null
      : '${fmt.formatAmount(order.amountOut!, decimals: to.decimals)} ${to.symbol}';
  final minOutFormatted = '${fmt.formatAmount(quote.minAmountOut, decimals: to.decimals)} ${to.symbol}';
  final refundedFormatted = order.refundedAmount == null
      ? null
      : '${fmt.formatAmount(order.refundedAmount!, decimals: from.decimals)} ${from.symbol}';

  final overdue = swap.overdue(now);
  final elapsed = formatSwapElapsed(swap.elapsedAt(now));
  final statusSummary = [order.status.wire, if (overdue) 'overdue', 'elapsed $elapsed'].join(', ');

  final depositMethod = swap.depositByHand
      ? 'External wallet deposit (marked sent: ${swap.depositSent ? 'yes' : 'no'})'
      : 'Sent directly from Quantus Wallet';

  final lines = <String>[
    if (isTest) swapSupportTestNotice,
    'Quantus Wallet swap support request',
    if (trimmedNote != null) ...['', 'User note:', trimmedNote],
    '',
    'What happened:',
    '- Status: $statusSummary',
    '- Deposit method: $depositMethod',
    if (cleanRefundReason != null) '- Refund reason: $cleanRefundReason',
    if (cleanPollError != null) '- Status poll error: $cleanPollError',
    '',
    'Swap details:',
    '- From: $fromAmount (${from.networkName}, assetId: ${from.assetId}, raw: ${quote.amountIn})',
    '- To: $toAmountExpected (${to.networkName}, assetId: ${to.assetId}, raw expected: ${quote.amountOut}, min: $minOutFormatted / ${quote.minAmountOut})',
    if (toAmountActual != null) '- Actual payout: $toAmountActual (raw: ${order.amountOut})',
    if (refundedFormatted != null) '- Refunded: $refundedFormatted (raw: ${order.refundedAmount})',
    '- Swap type: ${quote.swapType.wire}',
    '',
    '1Click IDs and addresses:',
    '- Deposit address (1Click swap ID): ${order.depositAddress}',
    if (quote.depositMemo != null && quote.depositMemo!.isNotEmpty) '- Deposit memo: ${quote.depositMemo}',
    '- Correlation ID: ${quote.correlationId}',
    '- Refund address: ${quote.refundAddress}',
    '- Recipient address: ${quote.recipient}',
    '- Quantus account: ${swap.accountId}',
    '',
    'Transactions and timestamps:',
    if (swap.depositTxHash != null && swap.depositTxHash!.isNotEmpty) '- Deposit tx hash: ${swap.depositTxHash}',
    if (order.originTxHashes.isNotEmpty) '- Origin tx hashes: ${order.originTxHashes.join(', ')}',
    if (order.destinationTxHashes.isNotEmpty) '- Destination tx hashes: ${order.destinationTxHashes.join(', ')}',
    '- Started at: ${swap.startedAt.toUtc().toIso8601String()}',
    if (swap.depositSeenAt != null) '- Deposit seen at: ${swap.depositSeenAt!.toUtc().toIso8601String()}',
    '- Deadline: ${quote.deadline.toUtc().toIso8601String()}',
    if (swap.settledAt != null) '- Settled at: ${swap.settledAt!.toUtc().toIso8601String()}',
    '- Explorer: $explorerUrl',
    '- App: ${cleanAppVersion == null ? app : '$app ($cleanAppVersion)'}',
  ];

  final description = sanitizeForOneClickForm(lines.join('\n'));

  final formUri = Uri.parse(
    AppConstants.oneClickSupportUrl,
  ).replace(queryParameters: {'transactionLink': explorerUrl, 'description': description});

  final validSignedQuote = _boundedSignedQuote(signedQuote);

  final senotiPayload = <String, Object?>{
    'app': app,
    'app_version': cleanAppVersion,
    'deposit_address': order.depositAddress,
    'deposit_memo': quote.depositMemo == null || quote.depositMemo!.isEmpty ? null : quote.depositMemo,
    'correlation_id': quote.correlationId,
    'quote_signature': quote.signature.isEmpty ? null : quote.signature,
    'from_symbol': from.symbol,
    'from_network': from.network,
    'from_asset_id': from.assetId,
    'to_symbol': to.symbol,
    'to_network': to.network,
    'to_asset_id': to.assetId,
    'swap_type': quote.swapType.wire,
    'amount_in': quote.amountIn.toString(),
    'amount_out_expected': quote.amountOut.toString(),
    'amount_out_actual': order.amountOut?.toString(),
    'min_amount_out': quote.minAmountOut.toString(),
    'refunded_amount': order.refundedAmount?.toString(),
    'refund_address': quote.refundAddress,
    'recipient_address': quote.recipient,
    'account_id': swap.accountId,
    'swap_status': order.status.wire,
    'refund_reason': cleanRefundReason,
    'poll_error': cleanPollError,
    'deposit_by_hand': swap.depositByHand,
    'deposit_sent': swap.depositSent,
    'deposit_tx_hash': swap.depositTxHash == null || swap.depositTxHash!.isEmpty ? null : swap.depositTxHash,
    'origin_tx_hashes': order.originTxHashes.take(_maxTxHashes).toList(),
    'destination_tx_hashes': order.destinationTxHashes.take(_maxTxHashes).toList(),
    'started_at': swap.startedAt.toUtc().toIso8601String(),
    'deposit_seen_at': swap.depositSeenAt?.toUtc().toIso8601String(),
    'settled_at': swap.settledAt?.toUtc().toIso8601String(),
    'deadline': quote.deadline.toUtc().toIso8601String(),
    'explorer_url': explorerUrl,
    'description': description,
    'user_note': trimmedNote,
    'signed_quote': validSignedQuote,
  };

  return SwapSupportReport(
    explorerUrl: explorerUrl,
    description: description,
    formUri: formUri,
    senotiPayload: senotiPayload,
  );
}

/// Finds the stored signed live quote response for [swap], if the device still
/// holds it. Returns null on storage errors so support submission is never
/// blocked.
Future<Map<String, dynamic>?> findSignedQuoteForSwap(SwapService swapService, ActiveSwap swap) async {
  try {
    final quotes = await swapService.getSavedLiveQuotes();
    final correlationId = swap.order.quote.correlationId;
    final depositAddress = swap.order.depositAddress;
    for (final entry in quotes) {
      if (entry['correlationId'] == correlationId) return entry;
      final quote = entry['quote'];
      if (quote is Map<String, dynamic> && quote['depositAddress'] == depositAddress) return entry;
    }
  } catch (e) {
    quantusPrint('Reading saved live quotes for support report failed: $e');
  }
  return null;
}

/// Sends [report] to Senoti as a receipt. Failures and timeouts are logged and
/// swallowed (returning false) so the user can still reach the 1Click support
/// form.
Future<bool> submitSwapSupportReceipt({
  required SenotiAuthClient senoti,
  required SwapSupportReport report,
  Duration timeout = swapSupportReceiptTimeout,
}) async {
  try {
    await senoti.submitSwapSupportReport(report.senotiPayload).timeout(timeout);
    return true;
  } catch (e) {
    quantusPrint('Swap support receipt failed: $e');
    return false;
  }
}

/// Removes Unicode General Category Cc control characters (`U+0000..U+001F` and
/// `U+007F..U+009F`, matching Rust's `char::is_control` used by Senoti) except
/// tab, LF and CR, as well as any lone UTF-16 surrogates.
String _stripDisallowedControlChars(String value) {
  final buffer = StringBuffer();
  for (final rune in value.runes) {
    final isSurrogate = rune >= 0xD800 && rune <= 0xDFFF;
    final isControl = rune <= 0x1F || (rune >= 0x7F && rune <= 0x9F);
    final allowed = !isSurrogate && (!isControl || rune == 0x09 || rune == 0x0A || rune == 0x0D);
    if (allowed) buffer.writeCharCode(rune);
  }
  return buffer.toString();
}

/// Truncates [value] at a valid Unicode scalar boundary so neither its UTF-16
/// code-unit length (checked by near.com/support) nor its Unicode scalar count
/// (checked by Senoti) exceeds [maxLength], never leaving a lone surrogate.
String _truncate(String value, int maxLength) {
  if (value.length <= maxLength && !_hasLoneSurrogate(value)) return value;
  final buffer = StringBuffer();
  var utf16Len = 0;
  for (final rune in value.runes) {
    if (rune >= 0xD800 && rune <= 0xDFFF) continue;
    final units = rune > 0xFFFF ? 2 : 1;
    if (utf16Len + units > maxLength) break;
    buffer.writeCharCode(rune);
    utf16Len += units;
  }
  return buffer.toString();
}

bool _hasLoneSurrogate(String value) {
  for (var i = 0; i < value.length; i++) {
    final unit = value.codeUnitAt(i);
    if (unit >= 0xD800 && unit <= 0xDBFF) {
      if (i + 1 >= value.length) return true;
      final next = value.codeUnitAt(i + 1);
      if (next < 0xDC00 || next > 0xDFFF) return true;
      i++;
    } else if (unit >= 0xDC00 && unit <= 0xDFFF) {
      return true;
    }
  }
  return false;
}

String? _optionalText(String? value, {required int maxLength}) {
  if (value == null) return null;
  final cleaned = _stripDisallowedControlChars(value).trim();
  if (cleaned.isEmpty) return null;
  return _truncate(cleaned, maxLength);
}

String? _optionalSingleLine(String? value, {required int maxLength}) {
  if (value == null) return null;
  final cleaned = _stripDisallowedControlChars(value).replaceAll(RegExp(r'[\r\n\t]'), ' ').trim();
  if (cleaned.isEmpty) return null;
  return _truncate(cleaned, maxLength);
}

Map<String, dynamic>? _boundedSignedQuote(Map<String, dynamic>? quote) {
  if (quote == null) return null;
  try {
    final encoded = utf8.encode(jsonEncode(quote));
    if (encoded.length > _maxSignedQuoteBytes) return null;
    return quote;
  } catch (_) {
    return null;
  }
}
