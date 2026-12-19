import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:quantus_sdk/quantus_sdk.dart';

class SenotiAuthClient {
  final String senotiEndpointUrl;
  final http.Client _client;

  Map<String, String> getAuthHeaders() {
    return {'content-type': 'application/json'};
  }

  SenotiAuthClient(this.senotiEndpointUrl, {http.Client? client}) : _client = client ?? http.Client();

  /// [apnsEnvironment] is which of Apple's push services [deviceToken]
  /// belongs to (`development` or `production`): a Mac says it, a phone,
  /// reached through Firebase, never does.
  Future<void> registerDevice({
    required List<String> addresses,
    required String deviceToken,
    required String platform,
    String? apnsEnvironment,
  }) async {
    final r = await _client.post(
      Uri.parse('$senotiEndpointUrl/devices'),
      headers: getAuthHeaders(),
      body: jsonEncode({
        'addresses': addresses,
        'device_token': deviceToken,
        'platform': platform,
        'apns_environment': ?apnsEnvironment,
      }),
    );
    if (r.statusCode != 202) {
      throw Exception('register device failed: ${r.statusCode} ${r.body}');
    }
  }

  Future<void> unregisterDevice({required String deviceToken}) async {
    final r = await _client.delete(
      Uri.parse('$senotiEndpointUrl/devices'),
      headers: getAuthHeaders(),
      body: jsonEncode({'device_token': deviceToken}),
    );
    if (r.statusCode != 202) {
      throw Exception('unregister device failed: ${r.statusCode} ${r.body}');
    }
  }

  Future<void> insertNewAddress({required String newAddress, required String deviceToken}) async {
    final r = await _client.post(
      Uri.parse('$senotiEndpointUrl/devices/addresses'),
      headers: getAuthHeaders(),
      body: jsonEncode({'address': newAddress, 'device_token': deviceToken}),
    );
    if (r.statusCode != 202) {
      throw Exception('insert new address failed: ${r.statusCode} ${r.body}');
    }
  }

  /// Stops pushing what [address] receives to [deviceToken]. Taken even when
  /// the service holds no such address or device.
  Future<void> removeAddress({required String address, required String deviceToken}) async {
    final r = await _client.delete(
      Uri.parse('$senotiEndpointUrl/devices/addresses'),
      headers: getAuthHeaders(),
      body: jsonEncode({'address': address, 'device_token': deviceToken}),
    );
    if (r.statusCode != 202) {
      throw Exception('remove address failed: ${r.statusCode} ${r.body}');
    }
  }

  /// Asks the service to report to telemetry how the swap paying into
  /// [depositAddress] (with [depositMemo] where its chain needs one) ends.
  /// [swap] is what swap_started said of it, never an address or an exact
  /// amount; [clientUser] and [testMode] are those of the app's own signals,
  /// so the report joins them.
  Future<void> registerSwapOutcome({
    required String depositAddress,
    required String? depositMemo,
    required String app,
    required String clientUser,
    required bool testMode,
    required Map<String, String> swap,
  }) async {
    final r = await _client.post(
      Uri.parse('$senotiEndpointUrl/swap-outcomes'),
      headers: getAuthHeaders(),
      body: jsonEncode({
        'deposit_address': depositAddress,
        'deposit_memo': depositMemo,
        'app': app,
        'client_user': clientUser,
        'test_mode': testMode,
        ...swap,
      }),
    );
    if (r.statusCode != 202) {
      throw Exception('register swap outcome failed: ${r.statusCode} ${r.body}');
    }
  }

  /// Records a receipt of a swap support request initiated from a wallet, so
  /// Quantus support keeps a copy alongside the user's 1Click support ticket.
  Future<void> submitSwapSupportReport(Map<String, Object?> report) async {
    final r = await _client.post(
      Uri.parse('$senotiEndpointUrl/swap-support-reports'),
      headers: getAuthHeaders(),
      body: jsonEncode(report),
    );
    if (r.statusCode != 202) {
      throw Exception('submit swap support report failed: ${r.statusCode} ${r.body}');
    }
  }
}

class SenotiService {
  static final SenotiService _instance = SenotiService._internal();
  factory SenotiService() => _instance;
  SenotiService._internal();

  final SettingsService _settingsService = SettingsService();
  SenotiAuthClient get _client => SenotiAuthClient(AppConstants.senotiEndpoint);

  /// Wormhole addresses are meant to be unlinkable to the user's identity, so
  /// registering them with the notification service would deanonymize them.
  static List<String> notifiableAddresses(List<Account> accounts, List<MultisigAccount> multisigAccounts) => [
    ...accounts.where((a) => a.accountType != AccountType.encrypted).map((a) => a.accountId),
    ...multisigAccounts.map((a) => a.accountId),
  ];

  Future<void> registerDevice(String token, String platform) async {
    final allAddresses = notifiableAddresses(
      await _settingsService.getAccounts(),
      await _settingsService.getMultisigAccounts(),
    );

    if (allAddresses.isEmpty) return;

    await _client.registerDevice(addresses: allAddresses, deviceToken: token, platform: platform);
  }

  Future<void> unregisterDevice(String token, String platform) async {
    await _client.unregisterDevice(deviceToken: token);
  }

  Future<void> insertNewAddress({required String newAddress, required String deviceToken}) async {
    await _client.insertNewAddress(newAddress: newAddress, deviceToken: deviceToken);
  }

  Future<void> removeAddress({required String address, required String deviceToken}) async {
    await _client.removeAddress(address: address, deviceToken: deviceToken);
  }
}
