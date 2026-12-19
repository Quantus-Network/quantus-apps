import 'package:clock/clock.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/senoti_client_provider.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/swap_harness_service.dart';
import 'package:wallet_core/swap/swap_support.dart';

/// Asks for support with [swap], for the sheet or dialog each app draws its
/// own way. Its state says whether a request is under way.
class SwapSupportController extends Notifier<bool> {
  SwapSupportController(this.swap);

  final ActiveSwap swap;

  @override
  bool build() => false;

  /// Records the receipt with Senoti, with the user's [note], unless the test
  /// harness made the swap up, then hands the
  /// pre-filled 1Click support form to [openForm]. Nothing more is started
  /// once the sheet is closed. True when the form was opened.
  Future<bool> submit({
    required String app,
    required String appVersion,
    required String note,
    required Future<void> Function(Uri formUri) openForm,
  }) async {
    if (state) return false;
    state = true;
    try {
      final fmt = ref.read(numberFormattingServiceProvider);
      final senoti = ref.read(senotiClientProvider);
      final isTest = SwapHarnessService.made(swap);
      final signedQuote = await findSignedQuoteForSwap(ref.read(swapServiceProvider), swap);
      if (!ref.mounted) return false;
      final report = buildSwapSupportReport(
        swap: swap,
        fmt: fmt,
        app: app,
        appVersion: appVersion,
        now: clock.now(),
        userNote: note,
        signedQuote: signedQuote,
        isTest: isTest,
      );
      if (!isTest) await submitSwapSupportReceipt(senoti: senoti, report: report);
      if (!ref.mounted) return false;
      await openForm(report.formUri);
      return true;
    } finally {
      if (ref.mounted) state = false;
    }
  }
}

/// One request per swap, for as long as its sheet watches it.
final swapSupportProvider = NotifierProvider.autoDispose.family<SwapSupportController, bool, ActiveSwap>(
  SwapSupportController.new,
);
