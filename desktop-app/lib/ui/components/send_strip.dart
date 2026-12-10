import 'package:material_ui/material_ui.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/send/send_styles.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// One button of the strip under the amount: its [label] in capitals across
/// its cell. It has a soft backing under the cursor, stronger while pressed,
/// and a ring when it has the keyboard's focus; with no [onPressed] it is
/// dimmed and does nothing.
class SendStripButton extends StatefulWidget {
  const SendStripButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback? onPressed;

  @override
  State<SendStripButton> createState() => _SendStripButtonState();
}

class _SendStripButtonState extends State<SendStripButton> {
  bool _isHovered = false;
  bool _isFocused = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final onPressed = widget.onPressed;
    final isAvailable = onPressed != null;
    final backing = !isAvailable
        ? 0.0
        : _isPressed
        ? 0.1
        : _isHovered
        ? 0.06
        : 0.0;

    return Semantics(
      button: true,
      enabled: isAvailable,
      label: widget.label,
      onTap: onPressed,
      excludeSemantics: true,
      child: FocusableActionDetector(
        enabled: isAvailable,
        mouseCursor: SystemMouseCursors.basic,
        onShowHoverHighlight: (isHovered) => setState(() => _isHovered = isHovered),
        onShowFocusHighlight: (isFocused) => setState(() => _isFocused = isFocused),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => onPressed?.call())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: isAvailable ? (_) => setState(() => _isPressed = true) : null,
          onTapUp: isAvailable ? (_) => setState(() => _isPressed = false) : null,
          onTapCancel: isAvailable ? () => setState(() => _isPressed = false) : null,
          onTap: onPressed,
          child: Opacity(
            opacity: isAvailable ? 1 : 0.4,
            child: DecoratedBox(
              position: DecorationPosition.foreground,
              decoration: BoxDecoration(
                border: _isFocused ? Border.all(color: colors.accentFlare.useOpacity(0.7), width: 2) : null,
              ),
              child: ColoredBox(
                color: colors.textContent.useOpacity(backing),
                child: Center(
                  child: CapsText(
                    widget.label,
                    style: context.sendCaps(color: _isHovered && isAvailable ? colors.textContent : colors.textMuted),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The [buttons] under the amount in one box with a hairline edge, in cells
/// of equal width ruled apart.
class SendStrip extends StatelessWidget {
  const SendStrip({super.key, required this.buttons});

  final List<SendStripButton> buttons;

  static const double height = 36;

  @override
  Widget build(BuildContext context) {
    final rule = context.colorsV3.borderHairline;
    final radius = context.radiusV3.smBorder;

    return Container(
      height: height,
      foregroundDecoration: BoxDecoration(
        borderRadius: radius,
        border: Border.all(color: rule),
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (index, button) in buttons.indexed) ...[
              if (index > 0) ColoredBox(color: rule, child: const SizedBox(width: 1)),
              Expanded(child: button),
            ],
          ],
        ),
      ),
    );
  }
}
