import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:desktop_qr_camera/desktop_qr_camera.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
// ignore: implementation_imports
import 'package:mobile_scanner/src/method_channel/mobile_scanner_method_channel.dart';
import 'package:quantus_desktop_wallet/services/qr_frame_decoder.dart';
import 'package:quantus_desktop_wallet/services/qr_scan_source.dart';

QrCameraFrame _frame(int marker) => QrCameraFrame(width: 2, height: 1, luma: Uint8List.fromList([marker, marker]));

class _FakeCamera implements QrCamera {
  final frames = <QrCameraFrame?>[];
  Object? startError;
  Object? readError;
  int starts = 0;
  int stops = 0;
  int reads = 0;

  @override
  Future<int> start() async {
    starts++;
    if (startError case final error?) throw error;
    return 7;
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Future<QrCameraFrame?> readFrame() async {
    reads++;
    if (readError case final error?) throw error;
    return frames.isEmpty ? null : frames.removeAt(0);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDecoder implements QrFrameDecoder {
  _FakeDecoder(this.answer);

  final Future<String?> Function(Uint8List luma) answer;
  bool isClosed = false;

  @override
  Duration get limit => const Duration(seconds: 2);

  @override
  Future<String?> decode(Uint8List luma, int width, int height) => answer(luma);

  @override
  void close() => isClosed = true;
}

class _FakeScannerPlatform extends MobileScannerPlatform {
  final barcodes = StreamController<BarcodeCapture?>.broadcast(sync: true);
  Object? startError;
  Completer<void>? holdStart;
  int starts = 0;
  int stops = 0;

  @override
  Stream<BarcodeCapture?> get barcodesStream => barcodes.stream;

  @override
  Stream<TorchState> get torchStateStream => const Stream.empty();

  @override
  Stream<double> get zoomScaleStateStream => const Stream.empty();

  @override
  Widget buildCameraView() => const SizedBox.expand();

  @override
  Future<MobileScannerViewAttributes> start(StartOptions startOptions) async {
    starts++;
    await holdStart?.future;
    if (startError case final error?) throw error;
    return const MobileScannerViewAttributes(
      cameraDirection: CameraFacing.front,
      currentTorchMode: TorchState.unavailable,
      size: Size(1280, 720),
    );
  }

  @override
  Future<void> stop() async => stops++;

  @override
  Future<void> dispose() async {}
}

BarcodeCapture _capture(List<String?> values) =>
    BarcodeCapture(barcodes: [for (final value in values) Barcode(rawValue: value)]);

void main() {
  group('FrameQrScanSource', () {
    late _FakeCamera camera;
    late List<_FakeDecoder> decoders;

    FrameQrScanSource source(Future<String?> Function(Uint8List luma) answer) {
      decoders = [];
      return FrameQrScanSource(
        camera: camera,
        newDecoder: () {
          final decoder = _FakeDecoder(answer);
          decoders.add(decoder);
          return decoder;
        },
        interval: Duration.zero,
      );
    }

    setUp(() => camera = _FakeCamera());

    test('passes on each code it reads', () async {
      camera.frames.addAll([_frame(1), _frame(2)]);
      final scan = source((luma) async => 'code ${luma.first}');
      final reads = <String>[];
      scan.reads.listen(reads.add);

      await scan.start();
      await pumpEventQueue();
      await scan.stop();

      expect(reads, ['code 1', 'code 2']);
    });

    test('a frame with no code passes on nothing', () async {
      camera.frames.add(_frame(1));
      final scan = source((_) async => null);
      final reads = <String>[];
      scan.reads.listen(reads.add);

      await scan.start();
      await pumpEventQueue();
      await scan.stop();

      expect(reads, isEmpty);
    });

    test('reads no new frame while one is being decoded', () async {
      camera.frames.addAll([_frame(1), _frame(2)]);
      final decoding = Completer<String?>();
      final scan = source((_) => decoding.future);

      await scan.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(camera.reads, 1);

      decoding.complete(null);
      await pumpEventQueue();
      expect(camera.reads, greaterThan(1));
      await scan.stop();
    });

    test('a camera that fails mid-scan is reported and turned off', () async {
      final scan = source((_) async => null);
      final errors = <Object>[];
      scan.reads.listen(null, onError: errors.add);

      await scan.start();
      camera.readError = const QrCameraException(QrCameraFailure.stopped);
      await pumpEventQueue();

      expect(errors.single, isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.stopped));
      expect(camera.stops, 1);
    });

    test('a decoder that breaks is reported as a failed camera and turns it off', () async {
      camera.frames.add(_frame(1));
      final scan = source((_) async => throw const QrDecodeFailure('broken'));
      final errors = <Object>[];
      scan.reads.listen(null, onError: errors.add);

      await scan.start();
      await pumpEventQueue();

      expect(errors.single, isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.failed));
      expect(camera.stops, 1);
    });

    test('a code decoded after stop is not passed on', () async {
      camera.frames.add(_frame(1));
      final decoding = Completer<String?>();
      final scan = source((_) => decoding.future);
      final reads = <String>[];
      scan.reads.listen(reads.add);

      await scan.start();
      await pumpEventQueue();
      await scan.stop();
      decoding.complete('late');
      await pumpEventQueue();

      expect(reads, isEmpty);
      expect(decoders.single.isClosed, isTrue);
    });

    test('a failed start is thrown, and no frames are read', () async {
      camera.startError = const QrCameraException(QrCameraFailure.busy);
      final scan = source((_) async => null);

      await expectLater(
        scan.start(),
        throwsA(isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.busy)),
      );
      await pumpEventQueue();

      expect(camera.reads, 0);
      expect(decoders.single.isClosed, isTrue);
    });

    test('starting again uses a new decoder', () async {
      final scan = source((_) async => null);

      await scan.start();
      await scan.stop();
      await scan.start();
      await scan.stop();

      expect(decoders, hasLength(2));
      expect(decoders.every((decoder) => decoder.isClosed), isTrue);
    });
  });

