import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';
import 'package:wallet_core/providers/wallet_providers.dart';
import 'package:resonance_network_wallet/v2/components/amount_box.dart';
import 'package:resonance_network_wallet/v2/components/link_button.dart';
import 'package:resonance_network_wallet/v2/screens/swap/swap_summary.dart';
import 'package:wallet_core/providers/swap_providers.dart';

/// Picks the slippage tolerance for the next quote, applied by Save. Custom
/// takes any tolerance up to [swapSlippageMaxBps] in hundredths of a percent.
Future<int?> showSwapSlippageSheet(
  BuildContext context, {
  int? reviewBps,
  int recommendedBps = SwapService.defaultSlippageBps,
}) => BottomSheetContainer.show<int>(context, builder: (_) => _SwapSlippageSheet(reviewBps, recommendedBps));

class _SwapSlippageSheet extends ConsumerStatefulWidget {
  const _SwapSlippageSheet(this.reviewBps, this.recommendedBps);

  final int recommendedBps;

  final int? reviewBps;

  @override
  ConsumerState<_SwapSlippageSheet> createState() => _SwapSlippageSheetState();
}

class _SwapSlippageSheetState extends ConsumerState<_SwapSlippageSheet> {
  static const _customBoxWidth = 64.0;
  static const _customBoxHeight = 36.0;

  final _customController = TextEditingController();
  final _customFocus = FocusNode();

  /// The option picked; null once Custom is.
  int? _picked;

  @override
  void initState() {
    super.initState();
    final int bps = widget.reviewBps ?? ref.read(swapSlippageBpsProvider);
    _picked = swapSlippageOptionsBps.contains(bps) ? bps : null;
    if (_picked == null) {
      _customController.text = ref
          .read(numberFormattingServiceProvider)
          .formatExactAmount(BigInt.from(bps), decimals: 2);
    }
    _customController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _customController.dispose();
    _customFocus.dispose();
    super.dispose();
  }

  void _pick(int bps) {
    _customFocus.unfocus();
    setState(() => _picked = bps);
  }

  void _slide(int bps) {
    _customFocus.unfocus();
    if (swapSlippageOptionsBps.contains(bps)) {
      _pick(bps);
      return;
    }
    _customController.text = ref.read(numberFormattingServiceProvider).formatExactAmount(BigInt.from(bps), decimals: 2);
    setState(() => _picked = null);
  }

  void _pickCustom() {
    setState(() => _picked = null);
    _customFocus.requestFocus();
  }

  void _save(int bps) {
    if (widget.reviewBps == null) ref.read(swapSlippageBpsProvider.notifier).state = bps;
    Navigator.pop(context, bps);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final custom = _picked == null;
    final customBps = ref.watch(numberFormattingServiceProvider).parseAmount(_customController.text, decimals: 2);
    final tooHigh = customBps != null && customBps > BigInt.from(swapSlippageMaxBps);
    final bps = custom
        ? (customBps == null || customBps <= BigInt.zero || tooHigh ? null : customBps.toInt())
        : _picked;

    return BottomSheetContainer(
      title: l10n.swapSlippageTitle,
      trailing: QuantusIconButton.ghost(
        icon: Icons.close,
        onTap: () => Navigator.pop(context),
        size: IconButtonSize.small,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l10n.swapSlippageBody, style: text.body.copyWith(color: colors.textMuted)),
          const SizedBox(height: 16),
          _ToleranceSlider(bps: bps, recommended: widget.recommendedBps, onChanged: _slide),
          const SizedBox(height: 12),
          for (final option in swapSlippageOptionsBps) ...[
            _option(
              colors,
              text,
              label: l10n.commonPercent(slippagePercentLabel(option)),
              selected: _picked == option,
              onTap: () => _pick(option),
            ),
            const SizedBox(height: 8),
          ],
          _option(
            colors,
            text,
            label: l10n.swapSlippageCustom,
            selected: custom,
            error: tooHigh,
            onTap: _pickCustom,
            trailing: custom ? _customField(colors, text) : null,
          ),
          if (tooHigh) ...[
            const SizedBox(height: 16),
            Text(
              l10n.swapSlippageCustomMax(slippagePercentLabel(swapSlippageMaxBps)),
              textAlign: TextAlign.center,
              style: text.caption.copyWith(color: colors.semanticEmber),
            ),
          ],
          if (bps != null) SwapWarnings(quote: null, slippageBps: bps),
          const SizedBox(height: 16),
          QuantusButton.simple(
            label: l10n.commonSave,
            isDisabled: bps == null,
            onTap: bps == null ? null : () => _save(bps),
          ),
        ],
      ),
    );
  }

  /// A full-width option: the picked one is outlined, one in [error] in ember.
  Widget _option(
    AppColorsV3 colors,
    AppTextThemeV3 text, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
    bool error = false,
    Widget? trailing,
  }) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          borderRadius: context.radiusV3.mdBorder,
          border: Border.all(
            color: error
                ? colors.semanticEmber
                : selected
                ? colors.textContent
                : colors.borderHairline,
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: text.bodyLarge.copyWith(color: colors.textContent)),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }

  Widget _customField(AppColorsV3 colors, AppTextThemeV3 text) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        AmountBox(
          width: _customBoxWidth,
          height: _customBoxHeight,
          child: AmountBoxField(
            controller: _customController,
            focusNode: _customFocus,
            style: text.bodyLarge,
            maxDecimalPlaces: 2,
          ),
        ),
        const SizedBox(width: 4),
        Text('%', style: text.bodyLarge.copyWith(color: colors.textContent)),
      ],
    );
  }
}

class _ToleranceSlider extends ConsumerWidget {
  const _ToleranceSlider({required this.bps, required this.recommended, required this.onChanged});

  final int? bps;
  final int recommended;
  final ValueChanged<int> onChanged;

  // Give the low end of the 0.01%–99% range room for fine adjustments.
  double _position(int value) => math.log(value) / math.log(swapSlippageMaxBps);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final l10n = ref.watch(l10nProvider);
    final marker = _position(recommended);
    final label = l10n.swapSlippageRecommended(slippagePercentLabel(recommended));
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: LinkButton(label: label, onTap: () => onChanged(recommended)),
              ),
            ),
            if (bps case final value?)
              Text(
                l10n.commonPercent(slippagePercentLabel(value)),
                style: text.labelData.copyWith(color: colors.textContent),
              ),
          ],
        ),
        Stack(
          alignment: Alignment.center,
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: colors.accentFlare,
                inactiveTrackColor: colors.borderHairline,
                thumbColor: colors.accentFlare,
                overlayColor: colors.accentFlare.useOpacity(0.15),
                trackHeight: 3,
              ),
              child: Slider(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                value: _position(bps ?? 1),
                semanticFormatterCallback: (position) => l10n.commonPercent(slippagePercentLabel(_value(position))),
                onChanged: (position) => onChanged(_value(position)),
              ),
            ),
            IgnorePointer(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Align(
                  alignment: AlignmentDirectional(2 * marker - 1, 0),
                  child: Container(
                    height: 8,
                    width: 8,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: colors.accentFlare,
                      border: Border.all(color: colors.textContent),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  int _value(double position) => math.pow(swapSlippageMaxBps, position).round();
}
