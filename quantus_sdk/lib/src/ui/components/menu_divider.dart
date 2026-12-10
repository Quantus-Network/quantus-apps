import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// Thin hairline divider used between rows in account/menu lists.
class MenuDivider extends StatelessWidget {
  const MenuDivider({super.key});

  @override
  Widget build(BuildContext context) => Divider(color: context.colorsV3.borderHairline, height: 1);
}