  group('MacQrScanSource', () {
    late _FakeScannerPlatform platform;
    late MobileScannerPlatform original;

    setUp(() {
      original = MobileScannerPlatform.instance;
      platform = _FakeScannerPlatform();
      MobileScannerPlatform.instance = platform;
    });

    tearDown(() => MobileScannerPlatform.instance = original);

    Future<MacQrScanSource> mounted(WidgetTester tester) async {
      final scan = MacQrScanSource();
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: scan.buildPreview()));
      await tester.pump();
      return scan;
    }

    Future<void> unmount(WidgetTester tester, MacQrScanSource scan) async {
      await scan.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    for (final (code, failure) in [
      (MobileScannerErrorCode.permissionDenied, QrCameraFailure.permissionDenied),
      (MobileScannerErrorCode.unsupported, QrCameraFailure.noCamera),
      (MobileScannerErrorCode.genericError, QrCameraFailure.failed),
    ]) {
      testWidgets('a start refused with ${code.name} throws ${failure.name}', (tester) async {
        final scan = await mounted(tester);
        platform.startError = MobileScannerException(errorCode: code);

        await expectLater(scan.start(), throwsA(isA<QrCameraException>().having((e) => e.failure, 'failure', failure)));

        await unmount(tester, scan);
      });
    }

    testWidgets('stop during a start turns the camera off once it is on', (tester) async {
      final scan = await mounted(tester);
      platform.holdStart = Completer<void>();

      final starting = scan.start();
      await tester.pump();
      final stopping = scan.stop();
      await tester.pump();
      expect(platform.stops, 0);

      platform.holdStart!.complete();
      await starting;
      await stopping;

      expect(platform.stops, 1);
      await unmount(tester, scan);
    });

    testWidgets('a stop asked for before its start has begun keeps the camera off', (tester) async {
      final scan = await mounted(tester);

      final starting = scan.start();
      final stopping = scan.stop();
      await starting;
      await stopping;

      expect(platform.starts, 0);
      await unmount(tester, scan);
    });

    testWidgets('passes on a single code, and ignores a capture with none or several', (tester) async {
      final scan = await mounted(tester);
      final reads = <String>[];
      final subscription = scan.reads.listen(reads.add);
      await scan.start();

      platform.barcodes.add(_capture(['one']));
      platform.barcodes.add(_capture([null]));
      platform.barcodes.add(_capture(['two', 'three']));
      platform.barcodes.add(_capture(const []));
      await tester.pump();

      expect(reads, ['one']);
      // Not awaited: its future belongs to the root zone, and resuming there
      // leaves the test's fake clock with nothing to run what follows.
      unawaited(subscription.cancel());
      await unmount(tester, scan);
    });

    testWidgets('a scanning error is reported as a failed camera and turns it off', (tester) async {
      final scan = await mounted(tester);
      final errors = <Object>[];
      final subscription = scan.reads.listen(null, onError: errors.add);
      await scan.start();

      platform.barcodes.addError(const MobileScannerBarcodeException('broken'));
      await tester.pump();

      expect(errors.single, isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.failed));
      expect(platform.stops, 1);
      unawaited(subscription.cancel());
      await unmount(tester, scan);
    });

