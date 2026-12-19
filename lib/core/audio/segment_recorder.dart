// Escritura de la grabación en segmentos WAV independientes para limitar la
// pérdida ante cierres inesperados. Cada segmento se cierra con encabezado
// válido; el segmento en curso actualiza su encabezado periódicamente y, si la
// app se interrumpe, se repara al reiniciar (ver [recoverRecording]).
//
// Esta clase no depende de Flutter ni del micrófono: recibe bloques PCM16 mono.
// La captura real (paquete `record`) vive en lib/platform/.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'wav.dart';

enum RecorderState { idle, recording, paused, stopped }

class SegmentInfo {
  SegmentInfo({required this.index, required this.fileName, required this.offsetMs, this.durationMs = 0, this.closed = false});
  final int index;
  final String fileName;
  final int offsetMs;
  int durationMs;
  bool closed;
  Map<String, Object?> toJson() => {'index': index, 'fileName': fileName, 'offsetMs': offsetMs, 'durationMs': durationMs, 'closed': closed};
  static SegmentInfo fromJson(Map<String, Object?> j) =>
      SegmentInfo(index: j['index'] as int, fileName: j['fileName'] as String, offsetMs: j['offsetMs'] as int, durationMs: j['durationMs'] as int? ?? 0, closed: j['closed'] as bool? ?? false);
}

class RecordingManifest {
  RecordingManifest({required this.meetingId, required this.sampleRate, required this.startedAtMs, this.state = 'recording', List<SegmentInfo>? segments, List<Map<String, Object?>>? events})
      : segments = segments ?? [],
        events = events ?? [];
  final String meetingId;
  final int sampleRate;
  final int startedAtMs;
  String state; // recording | paused | finalized | recovered
  final List<SegmentInfo> segments;

  /// Eventos: pausas, reanudaciones, cambios de dispositivo, interrupciones, marcadores.
  final List<Map<String, Object?>> events;

  int get totalMs => segments.fold(0, (a, s) => a + s.durationMs);

  Map<String, Object?> toJson() => {
        'meetingId': meetingId,
        'sampleRate': sampleRate,
        'startedAtMs': startedAtMs,
        'state': state,
        'segments': segments.map((s) => s.toJson()).toList(),
        'events': events,
      };
  static RecordingManifest fromJson(Map<String, Object?> j) => RecordingManifest(
        meetingId: j['meetingId'] as String,
        sampleRate: j['sampleRate'] as int,
        startedAtMs: j['startedAtMs'] as int,
        state: j['state'] as String,
        segments: (j['segments'] as List).map((e) => SegmentInfo.fromJson((e as Map).cast())).toList(),
        events: (j['events'] as List? ?? const []).map((e) => (e as Map).cast<String, Object?>()).toList(),
      );
}

class SegmentRecorder {
  SegmentRecorder({
    required this.directory,
    required this.meetingId,
    this.sampleRate = 16000,
    this.segmentSeconds = 60,
    this.headerRefreshSeconds = 2,
    this.minFreeBytes = 50 * 1024 * 1024,
    this.freeBytes,
    this.clock,
  });

  final Directory directory;
  final String meetingId;
  final int sampleRate;
  final int segmentSeconds;
  final int headerRefreshSeconds;
  final int minFreeBytes;

  /// Espacio libre en bytes (lo provee la plataforma). Si es null no se controla.
  final int Function()? freeBytes;
  final int Function()? clock;

  RecorderState state = RecorderState.idle;
  late RecordingManifest manifest;
  RandomAccessFile? _raf;
  int _segBytes = 0;
  int _sinceHeader = 0;
  void Function(String reason)? onAutoStop;

  int _now() => clock?.call() ?? DateTime.now().millisecondsSinceEpoch;
  int get bytesPerSecond => sampleRate * 2;
  File get manifestFile => File(p.join(directory.path, 'recording.json'));

  /// Duración grabada (sin pausas) en ms.
  int get elapsedMs => manifest.segments.fold(0, (a, s) => a + s.durationMs);

