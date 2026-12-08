import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/ui/components/caps_text.dart';
import 'package:quantus_desktop_wallet/ui/components/checkphrase_info.dart';
import 'package:quantus_desktop_wallet/ui/components/desktop_address_checkphrase.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_desktop_wallet/ui/send/send_styles.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/providers/l10n_provider.dart';

/// A field's label in capitals, with the field's [actions] at the end of the
/// label's line.
class SendFieldLabel extends StatelessWidget {
  const SendFieldLabel({super.key, required this.label, this.actions = const []});

  final String label;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: ToolbarAction.height,
      child: Row(
        children: [
          Expanded(child: CapsText(label, style: context.sendCaps())),
          ToolbarActionRow(edge: ToolbarActionEdge.trailing, spacing: 0, children: actions),
        ],
      ),
    );
  }
}

/// A field of the Send form at desktop size: 36 high unless [fieldHeight]
/// says otherwise, dark inside. What is wrong with what it holds, if
/// anything, is said under it as [error]. One that is not [enabled] shows
/// what it holds at half strength, and neither the mouse nor the keyboard can
/// reach it.
class SendField extends StatelessWidget {
  const SendField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.hint,
    required this.style,
    this.enabled = true,
    this.error,
    this.suffix,
    this.keyboardType,
    this.inputFormatters,
    this.onChanged,
    this.onSubmitted,
    this.fieldHeight = height,
    this.inset = _padding,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final String hint;
  final TextStyle style;
  final bool enabled;
  final String? error;

  /// A unit shown at the field's end.
  final String? suffix;
  final TextInputType? keyboardType;
  final List<TextInputFormatter>? inputFormatters;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;

  /// How high the field is.
  final double fieldHeight;

  /// How far in from the field's edges its text and its unit stand.
  final double inset;

  static const double height = 36;
  static const double _suffixWidth = 44;
  static const double _padding = 12;

  /// How far in from the field's edge its text starts: the padding and the
  /// field's 1 pt border.
  static const double textInset = _padding + 1;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final suffix = this.suffix;

    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: QuantusTextField(
        controller: controller,
        focusNode: focusNode,
        enabled: enabled,
        hint: hint,
        error: error,
        enableSuggestions: false,
        autocorrect: false,
        keyboardType: keyboardType,
        inputFormatters: inputFormatters,
        textInputAction: TextInputAction.done,
        onChanged: onChanged,
        onSubmitted: onSubmitted,
        height: fieldHeight,
        padding: EdgeInsets.symmetric(horizontal: inset),
        textStyle: style,
        fillColor: colors.bgVoid,
        borderRadius: context.radiusV3.smBorder,
        trailingWidth: suffix == null ? null : _suffixWidth,
        trailing: suffix == null
            ? null
            // The field keeps 4 clear beyond it; with this the unit ends where
            // the text begins on the other side, [inset] in.
            : Container(
                width: _suffixWidth,
                alignment: Alignment.centerRight,
                padding: EdgeInsets.only(right: inset - 4),
                child: Text(suffix, style: context.sendMono(colors.textMuted)),
              ),
      ),
    );
  }
}

/// One address used before: the first letter of its checkphrase in a ringed
/// circle, then the whole address over its checkphrase, and the [name] of
/// the wallet's own account it is, if it is one, at the row's end. A press
/// picks it. It has a soft backing under the cursor, stronger while
/// pressed, and a ring when it has the keyboard's focus.
class SendRecentRow extends StatefulWidget {
  const SendRecentRow({
    super.key,
    required this.address,
    required this.onPressed,
    this.name,
    this.showsCheckphrase = true,
  });

  final String address;
  final VoidCallback onPressed;

  /// The name of the wallet's own account at [address].
  final String? name;

  static const initialKey = Key('send-recent-initial');

  /// How wide the circle of the checkphrase's first letter is.
  static const double initialSize = 24;

  /// Whether the address has a checkphrase to show under it: one on another
  /// chain has none.
  final bool showsCheckphrase;

  @override
  State<SendRecentRow> createState() => _SendRecentRowState();
}

class _SendRecentRowState extends State<SendRecentRow> {
  bool _isHovered = false;
  bool _isFocused = false;
  bool _isPressed = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final radius = context.radiusV3.smBorder;
    final backing = _isPressed
        ? 0.1
        : _isHovered
        ? 0.06
        : 0.0;

