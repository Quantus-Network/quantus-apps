import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/ui/components/context_menu.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_checkbox.dart';
import 'package:quantus_desktop_wallet/ui/components/notice_box.dart';
import 'package:quantus_desktop_wallet/ui/components/pop_up_button.dart';
import 'package:quantus_desktop_wallet/ui/components/send_strip.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_button.dart';
import 'package:quantus_desktop_wallet/ui/components/sheet_scaffold.dart';
import 'package:quantus_desktop_wallet/ui/components/summary_row.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/shell/account_toolbar.dart';
import 'package:quantus_desktop_wallet/ui/shell/desktop_shell.dart';
import 'package:quantus_desktop_wallet/ui/shell/shell_sheet_view.dart';
import 'package:quantus_desktop_wallet/ui/swap/swap_detail.dart';
import 'package:quantus_desktop_wallet/ui/swap/swap_row_view.dart';
import 'package:quantus_desktop_wallet/ui/swap/swap_sheet.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/l10n/app_localizations.dart';
import 'package:wallet_core/models/swap_preflight.dart';
import 'package:wallet_core/providers/active_swaps_provider.dart';
import 'package:wallet_core/providers/pending_transactions_provider.dart';
import 'package:wallet_core/providers/remote_config_provider.dart';
import 'package:wallet_core/providers/swap_providers.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:wallet_core/services/user_approval.dart';

import '../../../tool/support.dart';
import '../../fakes.dart';
import '../components/expect_scrolling_fades.dart';
import '../components/expect_sheet_frame.dart';

final _l10n = lookupAppLocalizations(const Locale('en'));

BigInt _qtc(num tokens) => BigInt.from(tokens * 10000) * oneToken ~/ BigInt.from(10000);

/// What Main holds unless a test says otherwise.
final _held = _qtc(1250);

/// A token account on another chain, as Solana writes one.
const _otherAddress = '7xKXtg2CW87d97TXJSDpbD5jBkheTqA83TZRuJosgAsU';

Finder _key(Key key) => find.byKey(key);

/// A label drawn in capitals.
Finder _caps(String label) => find.text(label.toUpperCase());

Finder _in(Key box, Finder finder) => find.descendant(of: find.byKey(box), matching: finder);

SheetButton _button(WidgetTester tester, Key key) => tester.widget<SheetButton>(find.byKey(key));

/// The keys of the strip under the boxes, in their order.
final _stripKeys = [for (final percent in SwapSheet.shares) SwapSheet.percentKey(percent), SwapSheet.maxKey];

/// What the amount field holds.
String _amountTyped(WidgetTester tester) => tester.widget<TextField>(_key(SwapSheet.amountFieldKey)).controller!.text;

String _text(WidgetTester tester, Key key) => tester.widget<Text>(find.byKey(key)).data!;

/// [finder]'s matches inside the swap sheet, not the window behind it.
Finder _inSheet(Finder finder) => find.descendant(of: find.byType(SwapSheet), matching: finder);

/// Opens Main's wallet and presses Swap in its toolbar.
Future<FakeSwapService> _openSheet(
  WidgetTester tester, {
  FakeSwapService? swaps,
  FakeSwapService Function(Ref ref)? swapsOf,
  FakeSendChain? chain,
  FakeUserApproval? approval,
  FakeRemoteConfigService? remoteConfig,
  FakeSettingsService? settings,
  BigInt? held,
  Future<BigInt> Function(String accountId)? balanceOf,
  Size? window,
  bool settle = true,
  SwapPreflight? preflight,
  bool reduceMotion = true,
}) async {
  final service = swaps ?? FakeSwapService();
  await pumpShell(
    tester,
    reduceMotion: reduceMotion,
    overrides: [
      if (preflight != null) swapPreflightProvider.overrideWithValue(preflight),
      ...shellOverrides(
        accounts: const [mainAccount, savingsAccount, encryptedAccount],
        settings: settings ?? FakeSettingsService(activeAccount: const RegularAccount(mainAccount)),
        balances: {...oneTokenEach, mainAccount.accountId: held ?? _held},
        balanceOf: balanceOf,
        encryptedBalances: {0: oneToken},
        chain: chain,
        approval: approval,
        swaps: swapsOf == null ? service : null,
        swapsOf: swapsOf,
        remoteConfig: remoteConfig,
      ),
    ],
  );
  if (window != null) {
    tester.view.physicalSize = window;
    await tester.pumpAndSettle();
  }
  await tester.tap(
    find.descendant(of: find.byType(AccountToolbar), matching: find.widgetWithText(ToolbarAction, _l10n.homeSwap)),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // What is on screen turns for as long as it loads, and never settles.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
  return service;
}

Future<void> _press(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pump();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

/// Presses the box of the checkbox [key]: the checkbox is as wide as its
/// line, and its middle may be past the end of its label.
Future<void> _tick(WidgetTester tester, Key key) async {
  final box = find.descendant(of: find.byKey(key), matching: find.byType(Checkbox));
  await tester.ensureVisible(box);
  await tester.pump();
  await tester.tap(box);
  await tester.pumpAndSettle();
}

Future<void> _typeAmount(WidgetTester tester, String amount) async {
  await tester.enterText(_key(SwapSheet.amountFieldKey), amount);
  await tester.pump();
}

Future<void> _typeAddress(WidgetTester tester, String address) async {
  await tester.enterText(_key(SwapSheet.addressFieldKey), address);
  await tester.pump();
}

/// Lets the form rest until its quote has been asked for and has answered.
Future<void> _rest(WidgetTester tester) async {
  await tester.pump(swapFormQuoteDebounce);
  await tester.pumpAndSettle();
}

/// Fills in a swap of [amount] to or from [swapRecipient] and opens its
/// review.
Future<void> _openReview(WidgetTester tester, {String amount = '250', String address = swapRecipient}) async {
  await _typeAmount(tester, amount);
  await _typeAddress(tester, address);
  await _rest(tester);
  await _press(tester, SwapSheet.reviewKey);
}

Future<void> _pickToken(WidgetTester tester, SwapToken token) async {
  await _press(tester, SwapSheet.tokenButtonKey);
  await _press(tester, SwapSheet.tokenRowKey(token.assetId));
}

/// [quote] with other amounts, as a live quote differs from a dry one.
SwapQuote _requoted(SwapQuote quote, {BigInt? amountOut, BigInt? minAmountOut}) => SwapQuote(
  fromToken: quote.fromToken,
  toToken: quote.toToken,
  swapType: quote.swapType,
  amountIn: quote.amountIn,
  minAmountIn: quote.minAmountIn,
  amountOut: amountOut ?? quote.amountOut,
  minAmountOut: minAmountOut ?? quote.minAmountOut,
  amountInUsd: quote.amountInUsd,
  amountOutUsd: quote.amountOutUsd,
  slippageBps: quote.slippageBps,
  refundAddress: quote.refundAddress,
  recipient: quote.recipient,
  deadline: quote.deadline,
  timeEstimate: quote.timeEstimate,
  correlationId: quote.correlationId,
  signature: quote.signature,
  depositAddress: quote.depositAddress,
  withdrawFee: quote.withdrawFee,
  feeBps: quote.feeBps,
);

void _putOnClipboard(WidgetTester tester, String text) {
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.getData') return {'text': text};
    return null;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(SystemChannels.platform, null));
}

ProviderContainer _container(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(DesktopShell)));

/// The pending send [_holdBackDeposit] lists.
const _heldBackId = 'pending-deposit';

/// Lists the deposit of a swap of all Main can swap as pending, as the
/// wallet does before it broadcasts one: what MAX swaps, and its fee.
void _holdBackDeposit(WidgetTester tester) => holdBackSend(
  _container(tester),
  id: _heldBackId,
  from: mainAccount.accountId,
  amount: swapMaxIn(_held, FakeSendChain.usualFee),
);

/// [count] swaps under way from Main, each with a deposit address of its own.
List<ActiveSwap> _running(int count) => [
  for (var i = 0; i < count; i++) fakeActiveSwap(depositAddress: '0x${i.toString() * 40}'),
];

/// The sentence that says no more swaps can run for now.
final _limitSentence = _l10n.swapTooManyFollowed(ActiveSwapsNotifier.maxFollowed);

