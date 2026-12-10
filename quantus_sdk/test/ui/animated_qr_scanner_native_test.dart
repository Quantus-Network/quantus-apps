@Tags(['native'])
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_sdk/quantus_sdk.dart';
import 'package:quantus_sdk/src/rust/frb_generated.dart';

/// Pins how the scanner collects the frames of a real animated UR code, read
/// through the debug scan, which feeds each frame down the camera's path.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await RustLib.init();
  });

  const labels = ScannerLabels(
    back: 'Back',
    torch: 'Torch',
    gallery: 'Gallery',
    cameraUnavailable: 'Camera unavailable',
    cameraPermissionDenied: 'Allow camera access',
    retry: 'Try again',
  );
  const simulate = 'DEBUG: Simulate scan';
  const busy = 'Reading…';

  final data = List<int>.generate(500, (i) => (i * 7) % 256);
  late List<String> frames;

  setUp(() {
    frames = encodeUrForQr(data: data, maxFragmentLength: 200);
    expect(frames, hasLength(3), reason: 'the tests read a payload of three frames');
  });

  Future<void> pumpScanner(
    WidgetTester tester, {
    required Future<void> Function(Uint8List payload) onComplete,
    required List<String> Function() feed,
    List<Object>? errors,
    VoidCallback? onFrame,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      Builder(
        builder: (context) => MaterialApp(
          theme: AppTheme.darkTheme(context),
          home: AnimatedQrScanner(
            onComplete: onComplete,
            onError: (error) => errors?.add(error),
            onFrame: onFrame,
            labels: labels,
            progressLabel: 'RECEIVING',
            busyLabel: busy,
            debugPartsBuilder: () async => feed(),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  /// Taps the debug scan and lets it feed [count] frames, 40 ms apart.
  Future<void> scan(WidgetTester tester, {required int count}) async {
    await tester.tap(find.text(simulate));
    await tester.pump();
    for (var i = 0; i < count; i++) {
      await tester.pump(const Duration(milliseconds: 40));
    }
    await tester.pump(const Duration(milliseconds: 40));
  }

  (int, int?) progress(WidgetTester tester) {
    final bar = tester.widget<ScanProgress>(find.byType(ScanProgress));
    return (bar.scanned, bar.total);
  }

  testWidgets('counts each new frame once: repeats and stray codes do not move the progress', (tester) async {
    await pumpScanner(tester, onComplete: (_) async {}, feed: () => [frames[1], frames[1], 'not a ur', frames[0]]);
    expect(progress(tester), (0, null));

    await scan(tester, count: 4);

    expect(progress(tester), (2, 3));
  });

  testWidgets('tells onFrame of each new frame, not of repeats or stray codes', (tester) async {
    var told = 0;
    await pumpScanner(
      tester,
      onComplete: (_) async {},
      onFrame: () => told++,
      feed: () => [frames[1], frames[1], 'not a ur', frames[0]],
    );

    await scan(tester, count: 4);

    expect(told, 2);
  });

  testWidgets('hands the payload to onComplete once the frames make it up, read out of order, busy meanwhile', (
    tester,
  ) async {
    final payloads = <Uint8List>[];
    final finish = Completer<void>();
    await pumpScanner(
      tester,
      onComplete: (payload) {
        payloads.add(payload);
        return finish.future;
      },
      feed: () => [frames[2], frames[0], frames[2], frames[1]],
    );

    await scan(tester, count: 4);

    expect(payloads.single, data);
    expect(find.text(busy), findsOneWidget);
    expect(find.text(simulate), findsNothing, reason: 'nothing more is read while the payload is handled');

    finish.complete();
    await tester.pump();
    expect(payloads, hasLength(1));
  });

  testWidgets('a failing onComplete is reported to onError, then the scan starts over from no frames', (tester) async {
    final errors = <Object>[];
    final payloads = <Uint8List>[];
    var fail = true;
    await pumpScanner(
      tester,
      errors: errors,
      onComplete: (payload) async {
        payloads.add(payload);
        if (fail) throw StateError('not a signing request');
      },
      feed: () => frames,
    );

    await scan(tester, count: 3);

    expect(errors.single, isA<StateError>());
    expect(progress(tester), (0, null));
    expect(find.text(busy), findsNothing);

    fail = false;
    await scan(tester, count: 3);

    expect(payloads, [data, data]);
    expect(errors, hasLength(1));
  });

  testWidgets('frames past the limit that never complete are reported as UrScanLimitException, then it starts over', (
    tester,
  ) async {
    // The first frame of a different two-frame payload each: none ever completes.
    final strays = [
      for (var i = 0; i <= maxUrScanParts; i++)
        encodeUrForQr(data: [i ~/ 256, i % 256, ...List<int>.generate(38, (j) => j)], maxFragmentLength: 25).first,
    ];
    expect(strays.toSet(), hasLength(maxUrScanParts + 1));
    final errors = <Object>[];
    var told = 0;
    await pumpScanner(
      tester,
      errors: errors,
      onFrame: () => told++,
      onComplete: (_) async => fail('a scan of strays never completes'),
      feed: () => strays,
    );

    await scan(tester, count: strays.length);

    expect(errors.single, isA<UrScanLimitException>());
    expect(told, maxUrScanParts);
    expect(progress(tester), (0, null));
  });
}
