import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// A label and what stands for it, at the two ends of a line, the label
/// level with the value's first line. A line [under] the value, such as what
/// a figure is worth, hangs under it at the same end.
class SummaryRow extends StatelessWidget {
  const SummaryRow({
    super.key,
    required Widget this.label,
    required Widget this.value,
    this.under,
    this.padsBelow = true,
  }) : line = null;

  /// A row whose first [line] is laid out by its caller, as one whose label
  /// gives way to its value.
  const SummaryRow.line({super.key, required Widget this.line, this.under, this.padsBelow = true})
    : label = null,
      value = null;

  final Widget? label;
  final Widget? value;
  final Widget? line;
  final Widget? under;

  /// Whether the row leaves its room below its lines, as all do but the last
  /// before the sheet's footer, which leaves that room to the footer.
  final bool padsBelow;

  /// The room above and below a block that is not a row of its own, as an
  /// address under its label, so its text starts about where a row's does.
  static const padding = EdgeInsets.symmetric(vertical: 9);

  /// How far a row of one line steps down, whether it holds a line of text or
  /// an account's badge. One that needs more grows.
  static const double height = 34;

  /// How tall a row's first line is: as tall as an account's badge. The label
  /// and the value's first line are both centred on it.
  static const double firstLine = 24;

  /// The room above and below a row's lines.
  static const double room = (height - firstLine) / 2;

  /// The least space between the label and what stands for it.
  static const double gap = 16;

  @override
  Widget build(BuildContext context) {
    final first = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: firstLine),
      child:
          line ??
          Row(
            children: [
              label!,
              const SizedBox(width: gap),
              Expanded(
                child: Align(alignment: AlignmentDirectional.centerEnd, child: value),
              ),
            ],
          ),
    );
    final under = this.under;

    return Padding(
      padding: EdgeInsets.only(top: room, bottom: padsBelow ? room : 0),
      child: under == null
          ? first
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                first,
                Align(alignment: AlignmentDirectional.centerEnd, child: under),
              ],
            ),
    );
  }
}

/// A label and its figure at the two ends of a line.
class FigureRow extends StatelessWidget {
  const FigureRow({
    super.key,
    required this.label,
    required String this.value,
    this.isStrong = false,
    this.isQuiet = false,
    this.updating = false,
    this.padsBelow = true,
  }) : assert(!(isStrong && isQuiet), 'A line is strong or quiet, not both.');

  /// The line of a figure not known yet, turning where it will stand.
  const FigureRow.loading({super.key, required this.label, this.isStrong = false, this.padsBelow = true})
    : value = null,
      isQuiet = false,
      updating = false;

  final String label;
  final String? value;
  final bool isStrong;

  /// A term under what matters more, drawn a step quieter: its label and
  /// figure both in a dimmer tone.
  final bool isQuiet;

  /// The figure is the one before, standing while the new one is worked
  /// out: it turns beside it.
  final bool updating;

  /// As [SummaryRow.padsBelow].
  final bool padsBelow;

  @override
  Widget build(BuildContext context) {
    return SummaryRow(
      padsBelow: padsBelow,
      label: Text(
        label,
        style: context.themeTextV3.body.copyWith(
          color: isStrong
              ? context.colorsV3.textContent
              : isQuiet
              ? context.colorsV3.textMuted2
              : context.colorsV3.textMuted,
        ),
      ),
      value: switch (value) {
        final value? when updating => UpdatingFigure(value, isStrong: isStrong, isQuiet: isQuiet),
        final value? => FigureText(value, isStrong: isStrong, isQuiet: isQuiet),
        null => const FigureLoader(),
      },
    );
  }
}

/// Where a figure not known yet will stand, as Send's fee says it is on its
/// way.
class FigureLoader extends StatelessWidget {
  const FigureLoader({super.key});

  @override
  Widget build(BuildContext context) => const Loader(size: 12);
}

/// A figure that stands while the new one is worked out, turning beside it.
class UpdatingFigure extends StatelessWidget {
  const UpdatingFigure(this.value, {super.key, this.isStrong = false, this.isQuiet = false});

  final String value;
  final bool isStrong;
  final bool isQuiet;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const FigureLoader(),
        const SizedBox(width: 8),
        Flexible(
          child: FigureText(value, isStrong: isStrong, isQuiet: isQuiet),
        ),
      ],
    );
  }
}

/// A figure, or other short text, at the end of its line.
class FigureText extends StatelessWidget {
  const FigureText(this.value, {super.key, this.isStrong = false, this.isQuiet = false});

  final String value;
  final bool isStrong;

  /// Drawn a step dimmer, as a quiet term's figure is.
  final bool isQuiet;

  @override
  Widget build(BuildContext context) {
    final text = context.themeTextV3;

    return Text(
      value,
      textAlign: TextAlign.end,
      overflow: TextOverflow.ellipsis,
      style: (isStrong ? text.bodyEmphasis : text.body).copyWith(
        color: isQuiet ? context.colorsV3.textMuted : context.colorsV3.textContent,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
  }
}
