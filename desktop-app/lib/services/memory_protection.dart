import 'dart:ffi';

import 'package:flutter/foundation.dart';

/// `prctl(option, arg2)`, as the system's C library answers it.
typedef Prctl = int Function(int option, int arg2);

/// `PR_SET_DUMPABLE`, from `<linux/prctl.h>`.
const _setDumpable = 4;

typedef _PrctlNative = Int Function(Int option, VarArgs<(UnsignedLong,)>);
typedef _PrctlDart = int Function(int option, int arg2);

int _systemPrctl(int option, int arg2) =>
    DynamicLibrary.process().lookupFunction<_PrctlNative, _PrctlDart>('prctl')(option, arg2);

/// On Linux, makes the app undumpable, as ssh-agent does: no other program
/// the same user runs can attach to it or read its memory (ptrace,
/// `/proc/<pid>/mem`), so the wallet password and the recovery phrase it
/// opens stay out of their reach, and the system writes no core dump of it.
/// macOS and Windows guard the app in their own ways, so nothing is asked
/// there. A system that refuses stops the start.
void blockMemoryReads(TargetPlatform platform, {Prctl prctl = _systemPrctl}) {
  if (platform != TargetPlatform.linux) return;
  final result = prctl(_setDumpable, 0);
  if (result != 0) throw StateError('The system refused to make the app undumpable: prctl answered $result.');
}
