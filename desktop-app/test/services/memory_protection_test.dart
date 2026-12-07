import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quantus_desktop_wallet/services/memory_protection.dart';

void main() {
  test('on Linux the app asks the system to make it undumpable: prctl(PR_SET_DUMPABLE = 4, 0)', () {
    final calls = <List<int>>[];

    blockMemoryReads(
      TargetPlatform.linux,
      prctl: (option, arg2) {
        calls.add([option, arg2]);
        return 0;
      },
    );

    expect(calls, [
      [4, 0],
    ]);
  });

  test('a refusal stops the start, with what the system answered', () {
    expect(
      () => blockMemoryReads(TargetPlatform.linux, prctl: (_, _) => -1),
      throwsA(isA<StateError>().having((e) => e.message, 'message', contains('-1'))),
    );
  });

  test('macOS and Windows are not asked', () {
    for (final platform in [TargetPlatform.macOS, TargetPlatform.windows]) {
      blockMemoryReads(platform, prctl: (_, _) => fail('prctl was called on ${platform.name}'));
    }
  });
}
