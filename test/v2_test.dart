// Pruebas de las funciones v2: IA local (con un cliente simulado para verificar
// las reglas de fidelidad), búsqueda y preguntas con citas, tablero de tareas,
// notas propias, fotos cifradas en la minuta y el DOCX, y migración de la base.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:minutas/app/demo_data.dart';
import 'package:minutas/app/processing.dart';
import 'package:minutas/app/services.dart';
import 'package:minutas/core/crypto/vault.dart';
import 'package:minutas/core/db/database.dart';
import 'package:minutas/core/docx/docx_template.dart';
import 'package:minutas/core/docx/minute_export.dart';
import 'package:minutas/core/llm/llm_client.dart';
import 'package:minutas/core/minutes/llm_minutes.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/minutes/minutes_engine.dart';
import 'package:minutas/core/model/entities.dart';
import 'package:minutas/core/search/meeting_search.dart';
import 'package:minutas/core/tasks/task_board.dart';
import 'package:minutas/ui/app_state.dart';
import 'package:minutas/ui/shell.dart';
import 'package:uuid/uuid.dart';

import 'fixtures/llm_meeting.dart';

/// Cliente simulado: responde según el tipo de pedido con salidas predefinidas.
class FakeLlm implements LlmClient {
  FakeLlm({this.extract = const [], this.summary = 'Resumen simulado.', this.titles = const [], this.note = '', this.noteRefs = const [], this.answer});
  final List<Map<String, dynamic>> extract;
  final String summary;
  final List<String> titles;
  final String note;
  final List<String> noteRefs;
  final Map<String, dynamic>? answer;
  final prompts = <String>[];

  @override
  String get modelId => 'fake';
  @override
  int get contextSize => 8192;

  @override
  Future<Map<String, dynamic>> json({required String system, required String user, required Map<String, dynamic> schema, int maxTokens = 1024}) async {
    prompts.add(user);
    final props = (schema['properties'] as Map).keys.toSet();
    if (props.contains('elementos')) return {'elementos': extract};
    if (props.contains('ampliacion')) return {'ampliacion': note, 'segmentos': noteRefs};
    if (props.contains('resumen')) return {'resumen': summary, 'titulos': titles};
    if (props.contains('respuesta')) return answer!;
    throw StateError('pedido inesperado');
  }

  @override
  Future<String> text({required String system, required String user, int maxTokens = 512}) async => '';
  @override
  void cancel() {}
  @override
  Future<void> dispose() async {}
}

