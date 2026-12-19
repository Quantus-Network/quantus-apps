import 'package:wallet_core/swap/swap_support.dart';

/// NEAR's support form as its page's script has it: what a link pre-fills, cut
/// to each field's length, and what it refuses to submit. Nothing here reaches
/// NEAR; near_support_form_live_test.dart holds the real page to these rules.
class NearSupportForm {
  NearSupportForm.open(Uri link)
    : description = _prefilled(link, 'description', swapSupportMaxDescriptionLength),
      transactionLink = _prefilled(link, 'transactionLink', maxTransactionLinkLength);

  static const maxTransactionLinkLength = 500;

  /// The longest link NEAR's host answers is a little over this; it refuses a
  /// longer one with a 414.
  static const maxLinkLength = 32000;

  final String description;
  final String transactionLink;

  static String _prefilled(Uri link, String field, int maxLength) {
    final value = link.queryParameters[field] ?? '';
    return value.length > maxLength ? value.substring(0, maxLength) : value;
  }

  /// Why the form would not submit; empty when it would.
  List<String> get refusals => [
    if (description.trim().isEmpty) 'Please describe your issue',
    if (RegExp('[<>]').hasMatch(description)) 'Remove < and > characters',
    if (RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]').hasMatch(description)) 'Control characters',
    if (Uri.tryParse(transactionLink)?.scheme != 'https') 'Enter a valid https link',
  ];
}
