// Prueba de integración REAL con sherpa-onnx y modelos instalados.
// Requiere la variable MINUTAS_MODELS con los modelos y MINUTAS_FIXTURES con
// los audios generados por tool/make_fixtures.py. Si faltan, se omite.
//
//   MINUTAS_MODELS=/opt/models MINUTAS_FIXTURES=/opt/feas flutter test test/integration

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/audio/wav.dart';
import 'package:minutas/core/db/database.dart';
import 'package:minutas/core/db/repository.dart';
import 'package:minutas/core/crypto/vault.dart';
import 'package:minutas/core/engines/pipeline.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/minutes/minutes_engine.dart';
import 'package:minutas/core/model/entities.dart';
import 'package:minutas/engines/sherpa/sherpa_engines.dart';
import 'package:path/path.dart' as p;

void main() {
  final models = Platform.environment['MINUTAS_MODELS'];
  final fixtures = Platform.environment['MINUTAS_FIXTURES'];
  final skip = models == null || fixtures == null ? 'Defina MINUTAS_MODELS y MINUTAS_FIXTURES' : null;
  final asr = Platform.environment['MINUTAS_ASR'] ?? 'small';

  test('registrar personas, reiniciar, identificar y generar minuta (audio sintético)', () async {
    final tmp = Directory.systemTemp.createTempSync('minutas_int');
    final dbPath = p.join(tmp.path, 'app.db');
    final keys = InMemoryKeyProvider();
    final emb = SherpaEmbedder(model: p.join(models!, 'wespeaker_en_voxceleb_resnet34_LM.onnx'), modelId: 'wespeaker-resnet34', modelVersion: 'voxceleb-LM');

    // 1) Registro con consentimiento y cierre de la "app".
    var repo = Repository(AppDatabase.open(dbPath, encryptionKey: 'k'), Vault(keys));
    final names = {'Ana': 'ana', 'Carlos': 'carlos', 'Lucia_MX': 'lucia'};
    for (final e in names.entries) {
      repo.savePerson(Person(id: e.value, displayName: e.key.replaceAll('_MX', '')));
      repo.addConsent(ConsentRecord(id: 'c-${e.value}', personId: e.value, scope: 'voice_profile', statement: 'Autorizo registrar y reutilizar mi perfil de voz.', grantedBy: 'organizador'));
      final (x, sr) = readWavMono(File(p.join(fixtures!, 'enroll_${e.key}.wav')));
      await repo.saveVoiceProfile(VoiceProfile(id: 'vp-${e.value}', personId: e.value, modelId: emb.modelId, modelVersion: emb.modelVersion, embedding: emb.embed(resampleLinear(x, sr, 16000)), sampleIds: const []));
    }
    repo.db.close();

    // 2) Reapertura y procesamiento de una reunión posterior.
    repo = Repository(AppDatabase.open(dbPath, encryptionKey: 'k'), Vault(keys));
    final profiles = {for (final v in await repo.voiceProfiles(modelId: emb.modelId)) v.personId: v.embedding};
    expect(profiles.length, 3);
    final source = SegmentedWavSource([File(p.join(fixtures!, 'meeting.wav'))]);
    final pipeline = ProcessingPipeline(
      diarizer: SherpaDiarizer(segmentationModel: p.join(models, 'sherpa-onnx-pyannote-segmentation-3-0', 'model.onnx'), embeddingModel: p.join(models, 'wespeaker_en_voxceleb_resnet34_LM.onnx'), modelId: 'pyannote-3.0+wespeaker'),
      transcriber: SherpaWhisperTranscriber(dir: p.join(models, 'sherpa-onnx-whisper-$asr'), prefix: asr, modelId: 'whisper-$asr-int8'),
      embedder: emb,
    );
    final sw = Stopwatch()..start();
    final result = pipeline.run(source, profiles: profiles, options: const PipelineOptions(blockMs: 20000, overlapMs: 3000));
    final elapsed = sw.elapsedMilliseconds;

    final identified = {for (final c in result.clusters) c.index: c.match.personId};
    final truth = (jsonDecode(File(p.join(fixtures, 'truth.json')).readAsStringSync()) as List).cast<List>();
    // Exactitud de atribución por tiempo (sobre segmentos transcriptos).
    var correctMs = 0, totalMs = 0;
    for (final s in result.segments) {
      final mid = (s.startMs + s.endMs) / 2000;
      final t = truth.firstWhere((t) => (t[1] as num) <= mid && mid <= (t[2] as num) + 0.3, orElse: () => ['?', 0, 0, '']);
      final expected = names[t[0]] ; // null => desconocido
      final got = identified[s.cluster];
      final dur = s.endMs - s.startMs;
      totalMs += dur;
      if (expected == got) correctMs += dur;
    }
    final report = {
      'audioMs': source.durationMs,
      'processingMs': elapsed,
      'rtf': elapsed / source.durationMs,
      'asr': 'whisper-$asr-int8',
      'clusters': [for (final c in result.clusters) {'index': c.index, 'person': c.match.personId, 'assignment': c.match.assignment, 'score': c.match.score, 'second': c.match.secondScore}],
      'attributionAccuracyByTime': correctMs / totalMs,
      'segments': [for (final s in result.segments) {'start': s.startMs, 'end': s.endMs, 'who': identified[s.cluster] ?? 'desconocido', 'text': s.text, 'flags': s.flags.toList()}],
      'stats': result.stats,
    };
    File(p.join(tmp.path, '..', 'minutas_pipeline_report.json')).writeAsStringSync(const JsonEncoder.withIndent(' ').convert(report));
    // ignore: avoid_print
    print(const JsonEncoder.withIndent(' ').convert(report));

    expect(identified.values.whereType<String>().toSet(), containsAll(['ana', 'carlos', 'lucia']));
    expect(result.clusters.where((c) => c.match.personId == null).length, greaterThanOrEqualTo(1), reason: 'la persona no registrada debe quedar como desconocida');
    expect(correctMs / totalMs, greaterThan(0.8));

    // 3) Minuta desde la salida real.
    final segs = [
      for (var i = 0; i < result.segments.length; i++)
        ResolvedSegment(
          id: 's$i',
          startMs: result.segments[i].startMs,
          endMs: result.segments[i].endMs,
          text: result.segments[i].text,
          speakerKey: identified[result.segments[i].cluster] != null ? 'person:${identified[result.segments[i].cluster]}' : 'cluster:${result.segments[i].cluster}',
          speakerLabel: identified[result.segments[i].cluster] ?? 'Participante ${result.segments[i].cluster + 1}',
          isKnownSpeaker: identified[result.segments[i].cluster] != null,
        ),
    ];
    final doc = RuleBasedMinutesGenerator().generate(MeetingContext(title: 'Presupuesto', date: DateTime(2026, 12, 16), segments: segs, transcriptVersion: 1), MinuteConfig());
    expect(doc.ofType(ItemType.decision).length, 1);
    expect(doc.ofType(ItemType.proposal), isNotEmpty);
    expect(doc.ofType(ItemType.disagreement), isNotEmpty);
    expect(doc.ofType(ItemType.actionItem).any((t) => t.ownerLabel == 'carlos'), isTrue);
    tmp.deleteSync(recursive: true);
  }, skip: skip, timeout: const Timeout(Duration(minutes: 15)));
}