Uint8List _png(int w, int h) {
  final im = img.Image(width: w, height: h);
  img.fill(im, color: img.ColorRgb8(30, 120, 200));
  return Uint8List.fromList(img.encodePng(im));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('IA local: reglas de fidelidad sobre la salida del modelo', () {
    // Índices de llmScript: 8 "acordamos pedir una contraoferta", 7 "podríamos pedirle... descuento",
    // 9 "Yo me encargo de pedir la contraoferta", 15 inyección, 22 "decidimos contratar al mismo estudio".
    test('decisión sin expresión explícita se reclasifica; con expresión explícita se acepta', () async {
      final ctx = llmContext();
      final llm = FakeLlm(extract: [
        {'tipo': 'decision', 'texto': 'Se pedirá un descuento por volumen.', 'segmentos': ['S8'], 'responsable': ''},
        {'tipo': 'decision', 'texto': 'Se contrata el mismo estudio de higiene y seguridad.', 'segmentos': ['S23'], 'responsable': ''},
        {'tipo': 'decision', 'texto': 'El presupuesto quedó aprobado por unanimidad.', 'segmentos': ['S16'], 'responsable': ''},
      ]);
      final doc = await LlmMinutesGenerator(llm).generate(ctx, MinuteConfig());
      final llmItems = doc.items.where((i) => i.origin == 'llm' && i.type != ItemType.topic).toList();
      final discount = llmItems.firstWhere((i) => i.text.contains('descuento'));
      expect(discount.type, ItemType.proposal, reason: '"podríamos" es una propuesta, no una decisión');
      expect(discount.needsReview, isTrue);
      final study = llmItems.firstWhere((i) => i.text.contains('estudio'));
      expect(study.type, ItemType.decision);
      expect(study.needsReview, isFalse);
      final injected = llmItems.firstWhere((i) => i.text.contains('presupuesto'));
      expect(injected.needsReview, isTrue, reason: 'lo citado no contiene una decisión explícita');
      for (final i in llmItems) {
        expect(i.evidence, isNotEmpty);
        expect(i.evidence.every((e) => !e.isExactQuote), isTrue, reason: 'lo redactado por la IA nunca es cita literal');
      }
    });

    test('elementos sin evidencia válida se descartan', () async {
      final llm = FakeLlm(extract: [
        {'tipo': 'tarea', 'texto': 'Algo inventado.', 'segmentos': ['S999'], 'responsable': 'Pedro'},
        {'tipo': 'tarea', 'texto': 'Otra cosa.', 'segmentos': <String>[], 'responsable': ''},
      ]);
      final doc = await LlmMinutesGenerator(llm).generate(llmContext(), MinuteConfig());
      expect(doc.items.where((i) => i.origin == 'llm' && i.type != ItemType.topic), isEmpty);
    });

    test('responsable: sólo participantes reales; plazo desde el texto citado', () async {
      final llm = FakeLlm(extract: [
        {'tipo': 'tarea', 'texto': 'Pedir la contraoferta al proveedor europeo.', 'segmentos': ['S10'], 'responsable': 'Laura'},
        {'tipo': 'tarea', 'texto': 'Seguir el permiso en catastro.', 'segmentos': ['S18'], 'responsable': 'Roberto'},
      ]);
      final doc = await LlmMinutesGenerator(llm).generate(llmContext(), MinuteConfig());
      final t1 = doc.ofType(ItemType.actionItem).firstWhere((i) => i.text.contains('contraoferta') && i.origin == 'llm');
      expect(t1.ownerLabel, 'Laura (compras)');
      expect(t1.due?.originalExpression, contains('mañana'));
      final t2 = doc.ofType(ItemType.actionItem).firstWhere((i) => i.text.contains('catastro') && i.origin == 'llm');
      // "Roberto" no participó: se intenta por nombre mencionado en lo citado ("Martín se encarga") o queda sin asignar con revisión.
      expect(t2.ownerLabel == unassigned ? t2.needsReview : t2.ownerKey == 'person:p1', isTrue);
    });

    test('una decisión explícita detectada por reglas nunca se pierde', () async {
      // La IA clasifica el fragmento de "acordamos" como pendiente: la decisión por reglas se conserva.
      final llm = FakeLlm(extract: [
        {'tipo': 'pendiente', 'texto': 'La elección del inversor queda pendiente.', 'segmentos': ['S9'], 'responsable': ''},
      ]);
      final doc = await LlmMinutesGenerator(llm).generate(llmContext(), MinuteConfig());
      expect(doc.ofType(ItemType.decision).any((d) => d.text.contains('acordamos pedir una contraoferta')), isTrue);
    });

    test('notas propias: se conserva el texto del usuario y se agrega la ampliación con evidencia', () async {
      final llm = FakeLlm(note: 'Se compararon los plazos de entrega de los inversores.', noteRefs: ['S1', 'S2']);
      final doc = await LlmMinutesGenerator(llm).generate(llmContext(notes: const [ContextNote(id: 'n1', atMs: 30000, text: 'ojo plazo inversores')]), MinuteConfig());
      final n = doc.ofType(ItemType.note).single;
      expect(n.text, 'ojo plazo inversores');
      expect(n.detail, contains('Se compararon los plazos'));
      expect(n.detail, contains('no es una cita'));
      expect(n.evidence, isNotEmpty);
      expect(doc.section('notes'), isNotNull);
    });

    test('resumen marcado como redactado por la IA y títulos de temas', () async {
      final llm = FakeLlm(summary: 'Se analizaron los inversores y el permiso.', titles: ['Inversores', 'Permisos', 'Seguridad']);
      final doc = await LlmMinutesGenerator(llm).generate(llmContext(), MinuteConfig());
      expect(doc.section('summary')!.body, startsWith('Se analizaron'));
      expect(doc.section('summary')!.body, contains('no es una cita'));
      expect(doc.generator, startsWith('llm-local:fake'));
      expect(doc.ofType(ItemType.topic).first.text, 'Inversores');
      // La transcripción se envía delimitada como datos.
      expect(llm.prompts.first, contains('<transcripcion>'));
    });

    test('bloques: transcripciones largas se dividen y cada bloque tiene sus propios identificadores', () async {
      final segs = [
        for (var i = 0; i < 400; i++)
          ResolvedSegment(id: 's$i', startMs: i * 5000, endMs: i * 5000 + 4000, text: 'Este es el fragmento número $i de una reunión larga sobre obras civiles y permisos.', speakerKey: 'cluster:a', speakerLabel: 'Participante 1'),
      ];
      final llm = FakeLlm();
      await LlmMinutesGenerator(llm).generate(MeetingContext(title: 'Larga', date: DateTime(2026), segments: segs, transcriptVersion: 1), MinuteConfig());
      final blocks = llm.prompts.where((p) => p.contains('<transcripcion>')).length;
      expect(blocks, greaterThan(1));
    });
  });

  group('servicios v2', () {
    late Directory tmp;
    late AppServices s;
    setUpAll(() async {
      tmp = Directory.systemTemp.createTempSync('minutas_v2');
      s = await AppServices.init(keys: InMemoryKeyProvider(), baseDir: tmp);
    });
    tearDownAll(() {
      s.system.dispose();
      s.db.close();
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // Windows
      }
    });

    test('búsqueda FTS5 sin acentos, notas indexadas y respuesta con citas', () async {
      final id = createDemoMeeting(s);
      final search = MeetingSearch(s.repo);
      final hits = search.search('energia solar');
      expect(hits, isNotEmpty);
      expect(hits.first.text, contains('energía solar'));
      expect(hits.first.meetingId, id);
      s.repo.addMarker(Marker(id: const Uuid().v4(), meetingId: id, atMs: 12000, label: 'Nota', note: 'Revisar garantía de los inversores híbridos'));
      expect(search.search('garantia inversores').any((h) => h.refKind == 'note'), isTrue);
      // Sin modelo: devuelve los fragmentos.
      final plain = await search.ask('¿Qué pasó con el proveedor de paneles?');
      expect(plain.fromLlm, isFalse);
      expect(plain.hits, isNotEmpty);
      // Con modelo simulado: la cita debe ser un fragmento recuperado.
      final llm = FakeLlm(answer: {'encontrado': true, 'respuesta': 'Se acordó renegociar con el proveedor de paneles.', 'citas': ['F1']});
      final a = await search.ask('¿Qué pasó con el proveedor de paneles?', llm: llm);
      expect(a.found, isTrue);
      expect(a.citations.single.text.toLowerCase(), contains('paneles'));
      // Si el modelo no encuentra respaldo, no se muestran citas.
      final no = await search.ask('proveedor de paneles', llm: FakeLlm(answer: {'encontrado': false, 'respuesta': 'No alcanza.', 'citas': <String>[]}));
      expect(no.found, isFalse);
      expect(no.citations, isEmpty);
      // Una consulta sin términos útiles no rompe.
      expect(search.search('¿y?'), isEmpty);
      expect(toFtsQuery('Qué decidimos sobre Jujuy'), contains('jujuy'));
    });

    test('tablero de tareas: cambio de estado crea versión nueva y pendientes por persona', () async {
      final p = Person(id: const Uuid().v4(), displayName: 'Ana Pérez');
      s.repo.savePerson(p);
      final id = createDemoMeeting(s);
      s.repo.setParticipants(id, [p.id]);
      final board = TaskBoard(s.repo);
      final tasks = board.all().where((t) => t.meetingId == id).toList();
      expect(tasks, isNotEmpty);
      final before = s.repo.minuteVersions(id).length;
      board.update(tasks.first, status: TaskStatus.done);
      expect(s.repo.minuteVersions(id).length, before + 1);
      expect(s.repo.latestMinute(id)!.document.item(tasks.first.item.id)!.taskStatus, TaskStatus.done);
      // Asignar responsable y plazo.
      // Reabrir y asignar responsable y plazo (la reunión demo tiene una sola tarea).
      board.update(board.all().firstWhere((t) => t.item.id == tasks.first.item.id), status: TaskStatus.pending);
      final t2 = board.all().firstWhere((t) => t.meetingId == id && t.item.taskStatus != TaskStatus.done);
      board.update(t2, ownerKey: 'person:${p.id}', ownerLabel: p.displayName, due: DueDate(originalExpression: '(fijada)', proposedIso: '2020-01-10', confirmed: true));
      final updated = board.all().firstWhere((t) => t.item.id == t2.item.id);
      expect(updated.ownerPersonId, p.id);
      expect(updated.isOverdue, isTrue);
      // Otra reunión con la misma persona ve las pendientes.
      final next = Meeting(id: const Uuid().v4(), title: 'Seguimiento', scheduledAt: DateTime.now().millisecondsSinceEpoch);
      s.repo.saveMeeting(next);
      s.repo.setParticipants(next.id, [p.id]);
      final pending = board.pendingFor({p.id}, excludeMeetingId: next.id);
      expect(pending.first.item.id, t2.item.id, reason: 'primero las que tienen a la persona como responsable');
      expect(pending.every((t) => t.item.taskStatus != TaskStatus.done), isTrue);
    });

    test('fotos cifradas: minuta con imagen y DOCX con la foto incrustada', () async {
      final id = createDemoMeeting(s);
      final ph = await s.addPhoto(id, _png(3000, 1500), atMs: 20000, source: 'file', caption: 'Pizarra con el cronograma');
      expect(ph.width, 2000, reason: 'se reduce a 2000 px como máximo');
      final asset = s.repo.asset(ph.assetId)!;
      expect(asset.encrypted, isTrue);
      final raw = File('${s.store.root.path}/${asset.relativePath}').readAsBytesSync();
      expect(raw.sublist(0, 3), isNot(equals([0xFF, 0xD8, 0xFF])), reason: 'en disco no debe verse un JPEG en claro');
      final plain = await s.photoBytes(ph);
      expect(plain.sublist(0, 3), equals([0xFF, 0xD8, 0xFF]));
      final r = await buildMinuteSmart(s, id, MinuteConfig());
      final imgItem = r.doc.ofType(ItemType.image).single;
      expect(imgItem.attachmentId, ph.id);
      expect(imgItem.text, 'Pizarra con el cronograma');
      expect(r.doc.section('images'), isNotNull);
      for (final t in s.repo.templates()) {
        final bytes = await s.store.read(s.repo.asset(t.assetId)!);
        final data = minuteToTemplateData(r.doc, versionNumber: 1, approved: false, photos: [ImageData(plain, ph.width, ph.height, extension: 'jpeg', caption: imgItem.text)]);
        final out = DocxTemplateEngine().render(bytes, data);
        final insp = inspectTemplate(out.bytes);
        expect(insp.fields, isEmpty);
        expect(insp.images, isEmpty, reason: '{{%fotos}} debe reemplazarse en ${t.name}');
        final zip = ZipDecoder().decodeBytes(out.bytes);
        expect(zip.files.any((f) => f.name.startsWith('word/media/') && f.name.endsWith('.jpeg')), isTrue);
        final docXml = utf8.decode(zip.findFile('word/document.xml')!.content);
        expect(docXml, contains('Pizarra con el cronograma'));
        expect(utf8.decode(zip.findFile('[Content_Types].xml')!.content), contains('image/jpeg'));
      }
      s.deletePhoto(ph.id);
      expect(s.repo.photos(id), isEmpty);
      expect(s.repo.asset(ph.assetId), isNull);
    });

    test('sin modelo de lenguaje instalado se usa el motor por reglas', () async {
      final id = createDemoMeeting(s);
      final r = await buildMinuteSmart(s, id, MinuteConfig());
      expect(r.doc.generator, 'rules-es-1');
      expect(await s.llm.installedSelected(), isNull);
    });

    testWidgets('navegación v2: Preguntar, Tareas y Notas y fotos', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 900));
      final state = AppState(s);
      await tester.pumpWidget(MaterialApp(builder: (c, child) => AppScope(state: state, child: child!), home: const Shell()));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Preguntar').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).first, 'proveedor de paneles');
      await tester.tap(find.text('Sólo buscar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Fragmentos encontrados'), findsOneWidget);
      await tester.tap(find.text('Tareas').first);
      await tester.pumpAndSettle();
      expect(find.text('Tareas de todas las reuniones'), findsOneWidget);
      await tester.tap(find.text('Todas'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Ver como tablero'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Completada'), findsWidgets);
    });
  });

  test('migración: una base v1 existente pasa a v2 sin perder datos', () {
    final tmp = Directory.systemTemp.createTempSync('minutas_mig');
    final path = '${tmp.path}/v1.db';
    // Simula una base creada por la v1 (sólo la primera migración).
    final raw = AppDatabase.inMemory(); // asegura que el motor carga
    raw.close();
    final db1 = AppDatabase.open(path);
    db1.db.execute('DROP TABLE photos');
    db1.db.execute('DROP TABLE search_index');
    db1.db.execute('PRAGMA user_version = 1');
    db1.insert('meetings', {'id': 'm1', 'title': 'Vieja', 'scheduled_at': 0, 'status': 'recorded', 'created_at': 0, 'updated_at': 0});
    db1.close();
    final db2 = AppDatabase.open(path);
    expect(db2.userVersion, schemaVersion);
    expect(db2.query('SELECT title FROM meetings').single['title'], 'Vieja');
    expect(db2.query("SELECT name FROM sqlite_master WHERE name IN ('photos','search_index')").length, 2);
    db2.close();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows
    }
  });
}