    testWidgets('a camera that stops while scanning is reported as stopped and turned off', (tester) async {
      final scan = await mounted(tester);
      final errors = <Object>[];
      final subscription = scan.reads.listen(null, onError: errors.add);
      await scan.start();

      platform.barcodes.addError(
        PlatformException(code: 'MOBILE_SCANNER_CAMERA_STOPPED', message: 'The camera was disconnected.'),
      );
      await tester.pump();

      expect(
        errors.single,
        isA<QrCameraException>()
            .having((e) => e.failure, 'failure', QrCameraFailure.stopped)
            .having((e) => e.detail, 'detail', 'The camera was disconnected.'),
      );
      expect(platform.stops, 1);
      unawaited(subscription.cancel());
      await unmount(tester, scan);
    });

    testWidgets('any other platform error while scanning is reported as a failed camera', (tester) async {
      final scan = await mounted(tester);
      final errors = <Object>[];
      final subscription = scan.reads.listen(null, onError: errors.add);
      await scan.start();

      platform.barcodes.addError(PlatformException(code: 'MOBILE_SCANNER_CAMERA_ERROR', message: 'broken'));
      await tester.pump();

      expect(errors.single, isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.failed));
      expect(platform.stops, 1);
      unawaited(subscription.cancel());
      await unmount(tester, scan);
    });
  });

  group('MacQrScanSource over the real method channel', () {
    const methods = MethodChannel('dev.steenbakker.mobile_scanner/scanner/method');
    const events = EventChannel('dev.steenbakker.mobile_scanner/scanner/event');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final onMac = TargetPlatformVariant.only(TargetPlatform.macOS);

    late _NativeScanner native;
    late MobileScannerPlatform original;

    setUp(() {
      original = MobileScannerPlatform.instance;
      MobileScannerPlatform.instance = MethodChannelMobileScanner();
      native = _NativeScanner(
        commitsFailedConfiguration: _failedConfigurationPaths(
          _resolvedScannerSwift(),
        ).every((path) => path.contains('commitConfiguration()')),
      );
      messenger.setMockMethodCallHandler(methods, native.handle);
      messenger.setMockStreamHandler(events, MockStreamHandler.inline(onListen: (_, _) {}));
    });

    tearDown(() {
      messenger.setMockMethodCallHandler(methods, null);
      messenger.setMockStreamHandler(events, null);
      MobileScannerPlatform.instance = original;
    });

    Future<MacQrScanSource> mounted(WidgetTester tester, {bool readsEveryFrame = false}) async {
      final scan = MacQrScanSource(readsEveryFrame: readsEveryFrame);
      await tester.pumpWidget(Directionality(textDirection: TextDirection.ltr, child: scan.buildPreview()));
      await tester.pump();
      return scan;
    }

    Future<void> unmount(WidgetTester tester, MacQrScanSource scan) async {
      await scan.dispose();
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    }

    test('the Swift this app builds commits its configuration on both failed inputs', () {
      final paths = _failedConfigurationPaths(_resolvedScannerSwift());

      expect(paths, hasLength(2));
      expect(paths, everyElement(contains('commitConfiguration()')));
    });

    test('the Swift this app builds reports a camera that stops while running', () {
      final swift = _resolvedScannerSwift();
      final observing = _swiftFunction(swift, 'observeCameraStopping');

      expect(_swiftFunction(swift, 'start'), contains('observeCameraStopping('));
      expect(observing, contains('AVCaptureDevice.wasDisconnectedNotification'));
      expect(observing, contains('AVCaptureSession.runtimeErrorNotification'));
      expect(_swiftFunction(swift, 'reportCameraStopped'), contains('MobileScannerErrorCodes.CAMERA_STOPPED'));
      expect(_swiftFunction(swift, 'releaseCamera'), contains('stopObservingCameraStopping()'));
      expect(_swiftFunction(swift, 'stopObservingCameraStopping'), contains('removeObserver'));
    });

    testWidgets('a camera that stops while scanning is released as stopped, and a retry works', (tester) async {
      native.hasCamera = true;
      final scan = await mounted(tester);
      final errors = <Object>[];
      final subscription = scan.reads.listen(null, onError: errors.add);
      await scan.start();

      await messenger.handlePlatformMessage(
        events.name,
        events.codec.encodeErrorEnvelope(
          code: 'MOBILE_SCANNER_CAMERA_STOPPED',
          message: 'The camera was disconnected.',
        ),
        null,
      );
      await tester.pump();
      await tester.pump();

      expect(errors.single, isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.stopped));
      expect(native.holdsAnything, isFalse);

      await scan.start();
      expect(native.isRunning, isTrue);
      unawaited(subscription.cancel());
      await unmount(tester, scan);
    }, variant: onMac);

    testWidgets('a start with no camera releases the native session, and a retry works', (tester) async {
      final scan = await mounted(tester);

      await expectLater(
        scan.start(),
        throwsA(isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.noCamera)),
      );
      expect(native.holdsAnything, isFalse);

      native.hasCamera = true;
      await scan.start();

      expect(native.isRunning, isTrue);
      await unmount(tester, scan);
      expect(native.holdsAnything, isFalse);
    }, variant: onMac);

    testWidgets('a camera whose input fails is released, and a retry works', (tester) async {
      native
        ..hasCamera = true
        ..inputFails = true;
      final scan = await mounted(tester);

      await expectLater(
        scan.start(),
        throwsA(isA<QrCameraException>().having((e) => e.failure, 'failure', QrCameraFailure.failed)),
      );
      expect(native.holdsAnything, isFalse);

      native.inputFails = false;
      await scan.start();

      expect(native.isRunning, isTrue);
      await unmount(tester, scan);
    }, variant: onMac);

    testWidgets('after a failed start, a code is passed on once per frame', (tester) async {
      final scan = await mounted(tester);
      final reads = <String>[];
      final subscription = scan.reads.listen(reads.add);
      await expectLater(scan.start(), throwsA(isA<QrCameraException>()));
      native.hasCamera = true;
      await scan.start();

      await messenger.handlePlatformMessage(
        events.name,
        events.codec.encodeSuccessEnvelope({
          'name': 'barcode',
          'data': [
            {'rawValue': 'code'},
          ],
        }),
        null,
      );
      await tester.pump();

      expect(reads, ['code']);
      unawaited(subscription.cancel());
      await unmount(tester, scan);
    }, variant: onMac);

    testWidgets('reads a frame every 200 ms unless asked to read every frame', (tester) async {
      native.hasCamera = true;
      final scan = await mounted(tester);

      await scan.start();

      expect(native.startArguments?['speed'], DetectionSpeed.normal.rawValue);
      expect(native.startArguments?['timeout'], 200);
      await unmount(tester, scan);
    }, variant: onMac);

    testWidgets('reads every frame when asked to, for an animated code', (tester) async {
      native.hasCamera = true;
      final scan = await mounted(tester, readsEveryFrame: true);

      await scan.start();

      expect(native.startArguments?['speed'], DetectionSpeed.unrestricted.rawValue);
      await unmount(tester, scan);
    }, variant: onMac);
  });
}

