import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../app/services.dart';
import '../../core/audio/wav.dart';
import '../app_state.dart';

/// Reproductor de la reunión. Descifra los segmentos en una copia temporal única
/// (carpeta tmp de la app, que se vacía al iniciar) para poder buscar cualquier momento.
class MeetingAudio extends ChangeNotifier {
  MeetingAudio(this.s, this.meetingId);
  final AppServices s;
  final String meetingId;
  final _player = AudioPlayer();
  File? _file;
  bool preparing = false;
  String? error;
  Duration position = Duration.zero;
  Duration duration = Duration.zero;
  bool playing = false;
  int? stopAtMs;
  final _subs = <StreamSubscription<Object?>>[];

  bool get hasAudio => s.repo.meetingAssets(meetingId).any((a) => a.kind == 'meeting_segment' || a.kind == 'meeting_import');

  Future<bool> _prepare() async {
    if (_file != null) return true;
    preparing = true;
    notifyListeners();
    try {
      final assets = s.repo.meetingAssets(meetingId).where((a) => a.kind == 'meeting_segment' || a.kind == 'meeting_import').toList()..sort((a, b) => a.offsetMs.compareTo(b.offsetMs));
      if (assets.isEmpty) throw StateError('La reunión no tiene audio.');
      final out = File(p.join(s.tempDir.path, 'play_$meetingId.wav'));
      final sink = out.openSync(mode: FileMode.write);
      sink.writeFromSync(Uint8List(44));
      var dataBytes = 0;
      for (final a in assets) {
        final bytes = await s.store.read(a); // verifica integridad
        final info = parseWav(bytes);
        Uint8List pcm;
        if (info.sampleRate == 16000 && info.channels == 1) {
          pcm = Uint8List.sublistView(bytes, info.dataOffset, info.dataOffset + info.dataBytes);
        } else {
          final tmp = File(p.join(s.tempDir.path, 'conv_${a.id}.wav'))..writeAsBytesSync(bytes);
          final (x, sr) = readWavMono(tmp);
          tmp.deleteSync();
          pcm = floatToPcm16(resampleLinear(x, sr, 16000));
        }
        sink.writeFromSync(pcm);
        dataBytes += pcm.length;
      }
      sink.setPositionSync(0);
      sink.writeFromSync(wavHeader(sampleRate: 16000, channels: 1, dataBytes: dataBytes));
      sink.closeSync();
      _file = out;
      await _player.setSourceDeviceFile(out.path, mimeType: 'audio/wav');
      _subs.add(_player.onPositionChanged.listen((d) {
        position = d;
        if (stopAtMs != null && d.inMilliseconds >= stopAtMs!) {
          stopAtMs = null;
          unawaited(_player.pause());
        }
        notifyListeners();
      }));
      _subs.add(_player.onDurationChanged.listen((d) {
        duration = d;
        notifyListeners();
      }));
      _subs.add(_player.onPlayerStateChanged.listen((st) {
        playing = st == PlayerState.playing;
        notifyListeners();
      }));
      duration = Duration(milliseconds: dataBytes ~/ 32);
      return true;
    } catch (e) {
      error = 'No se pudo preparar el audio: $e';
      return false;
    } finally {
      preparing = false;
      notifyListeners();
    }
  }

  /// Reproduce desde [ms]; si [untilMs] se indica, se detiene allí (fragmento de evidencia).
  Future<void> playFrom(int ms, {int? untilMs}) async {
    if (!await _prepare()) return;
    stopAtMs = untilMs;
    await _player.seek(Duration(milliseconds: ms));
    await _player.resume();
  }

  Future<void> toggle() async {
    if (!await _prepare()) return;
    if (playing) {
      await _player.pause();
    } else {
      stopAtMs = null;
      await _player.resume();
    }
  }

  Future<void> seek(int ms) async {
    if (!await _prepare()) return;
    await _player.seek(Duration(milliseconds: ms));
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player.dispose();
    final f = _file;
    if (f != null && f.existsSync()) f.deleteSync(); // no dejar copias descifradas
    super.dispose();
  }
}

class AudioBar extends StatelessWidget {
  const AudioBar({super.key, required this.audio});
  final MeetingAudio audio;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: audio,
        builder: (context, _) {
          if (!audio.hasAudio) return const SizedBox.shrink();
          final total = audio.duration.inMilliseconds;
          final pos = audio.position.inMilliseconds.clamp(0, total == 0 ? 0 : total);
          return Material(
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(children: [
                audio.preparing
                    ? const Padding(padding: EdgeInsets.all(12), child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)))
                    : IconButton(onPressed: audio.toggle, icon: Icon(audio.playing ? Icons.pause : Icons.play_arrow), tooltip: audio.playing ? 'Pausar' : 'Reproducir'),
                Text(fmtDuration(pos)),
                Expanded(
                  child: Slider(
                    value: total == 0 ? 0 : pos / total,
                    onChanged: total == 0 ? null : (v) => audio.seek((v * total).round()),
                    semanticFormatterCallback: (v) => fmtDuration((v * total).round()),
                  ),
                ),
                Text(fmtDuration(total)),
                if (audio.error != null) Tooltip(message: audio.error!, child: const Icon(Icons.error_outline, color: Colors.red)),
              ]),
            ),
          );
        },
      );
}
