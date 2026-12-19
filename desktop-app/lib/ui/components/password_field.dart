import 'package:material_ui/material_ui.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// A one-line field for a password: what is typed is hidden, and nothing is
/// suggested or corrected.
class PasswordField extends StatelessWidget {
  const PasswordField({
    super.key,
    required this.controller,
    this.focusNode,
    this.hint,
    this.enabled = true,
    this.textInputAction = TextInputAction.done,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final String? hint;
  final bool enabled;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onSubmitted;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.5,
      child: QuantusTextField(
        controller: controller,
        focusNode: focusNode,
        enabled: enabled,
        obscureText: true,
        enableSuggestions: false,
        autocorrect: false,
        hint: hint,
        textInputAction: textInputAction,
        onSubmitted: onSubmitted,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        textStyle: context.themeTextV3.body,
        fillColor: context.colorsV3.bgVoid,
        borderRadius: context.radiusV3.smBorder,
      ),
    );
  }
}
