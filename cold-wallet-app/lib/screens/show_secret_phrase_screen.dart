import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/ui/cold_theme.dart';

/// Shows [phrase], released after OS user presence. Masks immediately when the
/// app goes inactive (before iOS App Switcher snapshots) and closes when hidden.
class ShowSecretPhraseScreen extends ConsumerStatefulWidget {
  final String phrase;

  const ShowSecretPhraseScreen({super.key, required this.phrase});

  @override
  ConsumerState<ShowSecretPhraseScreen> createState() => _ShowSecretPhraseScreenState();
}

class _ShowSecretPhraseScreenState extends ConsumerState<ShowSecretPhraseScreen> {
  bool _isRevealed = false;
  late final AppLifecycleListener _lifecycle;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onInactive: _hideOnInactive, onHide: _closeOnHide);
  }

  void _hideOnInactive() {
    if (mounted && _isRevealed) setState(() => _isRevealed = false);
  }

  void _closeOnHide() {
    if (mounted && (ModalRoute.of(context)?.isCurrent ?? false)) {
      Navigator.pop(context);
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colorsV3;
    final text = context.themeTextV3;
    final words = widget.phrase.trim().split(RegExp(r'\s+'));

    return ScaffoldBase(
      appBar: const V2AppBar(title: 'Secret phrase'),
      mainContent: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Anyone with this phrase controls your funds. Never share it and never enter it on a device that '
            'goes online.',
            style: text.body.copyWith(color: colors.textMuted),
          ),
          const SizedBox(height: 24),
          Expanded(
            child: SingleChildScrollView(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: colors.bgSurface,
                  borderRadius: context.radiusV3.mdBorder,
                  border: Border.all(color: colors.borderHairline),
                ),
                child: MnemonicRevealGrid(
                  words: words,
                  isRevealed: _isRevealed,
                  revealHint: 'Tap to reveal',
                  hideHint: 'Tap to hide',
                  onToggle: () => setState(() => _isRevealed = !_isRevealed),
                ),
              ),
            ),
          ),
        ],
      ),
      bottomContent: ScaffoldBaseBottomContent(
        child: QuantusButton.simple(label: 'Done', padding: coldButtonPadding, onTap: () => Navigator.pop(context)),
      ),
    );
  }
}
