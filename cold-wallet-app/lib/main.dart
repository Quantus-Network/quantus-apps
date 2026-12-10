import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_cold_wallet/app.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Offline by design: the re-read only guards against being online by accident.
  ConnectivityService.instanceRetryInterval = const Duration(seconds: 10);
  await QuantusSdk.init();
  runApp(const ProviderScope(child: ColdWalletApp()));
}