  void start() {
    directory.createSync(recursive: true);
    manifest = RecordingManifest(meetingId: meetingId, sampleRate: sampleRate, startedAtMs: _now());
    _checkSpace();
    _openSegment();
    state = RecorderState.recording;
    manifest.events.add({'t': _now(), 'type': 'start'});
    _saveManifest();
  }

  void _openSegment() {
    final idx = manifest.segments.length;
    final name = 'seg_${idx.toString().padLeft(5, '0')}.wav';
    final seg = SegmentInfo(index: idx, fileName: name, offsetMs: elapsedMs);
    manifest.segments.add(seg);
    _raf = File(p.join(directory.path, name)).openSync(mode: FileMode.write);
    _raf!.writeFromSync(wavHeader(sampleRate: sampleRate, channels: 1, dataBytes: 0));
    _segBytes = 0;
    _sinceHeader = 0;
    _saveManifest();
  }

  void _closeSegment() {
    final raf = _raf;
    if (raf == null) return;
    _refreshHeader();
    raf.closeSync();
    _raf = null;
    final seg = manifest.segments.last;
    seg.closed = true;
    _saveManifest();
  }

  void _refreshHeader() {
    final raf = _raf!;
    final pos = raf.positionSync();
    raf.setPositionSync(0);
    raf.writeFromSync(wavHeader(sampleRate: sampleRate, channels: 1, dataBytes: _segBytes));
    raf.setPositionSync(pos);
    raf.flushSync();
    manifest.segments.last.durationMs = _segBytes * 1000 ~/ bytesPerSecond;
    _sinceHeader = 0;
  }

  /// Agrega audio PCM16 LE mono. Ignorado si está en pausa.
  void addPcm(Uint8List chunk) {
    if (state != RecorderState.recording) return;
    var data = chunk;
    while (data.isNotEmpty) {
      final room = segmentSeconds * bytesPerSecond - _segBytes;
      final take = data.length < room ? data.length : room;
      _raf!.writeFromSync(data, 0, take);
      _segBytes += take;
      _sinceHeader += take;
      data = Uint8List.sublistView(data, take);
      if (_segBytes >= segmentSeconds * bytesPerSecond) {
        _closeSegment();
        if (!_checkSpace()) return;
        _openSegment();
      } else if (_sinceHeader >= headerRefreshSeconds * bytesPerSecond) {
        _refreshHeader();
        _saveManifest();
        if (!_checkSpace()) return;
      }
    }
  }

  bool _checkSpace() {
    final fb = freeBytes?.call();
    if (fb != null && fb < minFreeBytes) {
      if (state == RecorderState.recording || state == RecorderState.paused) {
        manifest.events.add({'t': _now(), 'type': 'auto_stop', 'reason': 'low_storage', 'freeBytes': fb});
        stop();
        onAutoStop?.call('Almacenamiento insuficiente: la grabación se detuvo y se conservó lo grabado.');
      } else {
        throw StateError('Almacenamiento insuficiente para comenzar a grabar.');
      }
      return false;
    }
    return true;
  }

  void pause({String reason = 'user'}) {
    if (state != RecorderState.recording) return;
    _refreshHeader();
    state = RecorderState.paused;
    manifest.state = 'paused';
    manifest.events.add({'t': _now(), 'type': 'pause', 'reason': reason, 'atMs': elapsedMs});
    _saveManifest();
  }

  void resume() {
    if (state != RecorderState.paused) return;
    state = RecorderState.recording;
    manifest.state = 'recording';
    manifest.events.add({'t': _now(), 'type': 'resume', 'atMs': elapsedMs});
    _saveManifest();
  }

  void addEvent(String type, [Map<String, Object?> extra = const {}]) {
    manifest.events.add({'t': _now(), 'type': type, 'atMs': elapsedMs, ...extra});
    _saveManifest();
  }

