// Captura de micrófono (paquete `record`) conectada al grabador por segmentos.
// En Android usa un servicio en primer plano de tipo "microphone" con
// notificación permanente, requisito del sistema para grabar con la pantalla
// bloqueada o la app en segundo plano.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:record/record.dart';

import '../core/audio/segment_recorder.dart';
import '../core/audio/wav.dart';

class RecorderService extends ChangeNotifier {
  RecorderService({required this.freeBytes});
  final int? Function() freeBytes;
  final _rec = AudioRecorder();
  SegmentRecorder? _seg;
  StreamSubscription<Uint8List>? _sub;
  StreamSubscription<RecordState>? _stateSub;
  StreamSubscription<RecordStop>? _stopSub;
  double level = 0; // 0..1
  String? lastError;
  String? interruption;
  List<InputDevice> devices = [];
  InputDevice? device;

  RecorderState get state => _seg?.state ?? RecorderState.idle;
  int get elapsedMs => _seg?.elapsedMs ?? 0;
  String? get meetingId => _seg?.meetingId;
  SegmentRecorder? get segmentRecorder => _seg;

  Future<bool> ensurePermission() => _rec.hasPermission();

  Future<void> loadDevices() async {
    try {
      devices = await _rec.listInputDevices();
    } on Object {
      devices = [];
    }
    notifyListeners();
  }

  static void initForegroundTask() {
    if (!Platform.isAndroid) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(channelId: 'grabacion', channelName: 'Grabación de reuniones', channelDescription: 'Indica que se está grabando una reunión', onlyAlertOnce: true),
      iosNotificationOptions: const IOSNotificationOptions(),
      foregroundTaskOptions: ForegroundTaskOptions(eventAction: ForegroundTaskEventAction.nothing(), allowWakeLock: true),
    );
  }

  Future<void> start(Directory dir, String meetingId) async {
    if (state == RecorderState.recording || state == RecorderState.paused) throw StateError('Ya hay una grabación en curso.');
    if (!await _rec.hasPermission()) throw StateError('Permiso de micrófono denegado. Habilítelo en la configuración del sistema.');
    lastError = null;
    interruption = null;
    final seg = SegmentRecorder(directory: dir, meetingId: meetingId, freeBytes: () => freeBytes() ?? (1 << 62), segmentSeconds: 60)
      ..onAutoStop = (reason) {
        lastError = reason;
        unawaited(_stopCapture());
        notifyListeners();
      };
    seg.start();
    _seg = seg;
    if (Platform.isAndroid) {
      await FlutterForegroundTask.startService(serviceId: 4711, serviceTypes: [ForegroundServiceTypes.microphone], notificationTitle: 'Grabando reunión', notificationText: 'Toque para volver a la aplicación');
    }
    final stream = await _rec.startStream(RecordConfig(
      encoder: AudioEncoder.pcm16bits,
      sampleRate: 16000,
      numChannels: 1,
      device: device,
      audioInterruption: AudioInterruptionMode.pause, // llamadas: pausa automática
      audioRouteChange: AudioRouteChangeMode.pause, // cambio de dispositivo: pausa
    ));
    _sub = stream.listen((chunk) {
      seg.addPcm(chunk);
      final (rms, _) = levelPcm16(chunk);
      level = (rms * 4).clamp(0, 1);
      notifyListeners();
    }, onError: (Object e) {
      lastError = 'Error del micrófono: $e. Lo grabado hasta ahora se conservó.';
      seg.addEvent('error', {'message': e.toString()});
      pause(reason: 'error');
    });
    _stateSub = _rec.onStateChanged().listen((s) {
      if (s == RecordState.pause && seg.state == RecorderState.recording) {
        interruption = 'La grabación se pausó por una interrupción del sistema (llamada o cambio de dispositivo). Pulse Reanudar.';
        seg.pause(reason: 'system_interruption');
        notifyListeners();
      }
    });
    _stopSub = _rec.onStopped().listen((stop) {
      if (seg.state == RecorderState.recording || seg.state == RecorderState.paused) {
        lastError = 'El sistema detuvo el micrófono (${stop.reason.name}${stop.error != null ? ': ${stop.error}' : ''}). Lo grabado se conservó.';
        seg.addEvent('system_stop', {'reason': stop.reason.name});
        seg.pause(reason: 'system_stop');
        notifyListeners();
      }
    });
    notifyListeners();
  }

  Future<void> pause({String reason = 'user'}) async {
    _seg?.pause(reason: reason);
    try {
      await _rec.pause();
    } on Object {
      // si el sistema ya lo detuvo, se ignora
    }
    level = 0;
    notifyListeners();
  }

  Future<void> resume() async {
    interruption = null;
    try {
      if (await _rec.isPaused()) {
        await _rec.resume();
      } else if (!await _rec.isRecording()) {
        // El sistema cerró el flujo: se abre uno nuevo y se sigue en el mismo grabador.
        await _sub?.cancel();
        final stream = await _rec.startStream(RecordConfig(encoder: AudioEncoder.pcm16bits, sampleRate: 16000, numChannels: 1, device: device));
        _sub = stream.listen((c) => _seg?.addPcm(c));
      }
    } on Object catch (e) {
      lastError = 'No se pudo reanudar: $e';
    }
    _seg?.resume();
    notifyListeners();
  }

  void addMarker(String label, String note) => _seg?.addEvent('marker', {'label': label, 'note': note});

  Future<RecordingManifest?> stop() async {
    final seg = _seg;
    if (seg == null) return null;
    await _stopCapture();
    final m = seg.state == RecorderState.stopped ? seg.manifest : seg.stop();
    _seg = null;
    notifyListeners();
    return m;
  }

  Future<void> _stopCapture() async {
    await _sub?.cancel();
    await _stateSub?.cancel();
    await _stopSub?.cancel();
    _sub = null;
    try {
      await _rec.stop();
    } on Object {
      // ya detenido
    }
    if (Platform.isAndroid) await FlutterForegroundTask.stopService();
    level = 0;
  }
}
