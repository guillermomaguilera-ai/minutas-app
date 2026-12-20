// Demostración completa con el pipeline REAL (modelos instalados). Se omite si no se define
// MINUTAS_MODELS (carpeta con los modelos de sherpa-onnx, como en pipeline_integration_test).
//
//   MINUTAS_MODELS=/opt/models flutter test test/integration/full_demo_integration_test.dart

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/app/full_demo.dart';
import 'package:minutas/app/services.dart';
import 'package:minutas/core/crypto/vault.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/model/entities.dart';
import 'package:minutas/core/search/meeting_search.dart';
import 'package:minutas/core/tasks/task_board.dart';
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final models = Platform.environment['MINUTAS_MODELS'];
  final asr = Platform.environment['MINUTAS_ASR'] ?? 'small';

  test('demo completa: personas con voz, 3 reuniones procesadas, notas, fotos, tareas y búsqueda', () async {
    final tmp = Directory.systemTemp.createTempSync('minutas_fulldemo');
    // Estructura de modelos instalados que espera ModelManager (enlaces a los archivos reales).
    final root = Directory(p.join(tmp.path, 'minutas', 'modelos'))..createSync(recursive: true);
    void link(String id, String name, String target) {
      Directory(p.join(root.path, id)).createSync(recursive: true);
      Link(p.join(root.path, id, name)).createSync(target);
    }
    link('pyannote-seg-3.0', 'model.onnx', p.join(models!, 'sherpa-onnx-pyannote-segmentation-3-0', 'model.onnx'));
    link('wespeaker-resnet34', 'wespeaker_en_voxceleb_resnet34_LM.onnx', p.join(models, 'wespeaker_en_voxceleb_resnet34_LM.onnx'));
    for (final f in ['$asr-encoder.int8.onnx', '$asr-decoder.int8.onnx', '$asr-tokens.txt']) {
      link('whisper-$asr', f, p.join(models, 'sherpa-onnx-whisper-$asr', f));
    }
    final s = await AppServices.init(keys: InMemoryKeyProvider(), baseDir: tmp);
    s.repo.setSetting('asr.model', 'whisper-$asr');
    s.repo.setSetting('llm.model', 'none');
    expect(await missingForFullDemo(s), isEmpty);

    final sw = Stopwatch()..start();
    final ids = await createFullDemo(s, loadAsset: (a) async => Uint8List.fromList(File('assets/demo/$a.wav').readAsBytesSync()));
    // ignore: avoid_print
    // Esperar a que la cola procese todo (procesamiento + minuta por reunión).
    while (s.jobs.list().any((j) => j.state == JobState.pending || j.state == JobState.running || j.state == JobState.interrupted)) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (sw.elapsed > const Duration(minutes: 15)) fail('la demo tardó demasiado');
    }
    // ignore: avoid_print
    print('TRABAJOS: ${s.jobs.list().map((j) => '${j.kind}=${j.state.name} ${j.error ?? ''}').join(' | ')}');
    final failed = s.jobs.list().where((j) => j.state == JobState.failed).map((j) => '${j.kind}: ${j.error}').toList();
    expect(failed, isEmpty);
    // ignore: avoid_print
    print('MEDICION demo completa: ${sw.elapsed.inSeconds} s (whisper-$asr, sin IA local)');

    final people = {for (final pr in s.repo.persons()) pr.id: pr.displayName};
    for (final id in ids) {
      final m = s.repo.meeting(id)!;
      expect(m.isDemo, isTrue);
      expect(m.status, MeetingStatus.processed, reason: m.title);
      final clusters = s.repo.clusters(id);
      final named = clusters.where((c) => c.personId != null).map((c) => people[c.personId]).toSet();
      // ignore: avoid_print
      print('${m.title}: hablantes ${clusters.map((c) => '${c.label}=${c.personId == null ? c.assignment : people[c.personId]}').join(', ')}');
      expect(named.length, greaterThanOrEqualTo(2), reason: 'debe reconocer a las personas registradas en ${m.title}');
      final doc = s.repo.latestMinute(id)!.document;
      // ignore: avoid_print
      print('ITEMS ${m.title}:\n${doc.items.map((i) => '  [${i.type.name}] ${i.text} -> ${i.ownerLabel} ${i.due?.proposedIso ?? ''}').join('\n')}');
      // ignore: avoid_print
      print('TEXTO: ${s.repo.segments(id).map((x) => x.text).join(' / ')}');
      expect(doc.ofType(ItemType.actionItem), isNotEmpty, reason: m.title);
      expect(doc.ofType(ItemType.decision), isNotEmpty, reason: m.title);
      expect(doc.ofType(ItemType.note), isNotEmpty, reason: 'notas propias en ${m.title}');
    }
    expect(s.repo.photos(ids[0]), isNotEmpty);
    expect(s.repo.latestMinute(ids[0])!.document.ofType(ItemType.image), isNotEmpty);
    // Reunión 1 con un hablante sin perfil: debe quedar desconocido.
    expect(s.repo.clusters(ids[0]).any((c) => c.personId == null), isTrue, reason: 'la voz sin perfil queda como desconocida');
    // Tablero y pendientes entre reuniones.
    final board = TaskBoard(s.repo);
    expect(board.all().where((t) => t.isDemo).length, greaterThanOrEqualTo(4));
    expect(board.pendingFor(s.repo.participants(ids[2]).map((x) => x.id).toSet(), excludeMeetingId: ids[2]), isNotEmpty);
    // Búsqueda entre reuniones.
    final hits = MeetingSearch(s.repo).search('proveedor europeo');
    expect(hits.map((h) => h.meetingId).toSet().length, greaterThanOrEqualTo(2));
  }, skip: models == null ? 'Defina MINUTAS_MODELS' : null, timeout: const Timeout(Duration(minutes: 20)));
}
