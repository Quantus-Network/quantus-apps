import 'dart:math' as math;

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:quantus_desktop_wallet/ui/components/toolbar_action.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// The frame of a dialog centred over the window, as the Figma draws one: a
/// raised panel with the small radius, its [title] at the top, then
/// [children], then [buttons] at the bottom right, the default one last;
/// buttons too wide for one line stack at the right, in the same order.
/// [leading], if given, sits apart at the bottom left, as a button that
/// removes something does. With [onClose], a close cross named [closeLabel]
/// sits at the right of the title.
class DialogFrame extends StatelessWidget {
  const DialogFrame({
    super.key,
    required this.title,
    required this.width,
    required this.children,
    required this.buttons,
    this.leading,
    this.onClose,
    this.closeLabel,
  }) : assert((onClose == null) == (closeLabel == null), 'a close cross needs both onClose and closeLabel');

  final String title;
  final double width;
  final List<Widget> children;
  final List<Widget> buttons;
  final Widget? leading;
  final VoidCallback? onClose;
  final String? closeLabel;

  /// The room around the content, inside the border.
  static const double padding = 28;

  static const closeKey = Key('dialog-frame-close');

  /// How far the close cross's glyph sits in from its action's edge.
  static const double _closeInset = 6;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final leading = this.leading;
    final onClose = this.onClose;
    final title = Text(
      this.title,
      style: context.themeTextV3.titleScreen.copyWith(height: 1.4, color: colors.textContent),
    );

    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: width,
        // Less the border, which the container keeps inside it. With the
        // close cross, the title's line is as tall as the cross's action,
        // which puts the title where the Figma has it.
        padding: EdgeInsets.fromLTRB(
          padding - 1,
          onClose == null ? padding - 1 : padding - 5,
          padding - 1,
          padding - 1,
        ),
        decoration: BoxDecoration(
          color: colors.bgSurface,
          borderRadius: context.radiusV3.smBorder,
          border: Border.all(color: colors.borderEmphasis),
          boxShadow: [BoxShadow(color: colors.bgVoid.useOpacity(0.7), blurRadius: 48, offset: const Offset(0, 18))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (onClose == null)
              title
            else
              Row(
                children: [
                  Expanded(child: title),
                  // The glyph, not its action, lines up with the content's edge.
                  Transform.translate(
                    offset: const Offset(_closeInset, 0),
                    child: ToolbarAction.symbol(
                      key: closeKey,
                      symbol: CupertinoIcons.xmark,
                      label: closeLabel!,
                      iconOnly: true,
                      onPressed: onClose,
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 16),
            ...children,
            const SizedBox(height: 20),
            _ButtonLine(
              children: [
                ?leading,
                // One line when they fit; else one under the other, at the right.
                OverflowBar(
                  spacing: _gap,
                  overflowSpacing: _gap,
                  overflowAlignment: OverflowBarAlignment.end,
                  children: buttons,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The room between two buttons, and between the leading button and the line
/// under it.
const double _gap = 10;

/// The buttons' line: the last child, the [DialogFrame.buttons], at the right;
/// the leading button, if there is one, at the left. When both do not fit on
/// one line, the leading button keeps the left of the first line and the
/// buttons go on the line under it, still at the right.
class _ButtonLine extends MultiChildRenderObjectWidget {
  const _ButtonLine({required super.children}) : assert(children.length == 1 || children.length == 2);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderButtonLine();
}

class _ButtonLineParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderButtonLine extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _ButtonLineParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _ButtonLineParentData> {
  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ButtonLineParentData) child.parentData = _ButtonLineParentData();
  }

  RenderBox? get _leading => childCount == 2 ? firstChild : null;

  @override
  double computeMinIntrinsicWidth(double height) {
    final leading = _leading;
    final buttons = lastChild!.getMinIntrinsicWidth(height);
    return leading == null ? buttons : math.max(leading.getMinIntrinsicWidth(height), buttons);
  }

  @override
  double computeMaxIntrinsicWidth(double height) {
    final leading = _leading;
    final buttons = lastChild!.getMaxIntrinsicWidth(height);
    return leading == null ? buttons : leading.getMaxIntrinsicWidth(height) + _gap + buttons;
  }

  @override
  double computeMinIntrinsicHeight(double width) => _layout(BoxConstraints.tightFor(width: width), dry: true).height;

  @override
  double computeMaxIntrinsicHeight(double width) => computeMinIntrinsicHeight(width);

  @override
  Size computeDryLayout(BoxConstraints constraints) => _layout(constraints, dry: true);

  @override
  void performLayout() => size = _layout(constraints, dry: false);

  Size _layout(BoxConstraints constraints, {required bool dry}) {
    final loose = constraints.loosen();
    final leading = _leading;
    final buttons = lastChild!;
    Size measure(RenderBox child) {
      if (dry) return child.getDryLayout(loose);
      child.layout(loose, parentUsesSize: true);
      return child.size;
    }

    final buttonsSize = measure(buttons);
    final leadingSize = leading == null ? Size.zero : measure(leading);
    final oneLineWidth = leading == null ? buttonsSize.width : leadingSize.width + _gap + buttonsSize.width;
    // Unbounded, the line is as wide as its buttons side by side.
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : oneLineWidth;
    final oneLine = oneLineWidth <= width;
    final buttonsTop = oneLine ? 0.0 : leadingSize.height + _gap;
    if (!dry) {
      if (leading != null) (leading.parentData! as _ButtonLineParentData).offset = Offset.zero;
      (buttons.parentData! as _ButtonLineParentData).offset = Offset(width - buttonsSize.width, buttonsTop);
    }
    final height = oneLine ? math.max(leadingSize.height, buttonsSize.height) : buttonsTop + buttonsSize.height;
    return constraints.constrain(Size(width, height));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      defaultHitTestChildren(result, position: position);

  @override
  void paint(PaintingContext context, Offset offset) => defaultPaint(context, offset);
}
