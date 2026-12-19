@Tags(['live'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/swap/swap_support.dart';

import 'near_support_form.dart';

/// Reads NEAR's support page, and submits nothing, to learn whether it still
/// works as [NearSupportForm] has it. A failure means the page changed: read it
/// again before trusting the link the apps open.
void main() {
  final page = Uri.parse(AppConstants.oneClickSupportUrl);
  late String html;
  late String script;

  Future<String> read(Uri uri) async {
    final response = await http.get(uri);
    expect(response.statusCode, 200, reason: '$uri');
    return response.body;
  }

  setUpAll(() async {
    html = await read(page);
    final sources = RegExp(r'src="(/_next/[^"]+\.js[^"]*)"').allMatches(html).map((m) => m[1]!).toSet();
    final scripts = await Future.wait(sources.map((source) => read(page.resolve(source))));
    script = scripts.singleWhere((s) => s.contains('"data-testid":"support-description"'));
  });

  String field(String testId) => RegExp('<[^>]*data-testid="$testId"[^>]*>').firstMatch(html)![0]!;

  test('the fields the link fills are there, as long as we take them to be', () {
    expect(field('support-description'), contains('maxLength="$swapSupportMaxDescriptionLength"'));
    expect(
      field('support-transaction-link'),
      allOf(contains('type="url"'), contains('maxLength="${NearSupportForm.maxTransactionLinkLength}"')),
    );
  });

  test('they are still filled from the link, and refuse what we take out', () {
    expect(script, contains('.get("description")'));
    expect(script, contains('.get("transactionLink")'));
    expect(script, contains('/^[^<>]*\$/'));
  });

  test('a link as long as we take it to allow is answered', () async {
    final link = '$page?description='.padRight(NearSupportForm.maxLinkLength, 'a');
    await read(Uri.parse(link));
  });
}
