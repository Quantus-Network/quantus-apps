import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

/// The app's client for Senoti, the service that pushes to devices and
/// reports how swaps end.
final senotiClientProvider = Provider<SenotiAuthClient>((ref) => SenotiAuthClient(AppConstants.senotiEndpoint));