/// The Swift of the `mobile_scanner` this app resolves and builds.
String _resolvedScannerSwift() {
  final configFile = File('.dart_tool/package_config.json').absolute;
  final config = jsonDecode(configFile.readAsStringSync()) as Map<String, dynamic>;
  final package = (config['packages'] as List).cast<Map<String, dynamic>>().singleWhere(
    (package) => package['name'] == 'mobile_scanner',
  );
  final root = Directory.fromUri(configFile.uri.resolve(package['rootUri'] as String)).path;
  return File('$root/darwin/mobile_scanner/Sources/mobile_scanner/MobileScannerPlugin.swift').readAsStringSync();
}

/// The body of the Swift function [name], up to the next function.
String _swiftFunction(String swift, String name) {
  final at = swift.indexOf(RegExp('func $name\\('));
  expect(at, isNot(-1), reason: 'no func $name in the Swift');
  final next = swift.indexOf(RegExp(r'\n\s*(public |private |fileprivate )?func '), at + 1);
  return swift.substring(at, next == -1 ? swift.length : next);
}

/// The code of each way native `start` gives up after beginning its session's
/// configuration, up to its `return`.
List<String> _failedConfigurationPaths(String swift) {
  final start = swift.substring(swift.indexOf('func start('));
  final begun = start.indexOf('beginConfiguration()');
  final running = start.indexOf('startRunning()');
  final parts = start.substring(begun, running).split(RegExp(r'\breturn\b'));
  return parts.sublist(0, parts.length - 1);
}

