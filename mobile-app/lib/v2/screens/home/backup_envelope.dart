import 'package:flutter_svg/flutter_svg.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

class BackupEnvelope extends StatelessWidget {
  const BackupEnvelope({super.key, required this.width});

  final double width;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        boxShadow: [
          BoxShadow(
            color: context.colorsV3.bgVoid.useOpacity(0.55),
            offset: Offset(0, width * 0.025),
            blurRadius: width * 0.1,
            blurStyle: BlurStyle.outer,
          ),
        ],
      ),
      child: SvgPicture.asset('assets/v2/backup_envelope.svg', width: width),
    );
  }
}
