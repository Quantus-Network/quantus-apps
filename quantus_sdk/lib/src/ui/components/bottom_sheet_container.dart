import 'dart:math' as math;
import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Shared v3 sheet shell: handle, title, content slot; presented via [BottomSheetContainer.show].
class BottomSheetContainer extends StatelessWidget {
  final String title;
  final Widget child;
  final double? height;
  final Widget? footer;
  final bool centerTitle;

  /// Action at the end of the title row, e.g. a close button.
  final Widget? trailing;

  const BottomSheetContainer({
    super.key,
    required this.title,
    required this.child,
    this.height,
    this.trailing,
    this.footer,
    this.centerTitle = false,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;

    return Container(
      width: double.infinity,
      height: height,
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 32),
      decoration: BoxDecoration(color: colors.bgSurface, borderRadius: context.radiusV3.lgBorder),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: height != null ? MainAxisSize.max : MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(color: colors.bgSurface2, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    textAlign: centerTitle ? TextAlign.center : TextAlign.start,
                    style: text.headingRow.copyWith(color: colors.textContent),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 16),
            if (height != null) Expanded(child: child) else Flexible(child: SingleChildScrollView(child: child)),
            ?footer,
            // Toasts raised from inside a sheet would otherwise render behind it.
            const ToastHost(),
          ],
        ),
      ),
    );
  }

  /// A [fullScreen] sheet reaches up to the status bar; give its container
  /// `height: double.infinity` to fill that.
  static Future<T?> show<T>(
    BuildContext context, {
    required WidgetBuilder builder,
    RouteSettings? routeSettings,
    bool fullScreen = false,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      routeSettings: routeSettings,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      isDismissible: true,
      constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width),
      builder: (ctx) {
        final height = MediaQuery.sizeOf(ctx).height;
        // The keyboard would cover the sheet: the sheet sits above it and
        // scrolls within what is left. The system inset below the keyboard
        // is no longer the sheet's to pad.
        final keyboard = MediaQuery.viewInsetsOf(ctx).bottom;
        final statusBar = MediaQueryData.fromView(View.of(ctx)).padding.top;
        final maxSheetHeight = fullScreen ? height - statusBar - keyboard : math.min(height * 0.85, height - keyboard);
        // Full-screen blur covers the modal barrier; tap above the sheet to pop.
        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 2, sigmaY: 2),
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(ctx).maybePop(),
                  child: const SizedBox.expand(),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Padding(
                  padding: EdgeInsets.only(bottom: keyboard),
                  child: MediaQuery.removePadding(
                    context: ctx,
                    removeBottom: keyboard > 0,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: maxSheetHeight),
                      child: builder(ctx),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
