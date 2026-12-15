import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:quantus_cold_wallet/providers/connectivity_provider.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';
import 'package:quantus_cold_wallet/screens/zk_screen.dart';
import 'package:quantus_sdk/quantus_sdk.dart';

import 'fakes/account_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  CheckphraseText.resolveOverride = (_) async => 'phrase';

  test('UrPayload enforces payload-size and explicit minQrBytes floors while preserving equality', () {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final normal = UrPayload(bytes);
    final proof = UrPayload(Uint8List.fromList([1, 2, 3]), minQrBytes: 800);
    expect(normal.effectiveBytes(300), 300);
    expect(proof.effectiveBytes(300), 800);
    expect(proof.effectiveBytes(1000), 1000);
    expect(proof, equals(UrPayload(Uint8List.fromList([1, 2, 3]), minQrBytes: 800)));
    expect(proof, isNot(equals(normal)));

    // 200+200 viewing package (25,714 B) and 2,000-nullifier reply (64,140 B)
    // clamp above 50 B / 225 B so encodeUrForQr stays within 256 frames.
    final largeView = UrPayload(Uint8List(25714));
    expect(largeView.effectiveBytes(50), greaterThanOrEqualTo(101));
    expect(largeView.effectiveBytes(300), 300);

    final fullNullifiers = UrPayload(Uint8List(64140));
    expect(fullNullifiers.effectiveBytes(50), greaterThanOrEqualTo(251));
    expect(fullNullifiers.effectiveBytes(225), greaterThanOrEqualTo(251));
    expect(fullNullifiers.effectiveBytes(300), 300);
  });

  testWidgets('ZkExportScreen validates start index inline before unlocking', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountOverrides([one]),
          isOnlineProvider.overrideWith((ref) => false),
        ],
        child: coldApp(const ZkExportScreen()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '-5');
    await tester.tap(find.text('Share 20 receive + 20 change'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a valid non-negative starting index.'), findsOneWidget);
  });

  testWidgets('ZkExportScreen refuses export while online', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ...accountOverrides([one]),
          isOnlineProvider.overrideWith((ref) => true),
        ],
        child: coldApp(const ZkExportScreen()),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Disconnect from the network'), findsOneWidget);
    expect(find.text('Share 20 receive + 20 change'), findsNothing);
  });
}
