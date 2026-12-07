import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_desktop_wallet/services/windows_launcher.dart';
import 'package:url_launcher/url_launcher.dart';

/// Opens [url] outside the app, in the system's browser.
typedef OpenExternalUrl = Future<void> Function(Uri url);

/// On Windows the runner opens it ([WindowsLauncher]), so that the browser
/// gets the usual rules, not the app's strict ones.
final openExternalUrlProvider = Provider<OpenExternalUrl>(
  (ref) => (url) async {
    final opened = defaultTargetPlatform == TargetPlatform.windows
        ? await const WindowsLauncher().openUrl(url)
        : await launchUrl(url, mode: LaunchMode.externalApplication);
    if (!opened) throw StateError('Nothing on this computer opened $url');
  },
);
