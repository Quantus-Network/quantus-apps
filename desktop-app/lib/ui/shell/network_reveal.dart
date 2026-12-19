import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/models/shell_sheet.dart';
import 'package:quantus_desktop_wallet/providers/network_providers.dart';
import 'package:quantus_desktop_wallet/providers/shell_providers.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:wallet_core/services/telemetry.dart';

/// Brings out the network setting when [word] is typed in the window, in
/// capitals or not, anywhere but in a text field: Settings then shows its
/// Network row from now on, and opens unless another sheet is in the way.
///
/// The setting is for those who run a chain, so it is not offered on mainnet
/// until asked for this way. A key that is not the word's next letter starts
/// it over, and so does a letter pressed as a command (with ⌘, Ctrl or Alt).
class NetworkReveal extends ConsumerStatefulWidget {
  const NetworkReveal({super.key, required this.child});

  final Widget child;

  static const word = 'freedommoney';

  @override
  ConsumerState<NetworkReveal> createState() => _NetworkRevealState();
}

class _NetworkRevealState extends ConsumerState<NetworkReveal> {
  /// Held down while letters are typed, without being part of the word.
  static final _shiftKeys = {LogicalKeyboardKey.shiftLeft, LogicalKeyboardKey.shiftRight, LogicalKeyboardKey.capsLock};

  /// How many of the word's letters have been typed in a row.
  int _typed = 0;

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  /// Whether the keys go to a text field, where the word is only text.
  bool get _isTypingText =>
      FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<EditableText>() != null;

  /// Follows the word as it is typed. Never takes the key from the app.
  bool _onKey(KeyEvent event) {
    if (event is! KeyDownEvent || _shiftKeys.contains(event.logicalKey)) return false;
    final keyboard = HardwareKeyboard.instance;
    final isCommand = keyboard.isMetaPressed || keyboard.isControlPressed || keyboard.isAltPressed;
    final letter = event.logicalKey.keyLabel.toLowerCase();
    if (isCommand || _isTypingText) {
      _typed = 0;
    } else if (letter == NetworkReveal.word[_typed]) {
      _typed++;
    } else {
      _typed = letter == NetworkReveal.word[0] ? 1 : 0;
    }
    if (_typed == NetworkReveal.word.length) {
      _typed = 0;
      unawaited(_reveal());
    }
    return false;
  }

  Future<void> _reveal() async {
    try {
      if (!ref.read(networkSettingsProvider).isRevealed) await ref.read(networkSettingsProvider.notifier).reveal();
    } catch (e) {
      // Not shown for this run only, to be gone at the next: it is shown once
      // it is remembered.
      quantusPrint('Remembering that the network setting is shown failed: $e');
      if (mounted) ref.read(telemetryProvider).sendError('Revealing the network setting failed', error: e);
      return;
    }
    if (!mounted || ref.read(shellSheetProvider) != null) return;
    await ref.read(shellSheetProvider.notifier).open(ShellSheet.settings);
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