/// The plugin's Swift side. A failed start keeps what it allocated, and only
/// `stop` frees it. `stop` reads its force flag as a Bool while Dart sends a
/// map, so the flag never counts there. Whether a failed input leaves the
/// configuration open is read from the real Swift
/// ([commitsFailedConfiguration]): stopping an open one raises an Objective-C
/// exception, which in the real app ends the process.
class _NativeScanner {
  _NativeScanner({required this.commitsFailedConfiguration});

  final bool commitsFailedConfiguration;
  bool hasCamera = false;
  bool inputFails = false;
  bool hasDevice = false;
  bool hasSession = false;
  bool isConfiguring = false;
  int? texture;

  /// What the last `start` was asked for.
  Map<String, Object?>? startArguments;

  bool get _stopped => !hasDevice || !hasSession;
  bool get _paused => _stopped && texture != null;
  bool get isRunning => hasDevice && hasSession && texture != null;
  bool get holdsAnything => hasDevice || hasSession || texture != null;

  Future<Object?> handle(MethodCall call) async {
    switch (call.method) {
      case 'state':
        return 1;
      case 'start':
        startArguments = (call.arguments as Map).cast<String, Object?>();
        if (hasDevice || hasSession) throw PlatformException(code: 'MOBILE_SCANNER_ALREADY_STARTED_ERROR');
        texture ??= 7;
        hasSession = true;
        if (!hasCamera) throw PlatformException(code: 'MOBILE_SCANNER_NO_CAMERA_ERROR');
        hasDevice = true;
        isConfiguring = true;
        if (inputFails) {
          isConfiguring = !commitsFailedConfiguration;
          throw PlatformException(code: 'MOBILE_SCANNER_CAMERA_ERROR');
        }
        isConfiguring = false;
        return <String, Object?>{
          'textureId': texture,
          'size': {'width': 1280.0, 'height': 720.0},
          'currentTorchState': -1,
          'cameraDirection': 0,
        };
      case 'stop':
        if (!_paused && _stopped) return null;
        if (isConfiguring) throw PlatformException(code: 'NSGenericException');
        hasDevice = false;
        hasSession = false;
        texture = null;
        return null;
    }
    return null;
  }
}
