import 'package:material_ui/material_ui.dart';

/// Fades the edges of the vertical scrolling list in [child] where there is
/// more of it out of sight: the bottom while there is more below, the top once
/// it is scrolled down. A list that fits has crisp edges. Every scrolling list
/// in the window fades this way, so a row cut at an edge reads as more to
/// scroll to.
class ScrollEdgeFade extends StatefulWidget {
  const ScrollEdgeFade({super.key, required this.child});

  final Widget child;

  @override
  State<ScrollEdgeFade> createState() => _ScrollEdgeFadeState();
}

class _ScrollEdgeFadeState extends State<ScrollEdgeFade> {
  var _top = false;
  var _bottom = false;

  bool _onMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.vertical) return false;
    final top = metrics.pixels > metrics.minScrollExtent;
    final bottom = metrics.pixels < metrics.maxScrollExtent;
    if (top != _top || bottom != _bottom) {
      setState(() {
        _top = top;
        _bottom = bottom;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    // Only the list's own notifications, not those of lists inside it.
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) => notification.depth == 0 && _onMetrics(notification.metrics),
      child: NotificationListener<ScrollUpdateNotification>(
        onNotification: (notification) => notification.depth == 0 && _onMetrics(notification.metrics),
        child: EdgeFade(top: _top, bottom: _bottom, child: widget.child),
      ),
    );
  }
}

/// Fades [child] out toward its [top] and [bottom] edges, over [extent]. The
/// mask stays in place with neither, so [child] keeps its state as edges
/// start and stop fading.
class EdgeFade extends StatelessWidget {
  const EdgeFade({super.key, required this.top, required this.bottom, required this.child});

  /// How far in from an edge the fade reaches.
  static const double extent = 24;

  final bool top;
  final bool bottom;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) {
        final reach = bounds.height == 0 ? 0.0 : (extent / bounds.height).clamp(0.0, 0.5);
        return LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            top ? Colors.transparent : Colors.black,
            Colors.black,
            Colors.black,
            bottom ? Colors.transparent : Colors.black,
          ],
          stops: [0, reach, 1 - reach, 1],
        ).createShader(bounds);
      },
      child: child,
    );
  }
}
