import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/minutes/date_interpreter.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/minutes/minute_editing.dart';
import 'package:minutas/core/minutes/minutes_engine.dart';

List<ResolvedSegment> sampleSegments({String carlosKey = 'person:carlos', String carlosLabel = 'Carlos'}) {
  var t = 0;
  ResolvedSegment s(String id, String key, String label, String text, {bool known = true}) {
    final seg = ResolvedSegment(id: id, startMs: t, endMs: t + 5000, text: text, speakerKey: key, speakerLabel: label, isKnownSpeaker: known && !key.startsWith('cluster:'));
    t += 6000;
    return seg;
  }

  return [
    s('s1', 'person:ana', 'Ana', 'Buenos días a todos. El objetivo de hoy es revisar el presupuesto del proyecto de torres para el primer trimestre.'),
    s('s2', carlosKey, carlosLabel, 'Propongo que adelantemos la compra de los paneles solares, porque el proveedor aumenta los precios en marzo.'),
    s('s3', 'person:lucia', 'Lucía', 'No estoy de acuerdo con adelantar toda la compra. Prefiero comprar la mitad ahora y evaluar el resto en febrero.'),
    s('s4', 'cluster:c4', 'Participante 4', 'Desde logística podemos recibir el material la semana próxima sin problema.', known: false),
    s('s5', 'person:ana', 'Ana', 'Entonces decidimos comprar el cincuenta por ciento de los paneles este mes.'),
    s('s6', carlosKey, carlosLabel, 'Yo me encargo de pedir la cotización actualizada al proveedor antes del viernes.'),
    s('s7', 'person:lucia', 'Lucía', 'Queda pendiente definir quién aprueba la segunda compra.'),
    s('s8', 'person:ana', 'Ana', 'Hay que avisar al área de finanzas.'),
    s('s9', 'cluster:c4', 'Participante 4', '¿Quién firma la orden de compra?', known: false),
  ];
}

MeetingContext ctx(List<ResolvedSegment> segs) => MeetingContext(
      title: 'Presupuesto torres',
      date: DateTime(2026, 12, 16), // miércoles
      segments: segs,
      transcriptVersion: 1,
      knownNames: {'carlos': 'person:carlos', 'ana': 'person:ana'},
    );

