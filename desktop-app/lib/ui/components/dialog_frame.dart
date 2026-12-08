import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// The frame of a dialog centred over the window, as the Figma draws one: a
/// raised panel with the small radius, its [title] at the top, then
/// [children], then [buttons] at the bottom right, the default one last.
/// [leading], if given, sits apart at the bottom left, as a button that
/// removes something does.
class DialogFrame extends StatelessWidget {
  const DialogFrame({
    super.key,
    required this.title,
    required this.width,
    required this.children,
    required this.buttons,
    this.leading,
  });

  final String title;
  final double width;
  final List<Widget> children;
  final List<Widget> buttons;
  final Widget? leading;

  /// The room around the content, inside the border.
  static const double padding = 28;

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final leading = this.leading;

    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: width,
        // Less the border, which the container keeps inside it.
        padding: const EdgeInsets.all(padding - 1),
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
            Text(title, style: context.themeTextV3.titleScreen.copyWith(height: 1.4, color: colors.textContent)),
            const SizedBox(height: 16),
            ...children,
            const SizedBox(height: 20),
            _ButtonLine(
              children: [
                ?leading,
                Row(mainAxisSize: MainAxisSize.min, spacing: _gap, children: buttons),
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
