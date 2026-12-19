// Procesadores de la cola: transcripción + diarización + identificación (en un
// isolate separado para no bloquear la interfaz ni la grabación) y generación de
// minutas.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../core/audio/wav.dart';
import '../core/engines/contracts.dart';
import '../core/engines/pipeline.dart';
import '../core/jobs/job_queue.dart';
import '../core/minutes/minute_document.dart';
import '../core/minutes/minutes_engine.dart';
import '../core/minutes/text_utils.dart';
import '../core/model/entities.dart';
import '../engines/model_catalog.dart';
import '../engines/sherpa/sherpa_engines.dart';
import 'services.dart';

const _uuid = Uuid();

class InsufficientResources implements Exception {
  InsufficientResources(this.message);
  final String message;
  @override
  String toString() => message;
}

String defaultAsrModel() => Platform.isAndroid ? 'whisper-base' : 'whisper-small';

String selectedAsrModel(AppServices s) => s.repo.setting('asr.model') ?? defaultAsrModel();

/// Comprueba modelos, memoria y espacio antes de encolar el procesamiento.
Future<List<String>> preflight(AppServices s) async {
  final problems = <String>[];
  final ids = ['pyannote-seg-3.0', 'wespeaker-resnet34', selectedAsrModel(s)];
  var ram = 0;
  for (final id in ids) {
    final m = catalogById(id)!;
    final st = await s.models.state(m);
    if (st.status.name != 'installed') problems.add('Falta instalar el modelo "${m.name}" (Configuración > Modelos).');
    ram += m.minRamMb;
  }
  final snap = await s.system.refresh();
  if (snap.availRamMb != null && snap.availRamMb! < ram) {
    problems.add('Memoria disponible insuficiente: hay ${snap.availRamMb} MB y se estiman $ram MB. Cierre otras aplicaciones o elija un modelo más liviano.');
  }
  if (snap.freeBytes != null && snap.freeBytes! < 200 * 1024 * 1024) problems.add('Queda poco espacio de almacenamiento (menos de 200 MB).');
  return problems;
}

class _PipelineRequest {
  _PipelineRequest(this.files, this.segModel, this.embModel, this.asrDir, this.asrPrefix, this.asrId, this.profiles, this.glossary, this.cancelFlag, this.port, this.threads);
  final List<String> files;
  final String segModel, embModel, asrDir, asrPrefix, asrId;
  final Map<String, List<double>> profiles;
  final Map<String, String> glossary;
  final String cancelFlag;
  final SendPort port;
  final int threads;
}

void _pipelineIsolate(_PipelineRequest r) {
  try {
    final pipeline = ProcessingPipeline(
      diarizer: SherpaDiarizer(segmentationModel: r.segModel, embeddingModel: r.embModel, modelId: 'pyannote-seg-3.0+wespeaker-resnet34', threads: r.threads),
      transcriber: SherpaWhisperTranscriber(dir: r.asrDir, prefix: r.asrPrefix, modelId: r.asrId, threads: r.threads),
      embedder: SherpaEmbedder(model: r.embModel, modelId: 'wespeaker-resnet34', modelVersion: 'voxceleb-LM', threads: r.threads),
    );
    final result = pipeline.run(
      SegmentedWavSource(r.files.map(File.new).toList()),
      profiles: r.profiles,
      glossary: r.glossary,
      onProgress: (stage, f) => r.port.send(['progress', stage, f]),
      isCancelled: () => File(r.cancelFlag).existsSync(),
    );
    r.port.send([
      'done',
      [for (final c in result.clusters) [c.index, c.match.personId, c.match.score, c.match.secondScore, c.match.assignment, c.speechMs]],
      [for (final s in result.segments) [s.startMs, s.endMs, s.cluster, s.text, s.originalText, s.flags.toList()]],
      result.stats,
    ]);
  } catch (e) {
    r.port.send(['error', e.toString()]);
  }
}

