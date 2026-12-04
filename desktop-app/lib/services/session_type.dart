import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the app runs in an X11 desktop session on Linux, as the session
/// tells its programs in `XDG_SESSION_TYPE` ([environment]). Under X11 any
/// app on the screen can read what is typed into another, a password too.
bool isX11Session(TargetPlatform platform, Map<String, String> environment) =>
    platform == TargetPlatform.linux && environment['XDG_SESSION_TYPE'] == 'x11';

/// Whether this run is in an X11 session: the password fields then say that
/// other apps can read what is typed.
final isX11SessionProvider = Provider<bool>((ref) => isX11Session(defaultTargetPlatform, Platform.environment));