    return Semantics(
      button: true,
      label: widget.address,
      onTap: widget.onPressed,
      excludeSemantics: true,
      child: FocusableActionDetector(
        mouseCursor: SystemMouseCursors.basic,
        onShowHoverHighlight: (isHovered) => setState(() => _isHovered = isHovered),
        onShowFocusHighlight: (isFocused) => setState(() => _isFocused = isFocused),
        actions: {ActivateIntent: CallbackAction<ActivateIntent>(onInvoke: (_) => widget.onPressed())},
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _isPressed = true),
          onTapUp: (_) => setState(() => _isPressed = false),
          onTapCancel: () => setState(() => _isPressed = false),
          onTap: widget.onPressed,
          child: DecoratedBox(
            position: DecorationPosition.foreground,
            decoration: BoxDecoration(
              borderRadius: radius,
              border: _isFocused ? Border.all(color: colors.accentFlare.useOpacity(0.7), width: 2) : null,
            ),
            child: Container(
              alignment: Alignment.centerLeft,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(color: colors.textContent.useOpacity(backing), borderRadius: radius),
              child: widget.showsCheckphrase
                  ? LayoutBuilder(
                      builder: (context, constraints) => Row(
                        children: [
                          _initial(context),
                          const SizedBox(width: 12),
                          Expanded(child: DesktopAddressCheckphrase(address: widget.address)),
                          if (widget.name case final name?) ...[
                            const SizedBox(width: 12),
                            // A long name is cut short at a third of the
                            // row, so the address keeps room to be read.
                            ConstrainedBox(
                              constraints: BoxConstraints(maxWidth: constraints.maxWidth / 3),
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: context.sendBody(),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  : Text(widget.address, style: context.sendMono(colors.textWhite)),
            ),
          ),
        ),
      ),
    );
  }

  /// The checkphrase's first letter in a ringed circle.
  Widget _initial(BuildContext context) {
    final colors = context.colorsV3;
    return DecoratedBox(
      key: SendRecentRow.initialKey,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: colors.textMuted2.useOpacity(0.6)),
      ),
      child: SizedBox.square(
        dimension: SendRecentRow.initialSize,
        child: Center(
          child: CheckphraseText(
            widget.address,
            transform: (phrase) => phrase.isEmpty ? '' : phrase[0].toUpperCase(),
            style: context.themeTextV3.caption.copyWith(color: colors.textMuted, fontSize: 11),
          ),
        ),
      ),
    );
  }
}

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

/// A figure of the form under its [label] in capitals: the [figure], then
/// what it is worth, from the line's start, or from its [end].
class SendFigure extends StatelessWidget {
  const SendFigure({super.key, required this.label, required this.figure, this.end = false, this.under});

  final String label;
  final List<Widget> figure;
  final bool end;

  /// A line under the figure, e.g. who pays it.
  final Widget? under;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: end ? CrossAxisAlignment.end : CrossAxisAlignment.start,
      children: [
        CapsText(label, style: context.sendCaps()),
        const SizedBox(height: 8),
        Row(mainAxisSize: MainAxisSize.min, children: figure),
        if (under case final under?) ...[const SizedBox(height: 6), under],
      ],
    );
  }
}

/// The label over the checkphrase of an address being paid, in capitals,
/// with the checkphrase explainer's info button after it once [phrase] is
/// known. The line is as tall as that button whether it shows or not, the
/// label in its middle, so the button's coming moves nothing; the gaps
/// around it are 8 less than around the bare label's line.
class SendCheckphraseLabel extends ConsumerWidget {
  const SendCheckphraseLabel({super.key, required this.label, required this.phrase});

  final String label;

  /// The phrase the explainer shows; null while it is not known.
  final String? phrase;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = ref.watch(l10nProvider);
    return SizedBox(
      height: ToolbarAction.height,
      child: Row(
        children: [
          CapsText(label, style: context.sendCaps()),
          if (phrase case final phrase?)
            CheckphraseInfoButton(
              phrase: phrase,
              body: l10n.desktopSendCheckphraseInfoBody,
              advice: l10n.desktopSendCheckphraseInfoAdvice,
            ),
        ],
      ),
    );
  }
}

/// The checkphrase of an address being paid, under its
/// [SendCheckphraseLabel], whose info button comes once the phrase is found.
class SendCheckphrase extends StatefulWidget {
  const SendCheckphrase({super.key, required this.address, required this.label, this.maxLines, this.overflow});

  final String address;
  final String label;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  State<SendCheckphrase> createState() => _SendCheckphraseState();
}

class _SendCheckphraseState extends State<SendCheckphrase> {
  /// The phrase found for the address shown; null until it is.
  String? _phrase;

  @override
  void didUpdateWidget(SendCheckphrase oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.address != widget.address) _phrase = null;
  }

  @override
  Widget build(BuildContext context) {
    final address = widget.address;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SendCheckphraseLabel(label: widget.label, phrase: _phrase),
        CheckphraseText(
          address,
          key: ValueKey(address),
          style: context.sendMono(context.colorsV3.semanticLilac),
          maxLines: widget.maxLines,
          overflow: widget.overflow,
          onResolved: (phrase) {
            // Not a phrase for an address no longer shown.
            if (mounted && address == widget.address) setState(() => _phrase = phrase);
          },
        ),
      ],
    );
  }
}

/// An address being paid, whole, then its [SendCheckphrase].
class SendRecipient extends StatelessWidget {
  const SendRecipient({super.key, required this.address, required this.checkphraseLabel});

  final String address;
  final String checkphraseLabel;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(address, style: context.sendMono(colors.textWhite)),
        const SizedBox(height: 8),
        SendCheckphrase(address: address, label: checkphraseLabel),
      ],
    );
  }
}
