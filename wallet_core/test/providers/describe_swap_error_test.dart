import 'dart:async';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/providers/swap_providers.dart';

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  test("1Click's own reason is passed on", () {
    expect(describeSwapError(l10n, const SwapApiException(400, 'Amount is too low')), 'Amount is too low');
  });

  test('a request that timed out, or a quote that could not be saved, says so', () {
    expect(describeSwapError(l10n, TimeoutException('slow')), l10n.swapRequestTimedOut);
    expect(describeSwapError(l10n, const SwapLiveQuoteWriteException()), l10n.swapLiveQuoteNotSaved);
  });

  test('a request that did not get through says 1Click could not be reached', () {
    final error = http.ClientException('Connection refused', Uri.parse('https://1click.example/v0/status'));

    expect(describeSwapError(l10n, error), l10n.swapUnavailableUnreachable);
  });

  test('any other failure is a plain message that names no exception', () {
    for (final error in <Object>[
      const FormatException('Unknown swap status: SETTLING'),
      StateError('Live quote has no deposit address'),
      const SwapQuoteIntegrityException('Quote signature is not from 1Click'),
    ]) {
      expect(describeSwapError(l10n, error), l10n.swapUnexpectedError);
    }
  });
}