void registerProcessingHandlers(AppServices s) {
  s.jobs.register('process_meeting', (ctx) async {
    final meetingId = ctx.job.meetingId!;
    final problems = await preflight(s);
    if (problems.isNotEmpty) throw InsufficientResources(problems.join('\n'));
    final meeting = s.repo.meeting(meetingId)!;
    meeting.status = MeetingStatus.processing;
    s.repo.saveMeeting(meeting);
    ctx.report(stage: 'Preparando audio', progress: null);
    final work = Directory(p.join(s.tempDir.path, 'job_${ctx.job.id}'))..createSync(recursive: true);
    final cancelFlag = p.join(work.path, 'cancel');
    try {
      final assets = [...s.repo.meetingAssets(meetingId, kind: 'meeting_segment'), ...s.repo.meetingAssets(meetingId, kind: 'meeting_import')]..sort((a, b) => a.offsetMs.compareTo(b.offsetMs));
      if (assets.isEmpty) throw ArgumentError('La reunión no tiene audio grabado o importado.');
      final files = <String>[];
      for (final a in assets) {
        files.add((await s.store.materialize(a, work)).path);
      }
      final asrId = selectedAsrModel(s);
      final asr = catalogById(asrId)!;
      final seg = catalogById('pyannote-seg-3.0')!;
      final emb = catalogById('wespeaker-resnet34')!;
      final profiles = {for (final v in await s.repo.voiceProfiles(modelId: 'wespeaker-resnet34')) v.personId: v.embedding};
      final glossary = <String, String>{};
      for (final g in s.repo.glossary()) {
        for (final v in g.variants) {
          glossary[v] = g.term;
        }
      }
      // Gestión de batería y temperatura en Android: menos hilos si está caliente o con poca batería.
      final snap = s.system.last;
      var threads = defaultThreads();
      if (snap.isHot || snap.isLowBattery) threads = 1;
      final port = ReceivePort();
      final done = Completer<List>();
      port.listen((msg) {
        final m = msg as List;
        switch (m[0]) {
          case 'progress':
            ctx.report(stage: m[1] as String, progress: m[2] as double?);
            if (ctx.isCancelled) File(cancelFlag).writeAsStringSync('1');
          case 'done':
          case 'error':
            if (!done.isCompleted) done.complete(m);
        }
      });
      final cancelWatch = Timer.periodic(const Duration(milliseconds: 500), (_) {
        if (ctx.isCancelled && !File(cancelFlag).existsSync()) File(cancelFlag).writeAsStringSync('1');
      });
      await Isolate.spawn(
          _pipelineIsolate,
          _PipelineRequest(files, s.models.filePath(seg, 'model.onnx'), s.models.filePath(emb, emb.files.single.path), s.models.dirFor(asr).path, asrId.replaceFirst('whisper-', ''), '$asrId-int8', profiles,
              glossary, cancelFlag, port.sendPort, threads));
      final res = await done.future;
      cancelWatch.cancel();
      port.close();
      if (res[0] == 'error') {
        if (File(cancelFlag).existsSync()) throw JobCancelled();
        throw Exception(res[1]);
      }
      ctx.report(stage: 'Guardando transcripción', progress: null);
      final clusters = <int, SpeakerCluster>{};
      var n = 1;
      for (final c in (res[1] as List).cast<List>()) {
        final assignment = c[4] as String;
        clusters[c[0] as int] = SpeakerCluster(
          id: _uuid.v4(),
          meetingId: meetingId,
          label: 'Participante ${n++}',
          personId: assignment == 'auto' ? c[1] as String? : null,
          matchScore: c[2] as double?,
          secondScore: c[3] as double?,
          matchModelId: 'wespeaker-resnet34',
          assignment: assignment,
          review: assignment == 'auto' ? ReviewState.needsReview : ReviewState.unreviewed,
        );
      }
      final segments = [
        for (final x in (res[2] as List).cast<List>())
          TranscriptSegment(
            id: _uuid.v4(),
            meetingId: meetingId,
            transcriptVersion: 0,
            startMs: x[0] as int,
            endMs: x[1] as int,
            clusterId: clusters[x[2] as int]?.id,
            text: x[3] as String,
            originalText: x[4] as String,
            flags: (x[5] as List).cast<String>().toSet(),
          ),
      ];
      final stats = (res[3] as Map).cast<String, Object?>();
      s.repo.saveTranscript(meetingId, clusters.values.toList(), segments, source: 'local', modelInfo: {...stats, 'asrModelVersion': asr.version, 'threads': threads});
      meeting.status = MeetingStatus.processed;
      s.repo.saveMeeting(meeting);
      s.jobs.enqueue('generate_minutes', meetingId: meetingId, payload: {'reason': 'Generada tras el procesamiento'});
    } finally {
      if (work.existsSync()) work.deleteSync(recursive: true);
      final m = s.repo.meeting(meetingId);
      if (m != null && m.status == MeetingStatus.processing) {
        m.status = MeetingStatus.recorded;
        s.repo.saveMeeting(m);
      }
    }
  });

  s.jobs.register('generate_minutes', (ctx) async {
    final meetingId = ctx.job.meetingId!;
    ctx.report(stage: 'Generando minuta', progress: null);
    final doc = buildMinute(s, meetingId, MinuteConfig.fromJson((ctx.job.payload['config'] as Map?)?.cast() ?? const {}));
    s.repo.saveMinuteVersion(meetingId, doc, reason: ctx.job.payload['reason'] as String? ?? 'Generada');
  });
}

