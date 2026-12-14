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

  test('UrPayload enforces optional minQrBytes floor while preserving equality', () {
    final bytes = Uint8List.fromList([1, 2, 3]);
    final normal = UrPayload(bytes);
    final proof = UrPayload(Uint8List.fromList([1, 2, 3]), minQrBytes: 800);
    expect(normal.effectiveBytes(300), 300);
    expect(proof.effectiveBytes(300), 800);
    expect(proof.effectiveBytes(1000), 1000);
    expect(proof, equals(UrPayload(Uint8List.fromList([1, 2, 3]), minQrBytes: 800)));
    expect(proof, isNot(equals(normal)));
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
