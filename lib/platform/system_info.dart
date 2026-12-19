// Información del sistema para decidir antes de tareas costosas: espacio libre,
// memoria, batería y temperatura. Android: canal nativo (MainActivity.kt).
// Windows: kernel32 mediante dart:ffi. Otros: valores desconocidos (null).

import 'dart:async';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

class SystemSnapshot {
  SystemSnapshot({this.freeBytes, this.totalRamMb, this.availRamMb, this.batteryPercent, this.charging, this.thermal, this.lowRam});
  final int? freeBytes;
  final int? totalRamMb;
  final int? availRamMb;
  final int? batteryPercent;
  final bool? charging;

  /// Android: 0 = normal ... 6 = apagado inminente (PowerManager.THERMAL_STATUS_*).
  final int? thermal;
  final bool? lowRam;

  bool get isHot => (thermal ?? 0) >= 3;
  bool get isLowBattery => (batteryPercent ?? 100) < 20 && !(charging ?? false);
}

final class _MemStatusEx extends Struct {
  @Uint32()
  external int dwLength;
  @Uint32()
  external int dwMemoryLoad;
  @Uint64()
  external int ullTotalPhys;
  @Uint64()
  external int ullAvailPhys;
  @Uint64()
  external int ullTotalPageFile;
  @Uint64()
  external int ullAvailPageFile;
  @Uint64()
  external int ullTotalVirtual;
  @Uint64()
  external int ullAvailVirtual;
  @Uint64()
  external int ullAvailExtendedVirtual;
}

class SystemInfo {
  SystemInfo(this.dataPath);
  final String dataPath;
  static const _channel = MethodChannel('minutas/system');
  SystemSnapshot _last = SystemSnapshot();
  Timer? _timer;

  SystemSnapshot get last => _last;

  /// Espacio libre en caché (sincrónico) para el grabador.
  int? get cachedFreeBytes => _last.freeBytes;

  void startMonitoring() {
    _timer ??= Timer.periodic(const Duration(seconds: 5), (_) => refresh());
    refresh();
  }

  void dispose() => _timer?.cancel();

  Future<SystemSnapshot> refresh() async {
    try {
      if (Platform.isAndroid) {
        final m = await _channel.invokeMapMethod<String, Object?>('snapshot', {'path': dataPath});
        _last = SystemSnapshot(
          freeBytes: m?['freeBytes'] as int?,
          totalRamMb: m?['totalRamMb'] as int?,
          availRamMb: m?['availRamMb'] as int?,
          batteryPercent: m?['battery'] as int?,
          charging: m?['charging'] as bool?,
          thermal: m?['thermal'] as int?,
          lowRam: m?['lowRam'] as bool?,
        );
      } else if (Platform.isWindows) {
        _last = SystemSnapshot(freeBytes: _winFreeBytes(dataPath), totalRamMb: _winMem().$1, availRamMb: _winMem().$2);
      } else if (Platform.isLinux) {
        final r = await Process.run('df', ['-B1', '--output=avail', dataPath]);
        final lines = (r.stdout as String).trim().split('\n');
        final mem = File('/proc/meminfo').readAsLinesSync();
        int kb(String k) => int.parse(mem.firstWhere((l) => l.startsWith(k)).split(RegExp(r'\s+'))[1]);
        _last = SystemSnapshot(freeBytes: int.tryParse(lines.last.trim()), totalRamMb: kb('MemTotal') ~/ 1024, availRamMb: kb('MemAvailable') ~/ 1024);
      }
    } on Object {
      // Si falla la consulta, se mantienen valores desconocidos.
    }
    return _last;
  }

  int? _winFreeBytes(String path) {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final fn = k32.lookupFunction<Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>), int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)>('GetDiskFreeSpaceExW');
    final p = path.toNativeUtf16();
    final a = calloc<Uint64>(), t = calloc<Uint64>(), f = calloc<Uint64>();
    try {
      return fn(p, a, t, f) != 0 ? a.value : null;
    } finally {
      calloc.free(p);
      calloc.free(a);
      calloc.free(t);
      calloc.free(f);
    }
  }

  (int?, int?) _winMem() {
    final k32 = DynamicLibrary.open('kernel32.dll');
    final fn = k32.lookupFunction<Int32 Function(Pointer<_MemStatusEx>), int Function(Pointer<_MemStatusEx>)>('GlobalMemoryStatusEx');
    final s = calloc<_MemStatusEx>();
    try {
      s.ref.dwLength = sizeOf<_MemStatusEx>();
      if (fn(s) == 0) return (null, null);
      return (s.ref.ullTotalPhys ~/ (1024 * 1024), s.ref.ullAvailPhys ~/ (1024 * 1024));
    } finally {
      calloc.free(s);
    }
  }
}
