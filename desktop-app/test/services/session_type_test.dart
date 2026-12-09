import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/session_type.dart';

void main() {
  test('a Linux desktop session is X11 when XDG_SESSION_TYPE says x11', () {
    expect(isX11Session(TargetPlatform.linux, const {'XDG_SESSION_TYPE': 'x11'}), isTrue);
  });

  test('Wayland, a tty, or no session type is not X11', () {
    for (final environment in const [
      {'XDG_SESSION_TYPE': 'wayland'},
      {'XDG_SESSION_TYPE': 'tty'},
      <String, String>{},
    ]) {
      expect(isX11Session(TargetPlatform.linux, environment), isFalse, reason: '$environment');
    }
  });

  test('macOS and Windows are never X11 sessions', () {
    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      expect(isX11Session(platform, const {'XDG_SESSION_TYPE': 'x11'}), isFalse, reason: platform.name);
    }
  });
}