void main() {
  final gen = RuleBasedMinutesGenerator();

  test('propuestas y desacuerdos no se convierten en decisiones', () {
    final doc = gen.generate(ctx(sampleSegments()), MinuteConfig());
    final decisions = doc.ofType(ItemType.decision).toList();
    expect(decisions.length, 1);
    expect(decisions.single.text, contains('decidimos comprar el cincuenta'));
    expect(doc.ofType(ItemType.proposal).any((i) => i.text.contains('Propongo')), isTrue);
    expect(doc.ofType(ItemType.disagreement).any((i) => i.text.contains('No estoy de acuerdo')), isTrue);
    expect(decisions.any((d) => d.text.contains('Propongo') || d.text.contains('No estoy')), isFalse);
  });

  test('frases condicionales o interrogativas no son decisiones', () {
    expect(gen.classify('Si decidimos comprar, avisamos.'), isNot(ItemType.decision));
    expect(gen.classify('¿Acordamos entonces la fecha?'), ItemType.openQuestion);
    expect(gen.classify('Todavía no acordamos el monto.'), isNot(ItemType.decision));
    // Transcripción sin signos de pregunta y compromisos con otros verbos.
    expect(gen.classify('Quién puede hacer el estudio y cuánto cuesta.'), ItemType.openQuestion);
    expect(gen.classify('Me comprometo a enviar el pedido mañana.'), ItemType.actionItem);
    expect(gen.classify('Yo voy a contactar a dos consultoras antes del 15 de enero.'), ItemType.actionItem);
  });

  test('responsables y plazos sólo cuando hay evidencia; resto Sin asignar', () {
    final doc = gen.generate(ctx(sampleSegments()), MinuteConfig());
    final tasks = doc.ofType(ItemType.actionItem).toList();
    final cot = tasks.firstWhere((t) => t.text.contains('cotización'));
    expect(cot.ownerLabel, 'Carlos');
    expect(cot.due!.originalExpression.toLowerCase(), 'antes del viernes');
    expect(cot.due!.proposedIso, '2026-12-18');
    expect(cot.due!.confirmed, isFalse);
    final avisar = tasks.firstWhere((t) => t.text.contains('finanzas'));
    expect(avisar.ownerLabel, unassigned);
    expect(avisar.due, isNull);
  });

  test('cada elemento sustantivo tiene evidencia con marcas temporales', () {
    final doc = gen.generate(ctx(sampleSegments()), MinuteConfig());
    for (final i in doc.items.where((i) => i.type != ItemType.topic && i.origin == 'model')) {
      expect(i.evidence, isNotEmpty, reason: i.text);
      expect(i.evidence.first.endMs, greaterThan(i.evidence.first.startMs));
    }
    expect(doc.section('summary')!.body, contains('no es una cita'));
  });

  test('estructuras por tema, por participante y mixta con distintos niveles de detalle', () {
    for (final st in MinuteStructure.values) {
      for (final d in DetailLevel.values) {
        final doc = gen.generate(ctx(sampleSegments()), MinuteConfig(structure: st, detail: d));
        expect(doc.sections.first.key, 'summary');
        expect(doc.section('decisions')!.itemIds.length, 1);
        if (st == MinuteStructure.byParticipant) {
          expect(doc.sections.where((s) => s.key.startsWith('speaker:')).length, 4);
        }
        final roundTrip = MinuteDocument.decode(doc.encode());
        expect(roundTrip.items.length, doc.items.length);
      }
    }
    final brief = gen.generate(ctx(sampleSegments()), MinuteConfig(detail: DetailLevel.veryBrief));
    final exhaustive = gen.generate(ctx(sampleSegments()), MinuteConfig(detail: DetailLevel.exhaustive));
    expect(exhaustive.ofType(ItemType.contribution).length, greaterThan(brief.ofType(ItemType.contribution).length));
  });

  test('regenerar no sobrescribe silenciosamente secciones editadas ni bloqueadas', () {
    final v1 = gen.generate(ctx(sampleSegments()), MinuteConfig());
    final decisions = v1.section('decisions')!;
    decisions.body = 'Texto escrito por el usuario';
    decisions.userEdited = true;
    final actions = v1.section('actions')!..locked = true;
    final lockedIds = [...actions.itemIds];
    final v2fresh = gen.generate(ctx(sampleSegments()), MinuteConfig(detail: DetailLevel.detailed));
    final merged = mergeRegeneration(v1, v2fresh);
    expect(merged.document.section('decisions')!.body, 'Texto escrito por el usuario');
    expect(merged.pending.map((p) => p.sectionKey), contains('decisions'));
    expect(merged.pending.first.diff.any((l) => l.op == DiffOp.delete && l.text.contains('Texto escrito por el usuario')), isTrue);
    expect(merged.document.section('actions')!.itemIds, lockedIds);
    for (final id in lockedIds) {
      expect(merged.document.item(id), isNotNull);
    }
    acceptReplacement(merged.document, v2fresh, merged.pending.first);
    expect(merged.document.section('decisions')!.body, isEmpty);
  });

  test('corregir una atribución actualiza minuta y marca revisión', () {
    final doc = gen.generate(ctx(sampleSegments(carlosKey: 'cluster:c2', carlosLabel: 'Participante 2')), MinuteConfig());
    final task = doc.ofType(ItemType.actionItem).firstWhere((t) => t.text.contains('cotización'));
    expect(task.ownerLabel, 'Participante 2');
    expect(task.needsReview, isTrue);
    // El usuario identifica el cluster c2 como Carlos.
    final corrected = sampleSegments();
    final n = refreshAgainstSources(doc, corrected);
    expect(n, greaterThan(0));
    final t2 = doc.item(task.id)!;
    expect(t2.ownerLabel, 'Carlos');
    expect(t2.speakerKeys, ['person:carlos']);
    expect(t2.reviewReason, contains('atribución'));
    expect(doc.speakers.any((s) => s.label == 'Participante 2'), isFalse);
  });

  test('editar el texto de origen marca el elemento para revisión', () {
    final doc = gen.generate(ctx(sampleSegments()), MinuteConfig());
    final segs = sampleSegments();
    final edited = segs.map((s) => s.id == 's5'
        ? ResolvedSegment(id: s.id, startMs: s.startMs, endMs: s.endMs, text: 'Entonces decidimos comprar el 40% de los paneles.', speakerKey: s.speakerKey, speakerLabel: s.speakerLabel, isKnownSpeaker: true)
        : s).toList();
    refreshAgainstSources(doc, edited);
    expect(doc.ofType(ItemType.decision).single.needsReview, isTrue);
  });

  test('fechas relativas conservan la expresión original', () {
    final ref = DateTime(2026, 12, 16);
    expect(interpretDueDate('lo mando mañana', ref)!.proposedIso, '2026-12-17');
    expect(interpretDueDate('para el 15 de marzo', ref)!.proposedIso, '2027-03-15');
    expect(interpretDueDate('a fin de mes', ref)!.proposedIso, '2026-12-31');
    expect(interpretDueDate('sin ninguna fecha', ref), isNull);
  });
}