  RecordingManifest stop() {
    if (state == RecorderState.stopped) return manifest;
    _closeSegment();
    // Eliminar segmento vacío final (p. ej. si se detuvo justo tras rotar).
    if (manifest.segments.isNotEmpty && manifest.segments.last.durationMs == 0) {
      final last = manifest.segments.removeLast();
      final f = File(p.join(directory.path, last.fileName));
      if (f.existsSync()) f.deleteSync();
    }
    state = RecorderState.stopped;
    manifest.state = 'finalized';
    manifest.events.add({'t': _now(), 'type': 'stop', 'atMs': elapsedMs});
    _saveManifest();
    return manifest;
  }

  void _saveManifest() {
    final tmp = File('${manifestFile.path}.tmp');
    tmp.writeAsStringSync(jsonEncode(manifest.toJson()), flush: true);
    tmp.renameSync(manifestFile.path); // reemplazo atómico
  }
}

class RecoveryReport {
  RecoveryReport({required this.manifest, required this.recoveredMs, required this.repairedSegments, required this.missingSegments, required this.lastKnownMs});
  final RecordingManifest manifest;
  final int recoveredMs;
  final List<String> repairedSegments;
  final List<String> missingSegments;

  /// Duración según el último manifiesto guardado antes de la interrupción.
  final int lastKnownMs;

  String explain() {
    final s = (recoveredMs / 1000).toStringAsFixed(1);
    final b = StringBuffer('Se recuperaron $s s de audio en ${manifest.segments.length} segmento(s).');
    if (repairedSegments.isNotEmpty) b.write(' Se reparó el encabezado de: ${repairedSegments.join(', ')}.');
    if (missingSegments.isNotEmpty) b.write(' No se encontraron: ${missingSegments.join(', ')}.');
    b.write(' Lo que no llegó a escribirse en disco antes de la interrupción (normalmente menos de unos segundos) no puede recuperarse.');
    return b.toString();
  }
}

/// Busca una grabación interrumpida en [dir] y la deja en estado consistente.
RecoveryReport? recoverRecording(Directory dir) {
  final mf = File(p.join(dir.path, 'recording.json'));
  if (!mf.existsSync()) return null;
  final m = RecordingManifest.fromJson((jsonDecode(mf.readAsStringSync()) as Map).cast());
  if (m.state == 'finalized' || m.state == 'recovered') return null;
  final lastKnown = m.totalMs;
  final repaired = <String>[], missing = <String>[];
  var offset = 0;
  final kept = <SegmentInfo>[];
  for (final s in m.segments) {
    final f = File(p.join(dir.path, s.fileName));
    if (!f.existsSync()) {
      missing.add(s.fileName);
      continue;
    }
    try {
      final dur = repairWavHeader(f);
      if (dur != s.durationMs || !s.closed) repaired.add(s.fileName);
      if (dur == 0) {
        f.deleteSync();
        continue;
      }
      kept.add(SegmentInfo(index: kept.length, fileName: s.fileName, offsetMs: offset, durationMs: dur, closed: true));
      offset += dur;
    } on Object {
      missing.add(s.fileName);
    }
  }
  final fixed = RecordingManifest(meetingId: m.meetingId, sampleRate: m.sampleRate, startedAtMs: m.startedAtMs, state: 'recovered', segments: kept, events: [
    ...m.events,
    {'t': DateTime.now().millisecondsSinceEpoch, 'type': 'recovered', 'recoveredMs': offset},
  ]);
  final tmp = File('${mf.path}.tmp')..writeAsStringSync(jsonEncode(fixed.toJson()), flush: true);
  tmp.renameSync(mf.path);
  return RecoveryReport(manifest: fixed, recoveredMs: offset, repairedSegments: repaired, missingSegments: missing, lastKnownMs: lastKnown);
}

/// Concatena los segmentos en una sola señal float32 (para procesamiento).
Float32List concatSegments(Directory dir, RecordingManifest m) {
  final parts = <Float32List>[];
  var total = 0;
  for (final s in m.segments) {
    final (x, sr) = readWavMono(File(p.join(dir.path, s.fileName)));
    final y = resampleLinear(x, sr, 16000);
    parts.add(y);
    total += y.length;
  }
  final out = Float32List(total);
  var o = 0;
  for (final x in parts) {
    out.setRange(o, o + x.length, x);
    o += x.length;
  }
  return out;
}
