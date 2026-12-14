import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_cold_wallet/components/near_signer_answer_panel.dart';
import 'package:quantus_cold_wallet/components/signing_refusal_view.dart';
import 'package:quantus_cold_wallet/components/ur_qr_panel.dart';
import 'package:quantus_cold_wallet/providers/settings_providers.dart';
import 'package:quantus_cold_wallet/providers/ur_qr_providers.dart';
import 'package:quantus_cold_wallet/screens/rejected_screen.dart';
import 'package:quantus_cold_wallet/services/near_signer/messages.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fakes/near_signer_fakes.dart';

final pauseButton = find.byWidgetPredicate((w) => w is Semantics && w.properties.label == 'Pause and tune');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const colors = AppColorsV3.dark();

  Future<void> pumpPanel(WidgetTester tester, List<String> frames) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [urQrFramesProvider.overrideWith((ref, payload) => frames)],
        child: Builder(
          builder: (context) => MaterialApp(
            theme: AppTheme.darkTheme(context),
            home: Scaffold(body: UrQrPanel(payload: UrPayload(Uint8List(5000)))),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('UrPayload', () {
    test('is equal by content, so two screens share one frame set', () {
      final a = UrPayload(Uint8List.fromList([1, 2, 3]));
      final b = UrPayload(Uint8List.fromList([1, 2, 3]));
      final c = UrPayload(Uint8List.fromList([1, 2, 4]));
      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(c));
    });
  });

  group('qrPausedProvider', () {
    test('starts running and toggles', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(qrPausedProvider), isFalse);
      container.read(qrPausedProvider.notifier).pause();
      expect(container.read(qrPausedProvider), isTrue);
      container.read(qrPausedProvider.notifier).resume();
      expect(container.read(qrPausedProvider), isFalse);
    });
  });

  testWidgets('UrQrPanel shows the frame summary and a pause control for animated payloads', (tester) async {
    await pumpPanel(tester, List<String>.generate(7, (i) => 'ur:bytes/${i + 1}-7/abcd'));

    expect(find.byType(AnimatedUrQr), findsOneWidget);
    expect(
      find.text('7 frames · ${ColdSettings.defaultQrFps} FPS · ${ColdSettings.defaultQrBytes} bytes'),
      findsOneWidget,
    );
    expect(pauseButton, findsOneWidget);
    expect(find.textContaining('keep both devices steady'), findsOneWidget);
  });

  testWidgets('UrQrPanel hides the pause control for a single frame', (tester) async {
    await pumpPanel(tester, const ['ur:bytes/abcd']);

    expect(find.textContaining('1 frame ·'), findsOneWidget);
    expect(pauseButton, findsNothing);
  });

  testWidgets('a NEAR Signer answer prints the size its frames carry, which stops below the largest setting', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'qr_bytes_per_frame': ColdSettings.maxQrBytes});
    addTearDown(() => SharedPreferences.setMockInitialValues({}));
    final answer = NearSignerResponse(sessionId: 7, status: NearSignerStatus.ok, result: Uint8List(3309));
    await tester.pumpWidget(
      ProviderScope(
        child: Builder(
          builder: (context) => MaterialApp(
            theme: AppTheme.darkTheme(context),
            home: Scaffold(body: NearSignerAnswerPanel(answer: answer)),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    // 3320 bytes at 1200 a frame are 3 fragments, each shown once and then as many mixed frames.
    expect(find.text('6 frames · ${ColdSettings.defaultQrFps} FPS · 1200 bytes'), findsOneWidget);
    final frames = tester.widget<AnimatedUrQr>(find.byType(AnimatedUrQr)).parts;
    expect(ReadAnswer.fromFrames(frames).result, answer.result);
  });

  testWidgets('SigningRefusalView shows the reason, the detail, that nothing was signed, and leads to Rejected', (
    tester,
  ) async {
    await tester.pumpWidget(
      Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.darkTheme(context),
          home: const SigningRefusalView(
            appBarTitle: 'Sign Something',
            title: 'Refused',
            message: 'Because.',
            detail: Text('the detail'),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Sign Something'), findsOneWidget);
    expect(tester.widget<Text>(find.text('Refused')).style?.color, colors.textContent);
    expect(find.text('Because.'), findsOneWidget);
    expect(find.text('the detail'), findsOneWidget);
    expect(find.text('Nothing was signed.'), findsOneWidget);

    await tester.tap(find.text('Reject'));
    await tester.pumpAndSettle();
    expect(find.byType(RejectedScreen), findsOneWidget);
    expect(find.byType(SigningRefusalView), findsNothing);
  });
}
