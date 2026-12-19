import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// A row of segments, equally wide, of which one is chosen: a choice among a
/// few things that changes what is shown under it.
///
/// Tab reaches it as one stop, and the left and right arrows move the choice;
/// a screen reader hears each segment by its name, and which is chosen, in a
/// group called [label]. With no [onChanged] it is dimmed and does none of
/// this.
class SegmentedControl<T> extends StatefulWidget {
  const SegmentedControl({
    super.key,
    required this.label,
    required this.segments,
    required this.value,
    required this.onChanged,
  });

  /// What a screen reader calls the group.
  final String label;

  /// Each value with the name it is shown by.
  final List<(T, String)> segments;

  final T value;
  final ValueChanged<T>? onChanged;

  static const double height = 30;

  static const focusRingKey = Key('segmented-control-focus-ring');
  static const dimKey = Key('segmented-control-dim');

  @override
  State<SegmentedControl<T>> createState() => _SegmentedControlState<T>();
}

class _SegmentedControlState<T> extends State<SegmentedControl<T>> {
  bool _isFocused = false;

  bool get _isAvailable => widget.onChanged != null;

  void _choose(T value) {
    if (value != widget.value) widget.onChanged?.call(value);
  }

  /// Chooses the segment [by] places after the chosen one, if there is one.
  void _move(int by) {
    final index = widget.segments.indexWhere((segment) => segment.$1 == widget.value) + by;
    if (index >= 0 && index < widget.segments.length) _choose(widget.segments[index].$1);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final radius = context.radiusV3.smBorder;

    return Semantics(
      container: true,
      label: widget.label,
      child: FocusableActionDetector(
        enabled: _isAvailable,
        mouseCursor: SystemMouseCursors.basic,
        onShowFocusHighlight: (isFocused) => setState(() => _isFocused = isFocused),
        shortcuts: const {
          SingleActivator(LogicalKeyboardKey.arrowLeft): _MoveChoiceIntent(-1),
          SingleActivator(LogicalKeyboardKey.arrowRight): _MoveChoiceIntent(1),
        },
        actions: {_MoveChoiceIntent: CallbackAction<_MoveChoiceIntent>(onInvoke: (intent) => _move(intent.by))},
        child: Opacity(
          key: SegmentedControl.dimKey,
          opacity: _isAvailable ? 1 : 0.4,
          child: DecoratedBox(
            key: SegmentedControl.focusRingKey,
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: _isFocused && _isAvailable
                  ? Border.all(color: colors.accentFlare.useOpacity(0.7), width: 2)
                  : null,
            ),
            child: Container(
              height: SegmentedControl.height,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: colors.bgVoid,
                borderRadius: radius,
                border: Border.all(color: colors.borderHairline),
              ),
              child: Row(
                children: [
                  for (final (value, name) in widget.segments)
                    Expanded(
                      key: ValueKey('segment-$name'),
                      child: _Segment(
                        name: name,
                        isChosen: value == widget.value,
                        onPressed: _isAvailable ? () => _choose(value) : null,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Moves the choice [by] segments: -1 to the one before, 1 to the one after.
class _MoveChoiceIntent extends Intent {
  const _MoveChoiceIntent(this.by);

  final int by;
}

class _Segment extends StatelessWidget {
  const _Segment({required this.name, required this.isChosen, required this.onPressed});

  final String name;
  final bool isChosen;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    return Semantics(
      label: name,
      inMutuallyExclusiveGroup: true,
      selected: isChosen,
      enabled: onPressed != null,
      onTap: onPressed,
      excludeSemantics: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onPressed,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isChosen ? colors.textContent.useOpacity(0.12) : null,
            borderRadius: BorderRadius.circular(context.radiusV3.sm - 2),
          ),
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.themeTextV3.bodyEmphasis.copyWith(
              height: 1,
              color: isChosen ? colors.textContent : colors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}