MeetingContext meetingContext(AppServices s, String meetingId) {
  final m = s.repo.meeting(meetingId)!;
  final people = s.repo.persons();
  return MeetingContext(
    title: m.title,
    date: DateTime.fromMillisecondsSinceEpoch(m.scheduledAt),
    segments: s.repo.resolvedSegments(meetingId),
    transcriptVersion: s.repo.latestTranscriptVersion(meetingId),
    location: m.location,
    objective: m.objective,
    agenda: m.agenda.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList(),
    attendees: s.repo.participants(meetingId).map((p) => p.displayName).toList(),
    manualContext: m.manualContext,
    glossary: s.repo.glossary().map((g) => g.term).toList(),
    knownNames: {for (final p in people) normalize(p.displayName.split(' ').first): 'person:${p.id}'},
  );
}

MinuteDocument buildMinute(AppServices s, String meetingId, MinuteConfig config) => RuleBasedMinutesGenerator().generate(meetingContext(s, meetingId), config);

/// Calcula la representación de voz de una muestra en un isolate.
Future<List<double>> embedVoiceSample(AppServices s, Float32List audio16k) async {
  final emb = catalogById('wespeaker-resnet34')!;
  final path = s.models.filePath(emb, emb.files.single.path);
  if (!File(path).existsSync()) throw InsufficientResources('Instale el modelo "${emb.name}" para registrar voces (Configuración > Modelos).');
  return Isolate.run(() => SherpaEmbedder(model: path, modelId: emb.id, modelVersion: emb.version).embed(audio16k));
}

/// Importa un archivo de audio WAV como fuente de la reunión.
Future<void> importAudioFile(AppServices s, String meetingId, File f) async {
  final bytes = f.readAsBytesSync();
  final info = parseWav(bytes); // lanza UnsupportedAudioFormat con mensaje claro
  if (info.durationMs < 1000) throw UnsupportedAudioFormat('El audio dura menos de 1 segundo.');
  final existing = s.repo.meetingAssets(meetingId);
  final offset = existing.fold<int>(0, (a, x) => a + x.durationMs);
  final a = await s.store.putBytes(bytes, relativePath: 'meetings/$meetingId/import_${existing.length}.wav', kind: 'meeting_import', meetingId: meetingId, durationMs: info.durationMs, sampleRate: info.sampleRate, segmentIndex: existing.length, offsetMs: offset);
  s.repo.addAsset(a);
  final m = s.repo.meeting(meetingId)!;
  m.status = MeetingStatus.recorded;
  s.repo.saveMeeting(m);
}

ModelDescriptor? descriptorFor(String id) => catalogById(id);