void main() {
  // Whether the two figures fit side by side is measured in the fonts the
  // app ships with: the test font draws every letter a full square, far
  // wider than Geist. Fonts once loaded stay for the whole file.
  setUpAll(loadRealFonts);

  group('opening', () {
    testOnMac('the form is built on the shared sheet frame', (tester) async {
      await _openSheet(tester);

      expectSheetFrame(tester);
    });
    testOnMac('the form fades its edges', (tester) async {
      await _openSheet(tester);

      expectScrollingFades(tester, find.byType(SwapSheet));
    });

    testOnMac('opens on the form: QTC paid from the account on top, the first token listed below', (tester) async {
      await _openSheet(tester);

      expect(find.byType(SwapSheet), findsOneWidget);
      expect(_in(SwapSheet.payBoxKey, find.text('QTC')), findsOneWidget);
      expect(_in(SwapSheet.receiveBoxKey, find.text('USDC')), findsOneWidget);
      expect(_in(SwapSheet.receiveBoxKey, find.text('Arbitrum')), findsOneWidget);
      expect(_in(SwapSheet.receiveBoxKey, find.text(_l10n.swapExternalWallet)), findsOneWidget);
      expect(find.text(_l10n.desktopSwapPoweredByNearIntents), findsOneWidget);
      expect(_button(tester, SwapSheet.reviewKey).isDisabled, isFalse);
    });

    testOnMac('while the tokens load there is no form, only that they are loading', (tester) async {
      final listing = Completer<List<SwapToken>>();
      final swaps = FakeSwapService()..tokens = () => listing.future;

      await _openSheet(tester, swaps: swaps, settle: false);

      expect(find.text(_l10n.desktopSwapLoadingTokens), findsOneWidget);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);

      listing.complete(const [listedQtc, usdcOnArbitrum]);
      await tester.pumpAndSettle();

      expect(find.text(_l10n.desktopSwapLoadingTokens), findsNothing);
      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);
    });

    testOnMac('1Click out of reach is said, and Try Again asks it afresh', (tester) async {
      final swaps = FakeSwapService()..tokens = () async => throw const SwapApiException(503, 'down');
      await _openSheet(tester, swaps: swaps);

      expect(find.text(_l10n.swapUnavailableUnreachable), findsOneWidget);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);

      swaps.tokens = () async => const [listedQtc, usdcOnArbitrum];
      await _press(tester, SwapSheet.tryAgainKey);

      expect(swaps.freshTokenLoads, 1);
      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);
    });

    testOnMac('QTC not listed with a price shows swaps as disabled, with no way to ask again', (tester) async {
      await _openSheet(tester, swaps: FakeSwapService()..listedQuantus = null);

      expect(_caps(_l10n.swapDisabledTitle), findsOneWidget);
      expect(_key(SwapSheet.tryAgainKey), findsNothing);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);
    });

    testOnMac('a location that turns against swaps while the form is open takes the form away', (tester) async {
      final config = FakeRemoteConfigService(RemoteConfigModel.defaults);
      await _openSheet(tester, remoteConfig: config);
      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);

      config.remote = swapsNotOffered;
      unawaited(_container(tester).read(remoteConfigProvider.notifier).syncConfig());
      await tester.pumpAndSettle();

      expect(_caps(_l10n.swapDisabledTitle), findsOneWidget);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);
    });

    testOnMac('a preflight build says what stands in for QTC, and has its deposit made by hand from the '
        "stand-in's own address", (tester) async {
      const standIn = SwapPreflight(assetId: 'nep141:stand-in', address: '0xTester');
      final swaps = await _openSheet(tester, preflight: standIn);

      expect(find.text(_l10n.swapPreflightBanner('QTC', 'Quantus')), findsOneWidget);
      // The app sends no deposit, so nothing of the account's is measured.
      expect(_key(SwapSheet.maxKey), findsNothing);

      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);

      expect(swaps.quoteRequests.single.refundAddress, '0xTester');
    });

    testOnMac('a rebuilt swap service is asked for its own tokens', (tester) async {
      final rebuilds = StateProvider<int>((_) => 0);
      final first = FakeSwapService();
      final second = FakeSwapService()..tokens = () async => const [listedQtc, usdtOnEthereum];
      await _openSheet(tester, swapsOf: (ref) => ref.watch(rebuilds) == 0 ? first : second);
      expect(_in(SwapSheet.receiveBoxKey, find.text('USDC')), findsOneWidget);

      _container(tester).read(rebuilds.notifier).state = 1;
      await tester.pumpAndSettle();

      expect(second.tokenLoads, 1);
      // The token picked before stays picked: the listing is what changed.
      expect(_in(SwapSheet.receiveBoxKey, find.text('USDC')), findsOneWidget);
    });
  });

  group('amounts', () {
    testOnMac('an amount typed above shows what it buys below as an estimate, with both sides in dollars', (
      tester,
    ) async {
      final swaps = await _openSheet(tester);

      await _typeAmount(tester, '250');

      expect(_text(tester, SwapSheet.otherAmountKey), '~104.7');
      expect(_in(SwapSheet.payBoxKey, find.text(r'$104.70')), findsOneWidget);
      expect(_in(SwapSheet.receiveBoxKey, find.text(r'$104.70')), findsOneWidget);
      expect(find.text(_l10n.swapEstimateNotice), findsOneWidget);
      expect(find.text(_l10n.swapRateEstimateLabel('QTC', '0.4188', 'USDC')), findsOneWidget);
      // No address yet, so nothing is asked of 1Click.
      await _rest(tester);
      expect(swaps.quoteRequests, isEmpty);
    });

    testOnMac('the quote, once in, replaces the estimate with its amounts, rate and fees', (tester) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async => _requoted(
        fakeQuoteFor(request, withdrawFee: BigInt.from(20000), feeBps: 30),
        amountOut: BigInt.from(104370000),
        minAmountOut: BigInt.from(103330000),
      );
      await _openSheet(tester, swaps: swaps);

      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);

      expect(_text(tester, SwapSheet.otherAmountKey), '104.37');
      expect(find.text(_l10n.swapEstimateNotice), findsNothing);
      expect(_caps(_l10n.swapReviewSwapFee), findsOneWidget);
      expect(_caps(_l10n.swapReviewWithdrawalFee), findsOneWidget);
      final request = swaps.quoteRequests.single;
      expect(request.amount, _qtc(250));
      expect(request.swapType, SwapType.exactInput);
      expect(request.recipient, swapRecipient);
      expect(request.refundAddress, mainAccount.accountId);
    });

    testOnMac('typing while the form has not rested asks for one quote, of the last amount', (tester) async {
      final swaps = await _openSheet(tester);
      await _typeAddress(tester, swapRecipient);

      await _typeAmount(tester, '2');
      await tester.pump(const Duration(milliseconds: 100));
      await _typeAmount(tester, '25');
      await tester.pump(const Duration(milliseconds: 100));
      await _typeAmount(tester, '250');
      await _rest(tester);

      expect(swaps.quoteRequests.map((r) => r.amount), [_qtc(250)]);
    });

    testOnMac('an amount typed below is what must arrive: the quote is for an exact output', (tester) async {
      final swaps = await _openSheet(tester);
      await _typeAddress(tester, swapRecipient);
      await _typeAmount(tester, '250');

      await _press(tester, SwapSheet.otherAmountKey);
      // Typing moved below, starting from what stood there.
      expect(_in(SwapSheet.receiveBoxKey, _key(SwapSheet.amountFieldKey)), findsOneWidget);
      expect(tester.widget<TextField>(_key(SwapSheet.amountFieldKey)).controller!.text, '104.7');

      await _typeAmount(tester, '100');
      await _rest(tester);

      final request = swaps.quoteRequests.last;
      expect(request.swapType, SwapType.exactOutput);
      expect(request.amount, BigInt.from(100000000));
      expect(_in(SwapSheet.payBoxKey, _key(SwapSheet.otherAmountKey)), findsOneWidget);
    });

    testOnMac('a quote that fails is said in place, and pressing Review asks again', (tester) async {
      final swaps = FakeSwapService()..quote = (_) async => throw const SwapApiException(400, 'Amount is too low');
      await _openSheet(tester, swaps: swaps);

      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);

      expect(find.text(_l10n.swapQuoteError('Amount is too low')), findsOneWidget);
      expect(swaps.quoteRequests, hasLength(1));

      swaps.quote = (request) async => fakeQuoteFor(request);
      await _press(tester, SwapSheet.reviewKey);
      await _rest(tester);

      expect(swaps.quoteRequests, hasLength(2));
      expect(_key(SwapSheet.confirmKey), findsOneWidget);
    });

    testOnMac('the paying account is named with the most it can put in, its fee and the deposit that keeps it alive '
        'left behind', (tester) async {
      await _openSheet(tester);

      // 1,250 less the 0.0012 fee and the 0.001 that keeps the account alive.
      expect(
        _in(SwapSheet.payBoxKey, find.text(_l10n.desktopSwapAccountAvailable('Main', '1,249.9978 QTC'))),
        findsOneWidget,
      );
    });

    testOnMac('a fee that cannot be had is said with a way to ask again', (tester) async {
      final chain = FakeSendChain()..fee = () async => throw TimeoutException('slow');
      await _openSheet(tester, chain: chain);

      expect(find.text(_l10n.swapReviewFeeFailed), findsOneWidget);

      chain.fee = () async => FakeSendChain.usualFee;
      await _press(tester, SwapSheet.retryFeeKey);

      expect(find.text(_l10n.swapReviewFeeFailed), findsNothing);
      expect(
        _in(SwapSheet.payBoxKey, find.text(_l10n.desktopSwapAccountAvailable('Main', '1,249.9978 QTC'))),
        findsOneWidget,
      );
    });

    testOnMac('25%, 50%, 75% and MAX stand in one strip under the boxes; there is no checkbox for the maximum', (
      tester,
    ) async {
      await _openSheet(tester);

      final receive = tester.getRect(_key(SwapSheet.receiveBoxKey));
      final cells = [for (final key in _stripKeys) tester.getRect(_key(key))];
      for (final (key, text) in [
        (SwapSheet.percentKey(25), '25%'),
        (SwapSheet.percentKey(50), '50%'),
        (SwapSheet.percentKey(75), '75%'),
        (SwapSheet.maxKey, 'MAX'),
      ]) {
        expect(_in(key, find.text(text)), findsOneWidget);
      }
      expect(cells.first.top, greaterThan(receive.bottom));
      expect(cells.first.left, receive.left);
      expect(cells.last.right, receive.right);
      for (final cell in cells) {
        expect(cell.top, cells.first.top);
      }
      // The only checkbox left is the one that saves an address.
      expect(_inSheet(find.byType(DesktopCheckbox)), findsNothing);
      expect(_inSheet(find.text('Swap the maximum amount')), findsNothing);
    });

    testOnMac('the strip is not offered when the other side pays', (tester) async {
      await _openSheet(tester);
      expect(_key(SwapSheet.maxKey), findsOneWidget);

      await _press(tester, SwapSheet.flipKey);

      for (final key in _stripKeys) {
        expect(_key(key), findsNothing);
      }
    });

    testOnMac('25%, 50% and 75% fill that share of what is available, and the field stays open', (tester) async {
      await _openSheet(tester);

      // Of the 1,249.9978 QTC available, cut to the four decimals the field shows.
      for (final (percent, typed) in [(25, '312.4994'), (50, '624.9989'), (75, '937.4983')]) {
        await _press(tester, SwapSheet.percentKey(percent));

        expect(_amountTyped(tester), typed);
      }
      expect(tester.widget<TextField>(_key(SwapSheet.amountFieldKey)).enabled, isNot(isFalse));
    });

    testOnMac('MAX fills what is available and leaves the field open: a click gives it the keyboard', (tester) async {
      await _openSheet(tester);

      await _press(tester, SwapSheet.maxKey);

      expect(_amountTyped(tester), '1249.9978');
      expect(tester.widget<TextField>(_key(SwapSheet.amountFieldKey)).enabled, isNot(isFalse));
      await tester.tap(_key(SwapSheet.amountFieldKey));
      await tester.pumpAndSettle();
      expect(
        tester.widget<EditableText>(_in(SwapSheet.amountFieldKey, find.byType(EditableText))).focusNode.hasFocus,
        isTrue,
      );
    });

    testOnMac('MAX follows what is available as the balance moves, until something is typed', (tester) async {
      var held = _qtc(1250);
      await _openSheet(tester, balanceOf: (accountId) async => accountId == mainAccount.accountId ? held : oneToken);
      await _press(tester, SwapSheet.maxKey);

      held = _qtc(1000);
      _container(tester).invalidate(balanceProviderFamily(mainAccount.accountId));
      await tester.pumpAndSettle();

      expect(_amountTyped(tester), '999.9978');

      await _typeAmount(tester, '5');
      held = _qtc(900);
      _container(tester).invalidate(balanceProviderFamily(mainAccount.accountId));
      await tester.pumpAndSettle();

      expect(_amountTyped(tester), '5');
    });

    testOnMac('a share pressed after MAX no longer follows the balance', (tester) async {
      var held = _qtc(1250);
      await _openSheet(tester, balanceOf: (accountId) async => accountId == mainAccount.accountId ? held : oneToken);
      await _press(tester, SwapSheet.maxKey);

      await _press(tester, SwapSheet.percentKey(50));
      held = _qtc(1000);
      _container(tester).invalidate(balanceProviderFamily(mainAccount.accountId));
      await tester.pumpAndSettle();

      expect(_amountTyped(tester), '624.9989');
    });

    testOnMac('MAX while what is received is typed moves typing back to what is paid', (tester) async {
      await _openSheet(tester);
      await _typeAmount(tester, '250');
      await _press(tester, SwapSheet.otherAmountKey);
      expect(_in(SwapSheet.receiveBoxKey, _key(SwapSheet.amountFieldKey)), findsOneWidget);

      await _press(tester, SwapSheet.maxKey);

      expect(_in(SwapSheet.payBoxKey, _key(SwapSheet.amountFieldKey)), findsOneWidget);
      expect(_amountTyped(tester), '1249.9978');
    });

    testOnMac('the shares and MAX are unavailable while what is available is not known', (tester) async {
      final chain = FakeSendChain()..fee = () async => throw TimeoutException('slow');
      await _openSheet(tester, chain: chain);

      for (final key in _stripKeys) {
        expect(tester.widget<SendStripButton>(_key(key)).onPressed, isNull);
      }

      chain.fee = () async => FakeSendChain.usualFee;
      await _press(tester, SwapSheet.retryFeeKey);

      for (final key in _stripKeys) {
        expect(tester.widget<SendStripButton>(_key(key)).onPressed, isNotNull);
      }
    });

    testOnMac('both amounts are drawn large and light', (tester) async {
      await _openSheet(tester);
      await _typeAmount(tester, '250');

      final hero = tester.element(find.byType(SwapSheet)).themeTextV3.amountHero;
      final typed = tester.widget<TextField>(_key(SwapSheet.amountFieldKey)).style!;
      final other = tester.widget<Text>(_key(SwapSheet.otherAmountKey)).style!;
      for (final style in [typed, other]) {
        expect(style.fontSize, hero.fontSize);
        expect(style.fontWeight, hero.fontWeight);
      }
    });

    testOnMac('more than the account can pay is said, and cannot be reviewed', (tester) async {
      await _openSheet(tester);

      await _typeAmount(tester, '1250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);

      expect(_text(tester, SwapSheet.problemKey), _l10n.sendLogicInsufficientBalance);
      expect(_button(tester, SwapSheet.reviewKey).isDisabled, isTrue);
    });

    testOnMac('where this computer cannot approve, a swap out says what to set up and cannot be reviewed', (
      tester,
    ) async {
      final approval = FakeUserApproval()..availabilityAnswer = ApprovalAvailability.notSetUp;
      await _openSheet(tester, approval: approval);

      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);

      expect(find.text(_l10n.desktopApprovalNeedsMacPassword), findsOneWidget);
      expect(_button(tester, SwapSheet.reviewKey).isDisabled, isTrue);
    });
  });

  group('the terms', () {
    testOnMac('the rate and the slippage stand as a pair under a hairline, each under its label', (tester) async {
      await _openSheet(tester);
      await _typeAmount(tester, '250');

      final rate = tester.getRect(_caps(_l10n.swapRate));
      final slippage = tester.getRect(_caps(_l10n.swapSlippageTitle));
      final estimate = tester.getRect(find.text(_l10n.swapRateEstimateLabel('QTC', '0.4188', 'USDC')));
      final notice = tester.getRect(find.text(_l10n.swapRecipientAddressNotice('USDC')));
      expect(slippage.top, rate.top);
      expect(slippage.left, greaterThan(rate.right));
      expect(estimate.top, greaterThan(rate.bottom));
      expect(estimate.left, rate.left);
      expect(tester.getRect(_key(SwapSheet.slippageKey)).top, greaterThan(slippage.bottom));
      // The hairline between the address's notice and the terms.
      final hairlines = tester
          .widgetList<ColoredBox>(_inSheet(find.byType(ColoredBox)))
          .where((box) => box.color == tester.element(find.byType(SwapSheet)).colorsV3.borderHairline);
      expect(
        hairlines
            .map((box) => tester.getRect(find.byWidget(box)))
            .where((line) => line.top > notice.bottom && line.bottom <= rate.top),
        hasLength(1),
      );
    });

    testOnMac('once quoted, the swap fee and the withdrawal fee stand as a second pair', (tester) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async => fakeQuoteFor(request, withdrawFee: BigInt.from(20000), feeBps: 30);
      await _openSheet(tester, swaps: swaps);

      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);

      final rate = tester.getRect(_caps(_l10n.swapRate));
      final swapFee = tester.getRect(_caps(_l10n.swapReviewSwapFee));
      final withdrawalFee = tester.getRect(_caps(_l10n.swapReviewWithdrawalFee));
      expect(swapFee.top, greaterThan(rate.bottom));
      expect(swapFee.left, rate.left);
      expect(withdrawalFee.top, swapFee.top);
      expect(withdrawalFee.left, greaterThan(swapFee.right));
      expect(find.text('0.02 USDC'), findsOneWidget);
    });

    testOnMac('a single fee stands at the start of its line; with none there is no second line', (tester) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async => fakeQuoteFor(request, withdrawFee: BigInt.from(20000));
      await _openSheet(tester, swaps: swaps);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);

      expect(tester.getRect(_caps(_l10n.swapReviewWithdrawalFee)).left, tester.getRect(_caps(_l10n.swapRate)).left);
      expect(_caps(_l10n.swapReviewSwapFee), findsNothing);

      swaps.quote = (request) async => fakeQuoteFor(request);
      await _typeAmount(tester, '260');
      await _rest(tester);

      expect(_caps(_l10n.swapReviewWithdrawalFee), findsNothing);
      expect(_caps(_l10n.swapReviewSwapFee), findsNothing);
    });
  });

  group('direction and tokens', () {
    testOnMac('the list of tokens fades its edges', (tester) async {
      await _openSheet(tester);
      await _press(tester, SwapSheet.tokenButtonKey);

      expectScrollingFades(tester, _key(SwapSheet.tokenListKey));
    });

    testOnMac('the arrows turn the swap around: the address stays, in its new role, and the amount goes', (
      tester,
    ) async {
      final swaps = await _openSheet(tester);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      expect(_caps(_l10n.desktopSwapRecipientAddressOn('Arbitrum')), findsOneWidget);

      await _press(tester, SwapSheet.flipKey);

      expect(_in(SwapSheet.payBoxKey, find.text('USDC')), findsOneWidget);
      expect(_in(SwapSheet.receiveBoxKey, find.text('QTC')), findsOneWidget);
      expect(tester.widget<TextField>(_key(SwapSheet.amountFieldKey)).controller!.text, isEmpty);
      expect(_caps(_l10n.desktopSwapRefundAddressOn('Arbitrum')), findsOneWidget);
      expect(find.text(swapRecipient), findsOneWidget);

      await _typeAmount(tester, '100');
      await _rest(tester);

      final request = swaps.quoteRequests.last;
      expect(request.from, usdcOnArbitrum);
      expect(request.refundAddress, swapRecipient);
      expect(request.recipient, mainAccount.accountId);
    });

    testOnMac('the token list narrows to what is typed, by symbol or by chain, and says when nothing matches', (
      tester,
    ) async {
      await _openSheet(tester);
      await _press(tester, SwapSheet.tokenButtonKey);
      expect(_key(SwapSheet.tokenRowKey(usdtOnEthereum.assetId)), findsOneWidget);
      expect(_key(SwapSheet.tokenRowKey(wNear.assetId)), findsOneWidget);

      await tester.enterText(_key(SwapSheet.tokenSearchKey), 'eth');
      await tester.pumpAndSettle();

      expect(_key(SwapSheet.tokenRowKey(usdcOnEthereum.assetId)), findsOneWidget);
      expect(_key(SwapSheet.tokenRowKey(usdtOnEthereum.assetId)), findsOneWidget);
      expect(_key(SwapSheet.tokenRowKey(usdcOnArbitrum.assetId)), findsNothing);

      await tester.enterText(_key(SwapSheet.tokenSearchKey), 'near');
      await tester.pumpAndSettle();
      expect(_key(SwapSheet.tokenRowKey(wNear.assetId)), findsOneWidget);

      await tester.enterText(_key(SwapSheet.tokenSearchKey), 'zzz');
      await tester.pumpAndSettle();
      expect(find.text(_l10n.swapTokenPickerNoMatch), findsOneWidget);
    });

    testOnMac('a token on the same chain keeps the address; one on another chain clears it', (tester) async {
      await _openSheet(tester);
      await _pickToken(tester, usdcOnEthereum);
      await _typeAddress(tester, swapRecipient);

      await _pickToken(tester, usdtOnEthereum);
      expect(_in(SwapSheet.receiveBoxKey, find.text('USDT')), findsOneWidget);
      expect(find.text(swapRecipient), findsOneWidget);

      await _pickToken(tester, usdcOnArbitrum);
      expect(_in(SwapSheet.receiveBoxKey, find.text('Arbitrum')), findsOneWidget);
      expect(find.text(swapRecipient), findsNothing);
      expect(_caps(_l10n.desktopSwapRecipientAddressOn('Arbitrum')), findsOneWidget);
    });

    testOnMac('picking QTC for the other side turns the swap around', (tester) async {
      await _openSheet(tester);

      await _pickToken(tester, listedQtc);

      expect(_in(SwapSheet.payBoxKey, find.text('USDC')), findsOneWidget);
      expect(_in(SwapSheet.receiveBoxKey, find.text('QTC')), findsOneWidget);
    });
  });

  group('the address', () {
    testOnMac('says whose it is and on which chain, and Paste fills it from the clipboard', (tester) async {
      await _openSheet(tester);
      expect(_caps(_l10n.desktopSwapRecipientAddressOn('Arbitrum')), findsOneWidget);
      expect(find.text(_l10n.swapRecipientAddressNotice('USDC')), findsOneWidget);

      _putOnClipboard(tester, '  $swapRecipient\n');
      await _press(tester, SwapSheet.pasteKey);

      expect(
        tester.widget<EditableText>(_in(SwapSheet.addressFieldKey, find.byType(EditableText))).controller.text,
        swapRecipient,
      );

      await _press(tester, SwapSheet.flipKey);
      expect(find.text(_l10n.swapRefundAddressNotice('USDC', 'Arbitrum')), findsOneWidget);
    });

    testOnMac('with no address, Review leads to the address field and opens nothing', (tester) async {
      final swaps = await _openSheet(tester);
      await _typeAmount(tester, '250');

      await _press(tester, SwapSheet.reviewKey);

      expect(_key(SwapSheet.confirmKey), findsNothing);
      expect(swaps.quoteRequests, isEmpty);
      final address = tester.widget<EditableText>(_in(SwapSheet.addressFieldKey, find.byType(EditableText)));
      expect(address.focusNode.hasFocus, isTrue);
    });
  });

  group('slippage', () {
    testOnMac('a tolerance picked is what the next quote asks for', (tester) async {
      final swaps = await _openSheet(tester);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      expect(swaps.quoteRequests.last.slippageBps, 100);

      await _press(tester, SwapSheet.slippageKey);
      await tester.tap(
        find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text(_l10n.commonPercent('2'))),
      );
      await tester.pumpAndSettle();
      await _rest(tester);

      expect(swaps.quoteRequests.last.slippageBps, 200);
    });

    testOnMac('a custom tolerance applies once it is one; past the most allowed it says so and changes nothing', (
      tester,
    ) async {
      final swaps = await _openSheet(tester);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);

      await _press(tester, SwapSheet.slippageKey);
      await tester.tap(
        find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text(_l10n.swapSlippageCustom)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_key(SwapSheet.customSlippageKey), '3.5');
      // The quote asked for starts its wait on the frame that follows.
      await tester.pump();
      await _rest(tester);

      expect(swaps.quoteRequests.last.slippageBps, 350);

      await tester.enterText(_key(SwapSheet.customSlippageKey), '99.5');
      await tester.pump();
      await _rest(tester);

      expect(find.text(_l10n.swapSlippageCustomMax('99')), findsOneWidget);
      expect(swaps.quoteRequests.last.slippageBps, 350);
    });

    testOnMac('a tolerance under 0.5% is warned about as often refunded', (tester) async {
      final warning = find.widgetWithText(NoticeBox, _l10n.swapLowSlippageWarning('0.5'));
      await _openSheet(tester);
      expect(warning, findsNothing);

      await _press(tester, SwapSheet.slippageKey);
      await tester.tap(
        find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text(_l10n.swapSlippageCustom)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_key(SwapSheet.customSlippageKey), '0.1');
      await tester.pump();
      expect(warning, findsOneWidget);

      await tester.enterText(_key(SwapSheet.customSlippageKey), '0.5');
      await tester.pump();
      expect(warning, findsNothing);
    });
  });

  group('below-market warning', () {
    testOnMac('only a large shortfall is flagged on the form and review', (tester) async {
      final warning = find.widgetWithText(NoticeBox, _l10n.swapBelowMarketWarning('8'));
      final swaps = FakeSwapService();
      await _openSheet(tester, swaps: swaps);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      expect(_in(SwapSheet.receiveBoxKey, find.text(r'$104.70')), findsOneWidget);
      expect(_inSheet(find.byType(NoticeBox)), findsNothing);

      swaps.quote = (request) async => fakeQuoteFor(request, amountOutUsd: 96.32);
      await tester.pump(swapFormQuoteLifetime);
      await _rest(tester);
      expect(_in(SwapSheet.receiveBoxKey, find.text(r'$96.32')), findsOneWidget);
      expect(warning, findsOneWidget);

      await _press(tester, SwapSheet.reviewKey);
      expect(_inSheet(find.text('8%')), findsOneWidget);
      expect(find.text(_l10n.swapReviewHighImpact), findsOneWidget);
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isTrue);
      await tester.tap(find.text(_l10n.swapReviewAcknowledge));
      await tester.pumpAndSettle();
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isFalse);
      await tester.tap(find.text(_l10n.swapReviewAdjust));
      await tester.pumpAndSettle();
      expect(_key(SwapSheet.customSlippageKey), findsOneWidget);
    });

    testOnMac('a shortfall the known fees explain is flagged on the form alone', (tester) async {
      final swaps = FakeSwapService()
        ..quote = (request) async => fakeQuoteFor(request, amountOutUsd: 96.32, feeBps: 400);
      await _openSheet(tester, swaps: swaps);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      expect(find.widgetWithText(NoticeBox, _l10n.swapBelowMarketWarning('8')), findsOneWidget);

      await _press(tester, SwapSheet.reviewKey);
      expect(_key(SwapSheet.confirmKey), findsOneWidget);
      expect(_inSheet(find.byType(NoticeBox)), findsNothing);
    });

    testOnMac('a low tolerance is still warned about on a review with high price impact', (tester) async {
      final swaps = FakeSwapService()..quote = (request) async => fakeQuoteFor(request, amountOutUsd: 96.32);
      await _openSheet(tester, swaps: swaps);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _press(tester, SwapSheet.slippageKey);
      await tester.tap(
        find.descendant(of: find.byKey(PopUpButton.menuKey), matching: find.text(_l10n.swapSlippageCustom)),
      );
      await tester.pumpAndSettle();
      await tester.enterText(_key(SwapSheet.customSlippageKey), '0.1');
      await tester.pump();
      await _rest(tester);

      await _press(tester, SwapSheet.reviewKey);
      expect(find.text(_l10n.swapReviewHighImpact), findsOneWidget);
      expect(find.widgetWithText(NoticeBox, _l10n.swapLowSlippageWarning('0.5')), findsOneWidget);
    });
  });

  group('the review', () {
    testOnMac('is built on the shared sheet frame', (tester) async {
      await _openSheet(tester);
      await _openReview(tester);

      expectSheetFrame(tester);
    });
    testOnMac('its lines fade their edges', (tester) async {
      await _openSheet(tester);
      await _openReview(tester);

      expectScrollingFades(tester, find.byType(SwapSheet));
    });

    testOnMac('shows the swap as quoted: what is paid and what is received as two figures, each with its maths, '
        'the address whole, and the terms as quieter lines under them', (tester) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async => _requoted(
        fakeQuoteFor(request, withdrawFee: BigInt.from(20000), feeBps: 30),
        amountOut: BigInt.from(104370000),
        minAmountOut: BigInt.from(103330000),
      );
      await _openSheet(tester, swaps: swaps);

      await _openReview(tester);

      expect(_key(SwapSheet.amountFieldKey), findsNothing);
      expect(_caps(_l10n.swapYouPay), findsOneWidget);
      expect(_inSheet(find.text('250.0012')), findsOneWidget);
      expect(find.text(_l10n.desktopSwapSwappedPlusFee('250', '0.0012')), findsOneWidget);
      expect(_caps(_l10n.swapYouReceive), findsOneWidget);
      expect(_inSheet(find.text('104.37')), findsOneWidget);
      expect(find.text(_l10n.desktopSwapAtLeastAfterSlippage('103.33', '1')), findsOneWidget);
      expect(find.text(swapRecipient), findsOneWidget);
      for (final label in [_l10n.swapRate, _l10n.swapReviewSwapFee, _l10n.swapReviewWithdrawalFee]) {
        expect(find.text(label), findsOneWidget, reason: label);
      }
      // Folded into the figures' lines, or said elsewhere: the network fee and
      // the guaranteed minimum under the figures, the account in the header.
      for (final label in [
        _l10n.swapReviewDepositFee,
        _l10n.swapReviewGuaranteedMinimum,
        _l10n.swapFrom,
        _l10n.swapYouPay,
      ]) {
        expect(find.text(label), findsNothing, reason: label);
      }
      expect(find.text('250.0012 QTC'), findsNothing);
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isFalse);
    });

    testOnMac('the terms sit quieter than the figures', (tester) async {
      await _openSheet(tester);
      await _openReview(tester);

      final row = tester.widget<FigureRow>(find.widgetWithText(FigureRow, _l10n.swapRate));
      expect(row.isQuiet, isTrue);
    });

    testOnMac('the two figures stand side by side, the address under them and the terms under that', (tester) async {
      await _openSheet(tester);
      await _openReview(tester);
      Rect rectOf(Finder finder) => tester.getRect(finder);
      final pay = rectOf(_caps(_l10n.swapYouPay));
      final receive = rectOf(_caps(_l10n.swapYouReceive));
      final payLine = rectOf(find.text(_l10n.desktopSwapSwappedPlusFee('250', '0.0012')));
      final receiveLine = rectOf(find.textContaining('with 1% slippage tolerance'));
      final address = rectOf(find.text(swapRecipient));

      expect(receive.left, greaterThan(pay.right));
      expect(receive.top, pay.top);
      expect(address.top, greaterThan(payLine.bottom));
      expect(address.top, greaterThan(receiveLine.bottom));
      expect(rectOf(find.text(_l10n.swapRate)).top, greaterThan(address.bottom));
    });

    testOnMac('the figures are drawn large and light, their symbols smaller beside them', (tester) async {
      await _openSheet(tester);
      await _openReview(tester);

      final figure = tester.widget<Text>(_inSheet(find.text('250.0012'))).style!;
      expect(figure.fontSize, 34);
      expect(figure.fontWeight, FontWeight.w300);
      final symbol = tester.widget<Text>(_inSheet(find.text('QTC'))).style!;
      expect(symbol.fontSize, lessThan(figure.fontSize!));
    });

    testOnMac('a fee that is still on its way leaves the figure without it, says so under it, and blocks the swap', (
      tester,
    ) async {
      final chain = FakeSendChain();
      await _openSheet(tester, chain: chain);
      chain.fee = () => Completer<BigInt>().future;

      await _openReview(tester);

      expect(_inSheet(find.text('250')), findsOneWidget);
      expect(find.text(_l10n.desktopSwapSwappedPlusTheFee('250')), findsOneWidget);
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isTrue);
    });

    testOnMac('a refund fee is named for when it is taken, in words of its own on desktop', (tester) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async => fakeQuoteFor(request, refundFee: _qtc(0.05));
      await _openSheet(tester, swaps: swaps);

      await _openReview(tester);

      expect(find.widgetWithText(FigureRow, _l10n.desktopSwapRefundFeeIfFails), findsOneWidget);
      expect(find.text('0.05 QTC'), findsOneWidget);
      expect(find.text(_l10n.swapReviewRefundFee), findsNothing);
    });

    testOnMac('Back, and the Back keys, return to the form as it was', (tester) async {
      await _openSheet(tester);
      await _openReview(tester);

      await _press(tester, SwapSheet.backKey);

      expect(tester.widget<TextField>(_key(SwapSheet.amountFieldKey)).controller!.text, '250');
      expect(find.text(swapRecipient), findsOneWidget);

      await _press(tester, SwapSheet.reviewKey);
      await _rest(tester);
      expect(_key(SwapSheet.confirmKey), findsOneWidget);

      await tester.sendKeyDownEvent(LogicalKeyboardKey.meta);
      await tester.sendKeyEvent(LogicalKeyboardKey.bracketLeft);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.meta);
      await tester.pumpAndSettle();

      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);
    });

    testOnMac('a swap into QTC has no network fee, shows where a refund goes, and continues to its deposit', (
      tester,
    ) async {
      await _openSheet(tester);
      await _press(tester, SwapSheet.flipKey);

      await _openReview(tester, amount: '100');

      expect(find.text(_l10n.swapReviewDepositFee), findsNothing);
      expect(_caps(_l10n.desktopSwapRefundAddressOn('Arbitrum')), findsOneWidget);
      expect(find.text(swapRecipient), findsOneWidget);
      expect(_button(tester, SwapSheet.confirmKey).label, _l10n.swapContinue);
      // What the user sends on the other chain, with no fee of this app's.
      expect(_inSheet(find.text('100')), findsOneWidget);
      expect(_inSheet(find.text('USDC')), findsOneWidget);
      expect(find.text(_l10n.desktopSwapSentByYouOn('Arbitrum')), findsOneWidget);
    });

    testOnMac('an exact output says the amount received is exact, the payment holds the slippage, and what it does '
        'not use is refunded', (tester) async {
      final swaps = FakeSwapService();
      late SwapQuote quoted;
      swaps.quote = (request) async => quoted = fakeQuoteFor(request);
      await _openSheet(tester, swaps: swaps);
      await _typeAddress(tester, swapRecipient);
      await _typeAmount(tester, '250');
      await _press(tester, SwapSheet.otherAmountKey);
      await _typeAmount(tester, '100');
      await _rest(tester);

      await _press(tester, SwapSheet.reviewKey);

      final fmt = _container(tester).read(numberFormattingServiceProvider);
      final swapped = fmt.formatAmount(quoted.amountIn, decimals: quoted.fromToken.decimals);
      expect(find.text(_l10n.desktopSwapSwappedPlusFee(swapped, '0.0012')), findsOneWidget);
      expect(find.text(_l10n.desktopSwapExactAmount), findsOneWidget);
      expect(find.textContaining('with 1% slippage tolerance'), findsNothing);
      expect(
        find.text(
          _l10n.swapReviewUnusedRefunded(
            '${fmt.formatExactAmount(quoted.amountIn - quoted.minAmountIn, decimals: quoted.fromToken.decimals)} QTC',
            '1',
          ),
        ),
        findsOneWidget,
      );
    });

    testOnMac('a fee that cannot be had blocks the swap until asking again gets it', (tester) async {
      final chain = FakeSendChain();
      await _openSheet(tester, chain: chain);
      // The review asks the fee of the amount quoted, which nothing has yet.
      chain.fee = () async => throw TimeoutException('slow');

      await _openReview(tester);

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapReviewFeeFailed);
      expect(find.text(_l10n.desktopSwapSwappedPlusTheFee('250')), findsOneWidget);
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isTrue);

      chain.fee = () async => FakeSendChain.usualFee;
      await _press(tester, SwapSheet.retryFeeKey);

      expect(_key(SwapSheet.noticeKey), findsNothing);
      expect(find.text(_l10n.desktopSwapSwappedPlusFee('250', '0.0012')), findsOneWidget);
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isFalse);
    });

    testOnMac('an amount the account cannot pay with its fee is said and blocked', (tester) async {
      final chain = FakeSendChain();
      await _openSheet(tester, chain: chain);
      // The fee grows once the review asks for it.
      await _typeAmount(tester, '1249.99');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      chain.fee = () async => _qtc(1);

      await _press(tester, SwapSheet.reviewKey);

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapReviewInsufficient('QTC'));
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isTrue);
    });

    testOnMac('a location that turns against swaps blocks the review, and says so', (tester) async {
      final config = FakeRemoteConfigService(RemoteConfigModel.defaults);
      await _openSheet(tester, remoteConfig: config);
      await _openReview(tester);

      config.remote = swapsNotOffered;
      unawaited(_container(tester).read(remoteConfigProvider.notifier).syncConfig());
      await tester.pumpAndSettle();

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapDisabledTitle);
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isTrue);
    });
  });

  group('confirming', () {
    testOnMac('a swap out is approved, its deposit sent, and the sheet gives way to the swap at the right', (
      tester,
    ) async {
      final chain = FakeSendChain();
      final approval = FakeUserApproval();
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount));
      final swaps = await _openSheet(tester, chain: chain, approval: approval, settings: settings);
      await _openReview(tester);

      await _press(tester, SwapSheet.confirmKey);

      expect(approval.reasons, hasLength(1));
      final transfer = chain.transfers.single;
      expect(transfer.from, mainAccount.accountId);
      expect(transfer.call.recipient, swapQuantusDepositAddress);
      expect(transfer.amount, _qtc(250));
      expect(swaps.deposits.single.hash, '0xhash');
      expect(find.byType(SwapSheet), findsNothing);
      expect(find.byType(SwapDetail), findsOneWidget);
      expect(find.byType(SwapRowView), findsOneWidget);
      expect(settings.activeSwap?.depositTxHash, '0xhash');
      expect(settings.activeSwap?.depositByHand, isFalse);
    });

    testOnMac('beside a swap already followed, both are followed and the panel shows the new one', (tester) async {
      const earlierAddress = '0x1111111111111111111111111111111111111111';
      final earlier = fakeActiveSwap(depositAddress: earlierAddress);
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount))..activeSwaps = [earlier];
      await _openSheet(tester, settings: settings);
      await _openReview(tester);

      await _press(tester, SwapSheet.confirmKey);

      expect(find.byType(SwapSheet), findsNothing);
      expect(settings.activeSwaps, hasLength(2));
      final started = settings.activeSwaps.last;
      expect(started.id, isNot(earlier.id));
      expect(tester.widget<SwapDetail>(find.byType(SwapDetail)).swapId, started.id);
      final rows = tester.widgetList<SwapRowView>(find.byType(SwapRowView)).toList();
      expect(rows.map((row) => row.swap.id), [started.id, earlier.id]);
      expect(rows.map((row) => row.isSelected), [true, false]);
    });

    testOnMac('a swap that takes the last place while a review is open: Confirm says the limit and starts nothing, '
        'and the way back leads to no form', (tester) async {
      final running = _running(ActiveSwapsNotifier.maxFollowed - 1);
      final chain = FakeSendChain();
      final approval = FakeUserApproval();
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount))
        ..activeSwaps = [...running];
      final swaps = await _openSheet(tester, chain: chain, approval: approval, settings: settings);
      await _openReview(tester);
      final last = fakeActiveSwap(depositAddress: '0x${'a' * 40}');
      _container(tester).read(activeSwapsProvider.notifier).start(last);
      await tester.pumpAndSettle();
      expect(_key(SwapSheet.confirmKey), findsOneWidget, reason: 'the review stays');

      await _press(tester, SwapSheet.confirmKey);

      expect(_text(tester, SwapSheet.noticeKey), _limitSentence);
      expect(find.byType(SwapSheet), findsOneWidget);
      expect(swaps.created, isEmpty, reason: 'no live order was asked for');
      expect(approval.reasons, isEmpty);
      expect(chain.transfers, isEmpty);
      expect(settings.activeSwaps.map((s) => s.id), [...running.map((s) => s.id), last.id]);

      await _press(tester, SwapSheet.backKey);

      expect(find.text(_limitSentence), findsOneWidget);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);
    });

    testOnMac('a swap in sends nothing: the sheet gives way to the deposit to make', (tester) async {
      final chain = FakeSendChain();
      final approval = FakeUserApproval();
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount));
      await _openSheet(tester, chain: chain, approval: approval, settings: settings);
      await _press(tester, SwapSheet.flipKey);
      await _openReview(tester, amount: '100');

      await _press(tester, SwapSheet.confirmKey);

      expect(approval.reasons, isEmpty);
      expect(chain.transfers, isEmpty);
      expect(find.byType(SwapSheet), findsNothing);
      expect(find.byType(SwapDetail), findsOneWidget);
      expect(find.text(_l10n.swapDepositSent), findsOneWidget);
      expect(settings.activeSwap?.depositByHand, isTrue);
    });

    testOnMac('a live quote that guarantees less replaces the terms and is confirmed with a second press', (
      tester,
    ) async {
      final chain = FakeSendChain();
      final swaps = FakeSwapService();
      swaps.create = (reviewed) async => SwapOrder(
        quote: _requoted(reviewed, amountOut: BigInt.from(99000000), minAmountOut: BigInt.from(98000000)),
        status: SwapStatus.pendingDeposit,
      );
      await _openSheet(tester, swaps: swaps, chain: chain);
      await _openReview(tester);

      await _press(tester, SwapSheet.confirmKey);

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapReviewPriceMoved);
      expect(find.text(_l10n.desktopSwapAtLeastAfterSlippage('98', '1')), findsOneWidget);
      expect(chain.transfers, isEmpty);
      expect(find.byType(SwapSheet), findsOneWidget);

      await _press(tester, SwapSheet.confirmKey);

      expect(chain.transfers, hasLength(1));
      // The order taken is kept: its deposit address is the one paid.
      expect(swaps.created, hasLength(1));
      expect(find.byType(SwapSheet), findsNothing);
    });

    testOnMac('approval refused is said in place: nothing is sent or followed, and it can be asked again', (
      tester,
    ) async {
      final chain = FakeSendChain();
      final approval = FakeUserApproval()..answer = () async => ApprovalResult.declined;
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount));
      await _openSheet(tester, chain: chain, approval: approval, settings: settings);
      await _openReview(tester);

      await _press(tester, SwapSheet.confirmKey);

      expect(_text(tester, SwapSheet.noticeKey), _l10n.sendReviewAuthRequired);
      expect(chain.transfers, isEmpty);
      expect(settings.activeSwap, isNull);

      approval.answer = () async => ApprovalResult.approved;
      await _press(tester, SwapSheet.confirmKey);

      expect(chain.transfers, hasLength(1));
      expect(find.byType(SwapSheet), findsNothing);
    });

    testOnMac('a deposit the chain refuses, and a live quote 1Click refuses, are each said in place', (tester) async {
      final chain = FakeSendChain()..submit = () async => throw StateError('refused');
      final swaps = await _openSheet(tester, chain: chain);
      await _openReview(tester);

      await _press(tester, SwapSheet.confirmKey);
      expect(_text(tester, SwapSheet.noticeKey), _l10n.sendReviewSubmitFailed);

      await _press(tester, SwapSheet.backKey);
      await _typeAmount(tester, '251');
      await _rest(tester);
      await _press(tester, SwapSheet.reviewKey);
      swaps.create = (_) async => throw const SwapApiException(400, 'Quote expired');
      await _press(tester, SwapSheet.confirmKey);

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapQuoteError('Quote expired'));
      expect(find.byType(SwapSheet), findsOneWidget);
    });

    testOnMac('a review opened again takes a live order of its own: what an earlier review was offered is not '
        'what is paid', (tester) async {
      final chain = FakeSendChain();
      final approval = FakeUserApproval()..answer = () async => ApprovalResult.declined;
      final swaps = await _openSheet(tester, chain: chain, approval: approval);
      await _openReview(tester);
      // The live order for 250 is taken, and its approval refused.
      await _press(tester, SwapSheet.confirmKey);
      expect(swaps.created.single.amountIn, _qtc(250));

      await _press(tester, SwapSheet.backKey);
      await _typeAmount(tester, '100');
      await _rest(tester);
      await _press(tester, SwapSheet.reviewKey);
      approval.answer = () async => ApprovalResult.approved;
      await _press(tester, SwapSheet.confirmKey);

      expect(swaps.created.map((quote) => quote.amountIn), [_qtc(250), _qtc(100)]);
      expect(chain.transfers.single.amount, _qtc(100));
    });

    testOnMac('closing the sheet from the review sends nothing and follows nothing', (tester) async {
      final chain = FakeSendChain();
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount));
      final swaps = await _openSheet(tester, chain: chain, settings: settings);
      await _openReview(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      expect(find.byType(SwapSheet), findsNothing);
      expect(swaps.created, isEmpty);
      expect(chain.transfers, isEmpty);
      expect(settings.activeSwap, isNull);
      expect(find.byType(SwapRowView), findsNothing);
    });

    testOnMac('while it confirms, the sheet stays: neither the cross nor Escape closes it', (tester) async {
      final order = Completer<SwapOrder>();
      final swaps = FakeSwapService()..create = (_) => order.future;
      await _openSheet(tester, swaps: swaps);
      await _openReview(tester);

      await tester.tap(_key(SwapSheet.confirmKey));
      await tester.pump();
      expect(_button(tester, SwapSheet.confirmKey).isLoading, isTrue);
      expect(_button(tester, SwapSheet.backKey).isDisabled, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      await tester.tap(find.byKey(ShellSheetHeader.closeGlyphKey));
      await tester.pump();
      expect(find.byType(SwapSheet), findsOneWidget);

      order.completeError(const SwapApiException(503, 'down'));
      await tester.pumpAndSettle();

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapQuoteError('down'));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(SwapSheet), findsNothing);
    });
  });

  group('with as many swaps running as can be followed', () {
    FakeSettingsService following(List<ActiveSwap> swaps) =>
        FakeSettingsService(activeAccount: const RegularAccount(mainAccount))..activeSwaps = swaps;

    testOnMac('Swap opens on the limit, said in place of the form, with Close alone', (tester) async {
      await _openSheet(tester, settings: following(_running(ActiveSwapsNotifier.maxFollowed)));

      expect(find.byType(SwapSheet), findsOneWidget);
      expect(find.text(_limitSentence), findsOneWidget);
      expect(_key(SwapSheet.closeKey), findsOneWidget);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);
      expect(_key(SwapSheet.addressFieldKey), findsNothing);
      expect(_key(SwapSheet.reviewKey), findsNothing);
      expect(_key(SwapSheet.tryAgainKey), findsNothing);
    });

    testOnMac('no quote is asked for meanwhile, and Close closes the sheet with every swap still followed', (
      tester,
    ) async {
      final settings = following(_running(ActiveSwapsNotifier.maxFollowed));
      final swaps = await _openSheet(tester, settings: settings);
      await _rest(tester);

      expect(swaps.quoteRequests, isEmpty);
      expect(swaps.created, isEmpty);

      await _press(tester, SwapSheet.closeKey);

      expect(find.byType(SwapSheet), findsNothing);
      expect(settings.activeSwaps, hasLength(ActiveSwapsNotifier.maxFollowed));
    });

    testOnMac('one of them put away while the sheet is open: the form takes the place of the limit', (tester) async {
      final running = _running(ActiveSwapsNotifier.maxFollowed);
      await _openSheet(tester, settings: following(running));
      expect(_key(SwapSheet.amountFieldKey), findsNothing);

      await _container(tester).read(activeSwapsProvider.notifier).remove(running.first.id);
      await tester.pumpAndSettle();

      expect(find.text(_limitSentence), findsNothing);
      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);
      expect(_button(tester, SwapSheet.reviewKey).isDisabled, isFalse);
    });

    testOnMac('with one fewer running, Swap opens on the form', (tester) async {
      await _openSheet(tester, settings: following(_running(ActiveSwapsNotifier.maxFollowed - 1)));

      expect(find.text(_limitSentence), findsNothing);
      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);
    });

    testOnMac('a swap that has ended takes no place: one fewer running and one complete, Swap opens on the form', (
      tester,
    ) async {
      final complete = fakeActiveSwap(status: SwapStatus.success, depositAddress: '0x${'a' * 40}');
      await _openSheet(tester, settings: following([..._running(ActiveSwapsNotifier.maxFollowed - 1), complete]));

      expect(find.text(_limitSentence), findsNothing);
      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);
    });

    testOnMac('where swaps turn disabled for the location, that is what is said, and not the limit', (tester) async {
      final config = FakeRemoteConfigService(RemoteConfigModel.defaults);
      await _openSheet(tester, remoteConfig: config, settings: following(_running(ActiveSwapsNotifier.maxFollowed)));
      expect(find.text(_limitSentence), findsOneWidget);

      config.remote = swapsNotOffered;
      unawaited(_container(tester).read(remoteConfigProvider.notifier).syncConfig());
      await tester.pumpAndSettle();

      expect(_caps(_l10n.swapDisabledTitle), findsOneWidget);
      expect(find.text(_limitSentence), findsNothing);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);
    });

    testOnMac('the limit fits the smallest window', (tester) async {
      await _openSheet(
        tester,
        settings: following(_running(ActiveSwapsNotifier.maxFollowed)),
        window: const Size(960, 640),
      );

      expect(find.text(_limitSentence), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('saved addresses', () {
    const older = '0x1111111111111111111111111111111111111111';
    const onEthereum = '0x2222222222222222222222222222222222222222';

    /// 1Click with two addresses saved on Arbitrum, [swapRecipient] the more
    /// recent, and one on Ethereum.
    FakeSwapService withSaved() => FakeSwapService()
      ..saved['ARB'] = [swapRecipient, older]
      ..saved['ETH'] = [onEthereum];

    String addressTyped(WidgetTester tester) =>
        tester.widget<EditableText>(_in(SwapSheet.addressFieldKey, find.byType(EditableText))).controller.text;

    testOnMac('the list of saved addresses fades its edges', (tester) async {
      await _openSheet(tester, swaps: withSaved());

      expectScrollingFades(tester, _key(SwapSheet.savedListKey));
    });

    testOnMac("an empty address field offers the chain's saved addresses, the most recent first", (tester) async {
      await _openSheet(tester, swaps: withSaved());

      expect(_caps(_l10n.swapSavedAddressesTitle), findsOneWidget);
      final recent = tester.getTopLeft(_key(SwapSheet.savedRowKey(swapRecipient))).dy;
      expect(recent, lessThan(tester.getTopLeft(_key(SwapSheet.savedRowKey(older))).dy));
      expect(_key(SwapSheet.savedRowKey(onEthereum)), findsNothing);
    });

    testOnMac('the saved addresses sit in a frame, their heading inside it over a hairline, as Send\'s recents', (
      tester,
    ) async {
      await _openSheet(tester, swaps: withSaved());

      final frame = tester.getRect(_key(SwapSheet.savedFrameKey));
      final heading = tester.getRect(_in(SwapSheet.savedFrameKey, _caps(_l10n.swapSavedAddressesTitle)));
      final list = tester.getRect(_in(SwapSheet.savedFrameKey, _key(SwapSheet.savedListKey)));
      expect(heading.left, greaterThan(frame.left));
      expect(heading.top, greaterThan(frame.top));
      expect(list.top, greaterThan(heading.bottom));
      expect(list.left, frame.left);
      expect(list.right, frame.right);
      expect(frame.left, tester.getRect(_key(SwapSheet.addressFieldKey)).left);
    });

    testOnMac('a chain with nothing saved shows no list, and no heading for one', (tester) async {
      await _openSheet(tester);

      expect(_caps(_l10n.swapSavedAddressesTitle), findsNothing);
      expect(_key(SwapSheet.savedListKey), findsNothing);
    });

    testOnMac('a press on a saved address fills the field, and the list gives way', (tester) async {
      await _openSheet(tester, swaps: withSaved());

      await _press(tester, SwapSheet.savedRowKey(older));

      expect(addressTyped(tester), older);
      expect(_key(SwapSheet.savedListKey), findsNothing);
    });

    testOnMac("a token on another chain brings that chain's saved addresses", (tester) async {
      await _openSheet(tester, swaps: withSaved());

      await _pickToken(tester, usdcOnEthereum);

      expect(_key(SwapSheet.savedRowKey(onEthereum)), findsOneWidget);
      expect(_key(SwapSheet.savedRowKey(swapRecipient)), findsNothing);
    });

    testOnMac('saving is offered for an address that is not saved yet, and only for one', (tester) async {
      await _openSheet(tester, swaps: withSaved());
      expect(_key(SwapSheet.saveAddressKey), findsNothing);

      await _typeAddress(tester, _otherAddress);
      expect(_key(SwapSheet.saveAddressKey), findsOneWidget);

      await _typeAddress(tester, older);
      expect(_key(SwapSheet.saveAddressKey), findsNothing);
    });

    testOnMac('ticked, the address is saved for its chain as the review opens; unticked, nothing is', (tester) async {
      final swaps = withSaved();
      await _openSheet(tester, swaps: swaps);
      await _openReview(tester, address: _otherAddress);
      expect(swaps.saved['ARB'], [swapRecipient, older]);

      await _press(tester, SwapSheet.backKey);
      await _tick(tester, SwapSheet.saveAddressKey);
      // Not before the swap is reviewed.
      expect(swaps.saved['ARB'], [swapRecipient, older]);
      await _press(tester, SwapSheet.reviewKey);

      expect(_key(SwapSheet.confirmKey), findsOneWidget);
      expect(swaps.saved['ARB'], [_otherAddress, swapRecipient, older]);
      expect(swaps.saved['ETH'], [onEthereum]);
    });

    testOnMac('a review that does not open saves nothing', (tester) async {
      final swaps = withSaved()..quote = (_) async => throw const SwapApiException(400, 'Amount is too low');
      await _openSheet(tester, swaps: swaps);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, _otherAddress);
      await _tick(tester, SwapSheet.saveAddressKey);
      await _rest(tester);

      await _press(tester, SwapSheet.reviewKey);
      await _rest(tester);

      expect(_key(SwapSheet.confirmKey), findsNothing);
      expect(swaps.saved['ARB'], [swapRecipient, older]);
    });

    testOnMac('a save that fails is said and the review stays shut; unticked, the swap goes on', (tester) async {
      final swaps = withSaved()..saveError = StateError('disk full');
      await _openSheet(tester, swaps: swaps);
      await _typeAmount(tester, '250');
      await _typeAddress(tester, _otherAddress);
      await _tick(tester, SwapSheet.saveAddressKey);
      await _rest(tester);

      await _press(tester, SwapSheet.reviewKey);

      expect(
        _text(tester, SwapSheet.savedProblemKey),
        _l10n.desktopSwapSavedAddressesUnavailable('Bad state: disk full'),
      );
      expect(_key(SwapSheet.confirmKey), findsNothing);

      await _tick(tester, SwapSheet.saveAddressKey);
      expect(_key(SwapSheet.savedProblemKey), findsNothing);
      await _press(tester, SwapSheet.reviewKey);

      expect(_key(SwapSheet.confirmKey), findsOneWidget);
    });

    testOnMac('turning the swap around keeps the list, and the tick', (tester) async {
      await _openSheet(tester, swaps: withSaved());

      await _press(tester, SwapSheet.flipKey);
      expect(_key(SwapSheet.savedRowKey(swapRecipient)), findsOneWidget);

      await _typeAddress(tester, _otherAddress);
      await _tick(tester, SwapSheet.saveAddressKey);
      await _press(tester, SwapSheet.flipKey);

      expect(tester.widget<DesktopCheckbox>(_key(SwapSheet.saveAddressKey)).value, isTrue);
    });

    testOnMac('Remove in a saved address\'s menu forgets it', (tester) async {
      final swaps = withSaved();
      await _openSheet(tester, swaps: swaps);

      await tester.tap(_key(SwapSheet.savedRowKey(older)), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(ContextMenuRegion.menuKey),
          matching: find.text(_l10n.desktopSwapRemoveSavedAddress),
        ),
      );
      await tester.pumpAndSettle();

      expect(swaps.saved['ARB'], [swapRecipient]);
      expect(_key(SwapSheet.savedRowKey(older)), findsNothing);
      expect(_key(SwapSheet.savedRowKey(swapRecipient)), findsOneWidget);
      // Opening its menu did not pick it.
      expect(addressTyped(tester), isEmpty);
    });

    testOnMac('a removal that fails is said, and the address stays', (tester) async {
      final swaps = withSaved()..removeError = StateError('disk full');
      await _openSheet(tester, swaps: swaps);

      await tester.tap(_key(SwapSheet.savedRowKey(older)), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(ContextMenuRegion.menuKey),
          matching: find.text(_l10n.desktopSwapRemoveSavedAddress),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        _text(tester, SwapSheet.savedProblemKey),
        _l10n.desktopSwapSavedAddressesUnavailable('Bad state: disk full'),
      );
      expect(_key(SwapSheet.savedRowKey(older)), findsOneWidget);
    });

    Future<void> removeFromMenu(WidgetTester tester, String address) async {
      await tester.tap(_key(SwapSheet.savedRowKey(address)), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byKey(ContextMenuRegion.menuKey),
          matching: find.text(_l10n.desktopSwapRemoveSavedAddress),
        ),
      );
      await tester.pumpAndSettle();
    }

    testOnMac("a removal that ends after the form moved to another chain leaves that chain's addresses in place", (
      tester,
    ) async {
      final swaps = withSaved()..removeHold = Completer<void>();
      await _openSheet(tester, swaps: swaps);

      await removeFromMenu(tester, older);
      await _pickToken(tester, usdcOnEthereum);
      expect(_key(SwapSheet.savedRowKey(onEthereum)), findsOneWidget);

      swaps.removeHold!.complete();
      await tester.pumpAndSettle();

      expect(swaps.saved['ARB'], [swapRecipient]);
      expect(_key(SwapSheet.savedRowKey(onEthereum)), findsOneWidget);
      expect(_key(SwapSheet.savedRowKey(swapRecipient)), findsNothing);
    });

    testOnMac('a removal that fails after the form moved to another chain says nothing there', (tester) async {
      final swaps = withSaved()
        ..removeHold = Completer<void>()
        ..removeError = StateError('disk full');
      await _openSheet(tester, swaps: swaps);

      await removeFromMenu(tester, older);
      await _pickToken(tester, usdcOnEthereum);
      swaps.removeHold!.complete();
      await tester.pumpAndSettle();

      expect(_key(SwapSheet.savedProblemKey), findsNothing);
      expect(_key(SwapSheet.savedRowKey(onEthereum)), findsOneWidget);
    });

    testOnMac('saved addresses that cannot be read are said, and the form works without them', (tester) async {
      final swaps = withSaved()..savedReadError = StateError('unreadable');
      await _openSheet(tester, swaps: swaps);

      expect(
        _text(tester, SwapSheet.savedProblemKey),
        _l10n.desktopSwapSavedAddressesUnavailable('Bad state: unreadable'),
      );
      expect(_key(SwapSheet.savedListKey), findsNothing);
      expect(_key(SwapSheet.amountFieldKey), findsOneWidget);
    });

    testOnMac('a long list does not overflow the smallest window', (tester) async {
      final swaps = FakeSwapService()..saved['ARB'] = [for (var i = 10; i < 30; i++) '0x${'$i' * 20}'];
      await _openSheet(tester, swaps: swaps, window: const Size(960, 640));

      expect(_key(SwapSheet.savedListKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('confirming, with the deposit going out', () {
    testOnMac("the way back in the sheet's title does nothing: the review stays until the deposit has landed, and "
        'its swap is followed', (tester) async {
      final landing = Completer<String>();
      final chain = FakeSendChain()..submit = () => landing.future;
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount));
      final swaps = await _openSheet(tester, chain: chain, settings: settings);
      await _openReview(tester);

      await tester.tap(_key(SwapSheet.confirmKey));
      // Approved, and handed to the chain, which has not answered.
      await tester.pump();
      await tester.pump();
      expect(_button(tester, SwapSheet.confirmKey).isLoading, isTrue);

      await tester.tap(find.byKey(ShellSheetHeader.backKey));
      await tester.pump();

      // Still the review: no form to cancel from, or to start another swap on.
      expect(_key(SwapSheet.confirmKey), findsOneWidget);
      expect(_key(SwapSheet.amountFieldKey), findsNothing);
      expect(_key(SwapSheet.cancelKey), findsNothing);

      landing.complete('0xhash');
      await tester.pumpAndSettle();

      expect(find.byType(SwapSheet), findsNothing);
      expect(swaps.created, hasLength(1));
      expect(settings.activeSwap?.depositTxHash, '0xhash');
      expect(find.byType(SwapRowView), findsOneWidget);
    });

    testOnMac('while approval is asked, a balance that really drops is said: the review says the balance is short', (
      tester,
    ) async {
      final asked = Completer<ApprovalResult>();
      final chain = FakeSendChain();
      final approval = FakeUserApproval()..answer = () => asked.future;
      await _openSheet(tester, chain: chain, approval: approval);
      await _openReview(tester);

      await tester.tap(_key(SwapSheet.confirmKey));
      await tester.pump();
      await tester.pump();
      expect(approval.reasons, hasLength(1));
      expect(_button(tester, SwapSheet.confirmKey).isLoading, isTrue);
      expect(_key(SwapSheet.noticeKey), findsNothing);

      // A send from elsewhere, not this swap's deposit, leaves Main less than
      // the swap.
      holdBackSend(_container(tester), from: mainAccount.accountId, amount: _qtc(1100));
      await tester.pump();

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapReviewInsufficient('QTC'));

      asked.complete(ApprovalResult.declined);
      await tester.pumpAndSettle();

      expect(chain.transfers, isEmpty);
      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapReviewInsufficient('QTC'));
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isTrue);
    });

    // The wallet lists a deposit as pending before it is broadcast, so what
    // the account can spend drops below a swap of all of it while it goes out.
    testOnMac('MAX: while the deposit goes out, and while the sheet slides away once it went out, the review does '
        'not say the balance is short', (tester) async {
      final landing = Completer<String>();
      final chain = FakeSendChain();
      chain.submit = () {
        _holdBackDeposit(tester);
        return landing.future;
      };
      final settings = FakeSettingsService(activeAccount: const RegularAccount(mainAccount));
      // With motion: the sheet takes its time to slide away.
      final swaps = await _openSheet(tester, chain: chain, settings: settings, reduceMotion: false);
      await _press(tester, SwapSheet.maxKey);
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      await _press(tester, SwapSheet.reviewKey);
      expect(_key(SwapSheet.noticeKey), findsNothing);

      await tester.tap(_key(SwapSheet.confirmKey));
      // Approved, and handed to the chain, which has not answered.
      await tester.pump();
      await tester.pump();

      expect(_button(tester, SwapSheet.confirmKey).isLoading, isTrue);
      expect(_key(SwapSheet.noticeKey), findsNothing);

      // It went out, and stays held back until it is found in a block: the
      // sheet is on its way out, its review still drawn.
      landing.complete('0xhash');
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(settings.activeSwap?.depositTxHash, '0xhash');
      expect(find.byType(SwapSheet), findsOneWidget, reason: 'the sheet is still sliding away');
      expect(_key(SwapSheet.noticeKey), findsNothing);
      expect(_button(tester, SwapSheet.confirmKey).isLoading, isTrue);

      // Past the slide. The swap now followed turns without end, so nothing
      // settles.
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump();

      expect(find.byType(SwapSheet), findsNothing);
      expect(swaps.created, hasLength(1));
      expect(find.byType(SwapRowView), findsOneWidget);
    });

    testOnMac('MAX: a deposit the chain refuses says it failed; from then on the review is judged against the '
        'balance again', (tester) async {
      final refusal = Completer<String>();
      final chain = FakeSendChain();
      chain.submit = () {
        _holdBackDeposit(tester);
        return refusal.future;
      };
      await _openSheet(tester, chain: chain);
      await _press(tester, SwapSheet.maxKey);
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      await _press(tester, SwapSheet.reviewKey);
      await tester.tap(_key(SwapSheet.confirmKey));
      await tester.pump();
      await tester.pump();

      // As the wallet does: a refused deposit is no longer held back.
      _container(tester).read(pendingTransactionsProvider.notifier).remove(_heldBackId);
      refusal.completeError(StateError('refused'));
      await tester.pumpAndSettle();

      expect(_text(tester, SwapSheet.noticeKey), _l10n.sendReviewSubmitFailed);
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isFalse);
      expect(_button(tester, SwapSheet.confirmKey).isLoading, isFalse);

      // The refused deposit is added back no longer: a send from elsewhere
      // leaves Main less than a swap of all it had.
      holdBackSend(_container(tester), from: mainAccount.accountId, amount: _qtc(100));
      await tester.pump();

      expect(_text(tester, SwapSheet.noticeKey), _l10n.swapReviewInsufficient('QTC'));
      expect(_button(tester, SwapSheet.confirmKey).isDisabled, isTrue);
    });
  });

  group('room', () {
    testOnMac('nothing overflows in the smallest window: the form, the token list, the review', (tester) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async => fakeQuoteFor(request, withdrawFee: BigInt.from(20000), feeBps: 30);
      await _openSheet(tester, swaps: swaps, window: const Size(960, 640));
      await _typeAmount(tester, '250');
      await _typeAddress(tester, _otherAddress);
      await _rest(tester);
      expect(tester.takeException(), isNull);

      await _press(tester, SwapSheet.tokenButtonKey);
      expect(tester.takeException(), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();

      await _press(tester, SwapSheet.reviewKey);
      expect(_key(SwapSheet.confirmKey), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testOnMac('in the smallest window the form keeps Review in place, and its body scrolls to the last fees', (
      tester,
    ) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async => fakeQuoteFor(request, withdrawFee: BigInt.from(20000), feeBps: 30);
      await _openSheet(tester, swaps: swaps, window: const Size(960, 640));
      await _typeAmount(tester, '250');
      await _typeAddress(tester, swapRecipient);
      await _rest(tester);
      final review = tester.getRect(_key(SwapSheet.reviewKey));
      final rule = tester.getRect(find.byKey(SheetScaffold.footerRuleKey));

      await tester.ensureVisible(_caps(_l10n.swapReviewWithdrawalFee));
      await tester.pumpAndSettle();

      expect(tester.getRect(find.text('0.02 USDC')).bottom, lessThanOrEqualTo(rule.top));
      expect(tester.getRect(_key(SwapSheet.reviewKey)), review);
      expect(tester.takeException(), isNull);
    });

    testOnMac('a large swap\'s review puts what is received under what is paid, every digit shown', (tester) async {
      await _openSheet(tester, held: _qtc(200000000));

      await _openReview(tester, amount: '123456789.1234');

      final pay = tester.getRect(_caps(_l10n.swapYouPay));
      final receive = tester.getRect(_caps(_l10n.swapYouReceive));
      final paid = find.text('123,456,789.1246');
      expect(receive.left, pay.left);
      expect(receive.top, greaterThan(tester.getRect(_inSheet(paid)).bottom));
      for (final paragraph in tester.renderObjectList<RenderParagraph>(_inSheet(find.byType(RichText)))) {
        expect(paragraph.didExceedMaxLines, isFalse);
      }
      expect(tester.takeException(), isNull);
    });

    testOnMac('in the smallest window the longest review\'s header and buttons stay in place, and only its terms '
        'scroll', (tester) async {
      final swaps = FakeSwapService();
      swaps.quote = (request) async =>
          fakeQuoteFor(request, withdrawFee: BigInt.from(20000), feeBps: 30, refundFee: _qtc(0.05));
      await _openSheet(tester, swaps: swaps, window: const Size(960, 640));
      await _typeAddress(tester, swapRecipient);
      await _typeAmount(tester, '250');
      await _press(tester, SwapSheet.otherAmountKey);
      await _typeAmount(tester, '100');
      await _rest(tester);
      await _press(tester, SwapSheet.reviewKey);
      expect(tester.takeException(), isNull);
      Rect rectOf(Finder finder) => tester.getRect(finder);
      final header = rectOf(find.byType(ShellSheetHeader));
      final confirm = rectOf(_key(SwapSheet.confirmKey));
      final rule = rectOf(find.byKey(SheetScaffold.footerRuleKey));
      final firstLine = find.text(_l10n.swapRate);
      final before = rectOf(firstLine);

      await tester.drag(firstLine, const Offset(0, -200));
      await tester.pumpAndSettle();

      expect(rectOf(firstLine).top, lessThan(before.top));
      expect(rectOf(find.byType(ShellSheetHeader)), header);
      expect(rectOf(_key(SwapSheet.confirmKey)), confirm);
      expect(rectOf(find.byKey(SheetScaffold.footerRuleKey)), rule);
    });
  });
}
