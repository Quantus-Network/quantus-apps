import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/components/scroll_edge_fade.dart';
import 'package:quantus_desktop_wallet/utils/ascii_field.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// What Activity shows when the open account has none: that there are no
/// transactions yet and how to get some (the receive details beside the
/// balance), over the website's Chladni figure, still, in orange that fades
/// in toward the bottom.
class ActivityEmpty extends ConsumerWidget {
  const ActivityEmpty({super.key, required this.fieldKey});

  final Key fieldKey;

  /// The space between the top of the panel's body and the first line.
  static const double _top = 76;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return Stack(
      fit: StackFit.expand,
      children: [
        // A picture: a screen reader skips it.
        ExcludeSemantics(child: _ChladniBackdrop(key: fieldKey)),
        // The lines stand [_top] down where there is room; in a short panel
        // that space gives way first, and only then do they scroll.
        LayoutBuilder(
          builder: (context, box) => ScrollEdgeFade(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: box.maxHeight),
                child: IntrinsicHeight(
                  child: Column(
                    children: [
                      Flexible(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: _top),
                          child: const SizedBox.expand(),
                        ),
                      ),
                      Text(
                        l10n.activityEmpty,
                        textAlign: TextAlign.center,
                        style: text.bodyLarge.copyWith(color: colors.textContent),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n.desktopActivityEmptyReceive,
                        textAlign: TextAlign.center,
                        style: text.body.copyWith(color: colors.textMuted),
                      ),
                      const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The website's Chladni figure, every cell drawn ([renderChladniDensity]),
/// in small monospace characters across the whole panel, still, in orange
/// that is clear at the top and comes in toward the bottom.
class _ChladniBackdrop extends StatelessWidget {
  const _ChladniBackdrop({super.key});

  /// Wave mode (m, n), the Figma's "Chladni n=4 m=7".
  static const _m = 7;
  static const _n = 4;

  static const double _fontSize = 9;
  static const double _lineHeight = 11;
  static const double _letterSpacing = 2.1;

  /// Geist Mono's advance is 0.6 of its size, plus the spacing.
  static const double _cellWidth = _fontSize * 0.6 + _letterSpacing;

  @override
  Widget build(BuildContext context) {
    final orange = context.colorsV3.accentFlare;
    final style = context.themeTextV3.dataAddress.copyWith(
      fontSize: _fontSize,
      height: _lineHeight / _fontSize,
      letterSpacing: _letterSpacing,
      color: orange,
    );

    return RepaintBoundary(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final field = renderChladniDensity(
            m: _m,
            n: _n,
            cols: (constraints.maxWidth / _cellWidth).ceil(),
            rows: (constraints.maxHeight / _lineHeight).ceil(),
          );
          return ShaderMask(
            blendMode: BlendMode.dstIn,
            shaderCallback: (bounds) => LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.white.useOpacity(0), Colors.white.useOpacity(0.09), Colors.white.useOpacity(0.2)],
              stops: const [0.36, 0.66, 1],
            ).createShader(bounds),
            child: ClipRect(
              child: OverflowBox(
                alignment: Alignment.topLeft,
                minWidth: 0,
                minHeight: 0,
                maxWidth: double.infinity,
                maxHeight: double.infinity,
                child: Text(field, style: style, softWrap: false, textScaler: TextScaler.noScaling),
              ),
            ),
          );
        },
      ),
    );
  }
}
