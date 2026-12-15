import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Warns that a review leaves out part of what gets signed, because a value
/// in it is longer than this screen shows.
class NotAllShownBanner extends StatelessWidget {
  const NotAllShownBanner({super.key});

  @override
  Widget build(BuildContext context) => const QuantusBanner(
    tone: BannerTone.ember,
    label: 'Not everything is shown',
    message:
        'Part of this request is too long for this screen. Only sign if the hash under Advanced matches the one '
        'shown where the request was made.',
  );
}
