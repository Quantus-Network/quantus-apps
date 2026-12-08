import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// The Send form's column: [head], then a [list] where there is one, then
/// [tail], all as wide as the column.
///
/// The list is as tall as it would be on its own where the room the form is
/// given, [height], holds it all. Where it does not, the list gives way to
/// the rest, down to the height of [floor]; where even that does not fit,
/// the column is taller than [height], for the scroll view around it to
/// scroll. [floor] is laid out for its size only: never drawn, pressed or
/// heard, and offstage to anything that looks for what is shown.
class SendFormColumn extends MultiChildRenderObjectWidget {
  SendFormColumn({
    super.key,
    required this.height,
    required Widget head,
    required Widget tail,
    Widget? list,
    Widget? floor,
  }) : assert((list == null) == (floor == null), 'A list needs a floor, and a floor a list.'),
       super(children: [head, tail, ?list, ?floor]);

  final double height;

  /// Whether the last child is a floor.
  bool get _hasFloor => children.length == 4;

  @override
  MultiChildRenderObjectElement createElement() => _SendFormColumnElement(this);

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSendFormColumn(height);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) =>
      (renderObject as _RenderSendFormColumn).height = height;
}

class _SendFormColumnElement extends MultiChildRenderObjectElement {
  _SendFormColumnElement(SendFormColumn super.widget);

  @override
  void debugVisitOnstageChildren(ElementVisitor visitor) {
    final shown = children.toList();
    if ((widget as SendFormColumn)._hasFloor) shown.removeLast();
    shown.forEach(visitor);
  }
}

class _SendFormParentData extends ContainerBoxParentData<RenderBox> {}

class _RenderSendFormColumn extends RenderBox
    with
        ContainerRenderObjectMixin<RenderBox, _SendFormParentData>,
        RenderBoxContainerDefaultsMixin<RenderBox, _SendFormParentData> {
  _RenderSendFormColumn(this._height);

  double _height;

  set height(double value) {
    if (value == _height) return;
    _height = value;
    markNeedsLayout();
  }

  RenderBox get _head => firstChild ?? (throw StateError('The form has no head.'));

  RenderBox get _tail => childAfter(_head) ?? (throw StateError('The form has no tail.'));

  RenderBox? get _list => childAfter(_tail);

  RenderBox? get _floor => switch (_list) {
    final list? => childAfter(list),
    null => null,
  };

  /// What is drawn, pressed and heard: all but the floor.
  Iterable<RenderBox> get _shown sync* {
    yield _head;
    if (_list case final list?) yield list;
    yield _tail;
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _SendFormParentData) child.parentData = _SendFormParentData();
  }

  @override
  void performLayout() {
    final width = BoxConstraints.tightFor(width: constraints.maxWidth);
    final head = _head..layout(width, parentUsesSize: true);
    final tail = _tail..layout(width, parentUsesSize: true);
    var listHeight = 0.0;
    final list = _list;
    final floor = _floor;
    if (list != null && floor != null) {
      floor.layout(width, parentUsesSize: true);
      list.layout(width, parentUsesSize: true);
      final room = _height - head.size.height - tail.size.height;
      listHeight = math.min(list.size.height, math.max(room, floor.size.height));
      list.layout(width.copyWith(minHeight: listHeight, maxHeight: listHeight), parentUsesSize: true);
      (list.parentData! as _SendFormParentData).offset = Offset(0, head.size.height);
      (floor.parentData! as _SendFormParentData).offset = Offset.zero;
    }
    (head.parentData! as _SendFormParentData).offset = Offset.zero;
    (tail.parentData! as _SendFormParentData).offset = Offset(0, head.size.height + listHeight);
    size = constraints.constrain(Size(constraints.maxWidth, head.size.height + listHeight + tail.size.height));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    for (final child in _shown) {
      context.paintChild(child, (child.parentData! as _SendFormParentData).offset + offset);
    }
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final child in _shown.toList().reversed) {
      final hit = result.addWithPaintOffset(
        offset: (child.parentData! as _SendFormParentData).offset,
        position: position,
        hitTest: (result, transformed) => child.hitTest(result, position: transformed),
      );
      if (hit) return true;
    }
    return false;
  }

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) => _shown.forEach(visitor);

  @override
  double computeMinIntrinsicWidth(double height) => 0;

  @override
  double computeMaxIntrinsicWidth(double height) => 0;

  @override
  double computeMinIntrinsicHeight(double width) =>
      throw UnsupportedError('The Send form\'s column is laid out in a scroll view, never asked its height.');

  @override
  double computeMaxIntrinsicHeight(double width) => computeMinIntrinsicHeight(width);
}
