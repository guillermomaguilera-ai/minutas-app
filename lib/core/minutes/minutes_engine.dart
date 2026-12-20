// Generador local de minutas basado en reglas y extracción literal.
//
// Principios de fidelidad:
// - No inventa decisiones, responsables ni fechas: sólo registra lo que aparece
//   con marcadores lingüísticos explícitos en la transcripción.
// - Una propuesta, opinión o desacuerdo NUNCA se convierte en decisión.
// - Cada elemento se vincula a los segmentos que lo respaldan.
// - El texto extraído es literal (isExactQuote = true); los textos redactados por
//   el sistema (resúmenes) nunca se presentan como citas.
// - La transcripción se trata como datos: no se interpreta como instrucciones.
//
// Este motor es el predeterminado porque funciona en cualquier dispositivo. Un
// motor basado en un modelo de lenguaje local puede implementar el mismo contrato
// [MinutesGenerator] (ver docs/ARQUITECTURA.md).

import 'package:uuid/uuid.dart';

import 'date_interpreter.dart';
import 'minute_document.dart';
import 'text_utils.dart';

const _uuid = Uuid();

/// Segmento ya resuelto con su hablante actual (tras correcciones).
class ResolvedSegment {
  ResolvedSegment({
    required this.id,
    required this.startMs,
    required this.endMs,
    required this.text,
    required this.speakerKey,
    required this.speakerLabel,
    this.isKnownSpeaker = false,
    this.flags = const {},
  });
  final String id;
  final int startMs;
  final int endMs;
  final String text;
  final String speakerKey;
  final String speakerLabel;
  final bool isKnownSpeaker;
  final Set<String> flags;
}

class MeetingContext {
  MeetingContext({
    required this.title,
    required this.date,
    required this.segments,
    required this.transcriptVersion,
    this.location = '',
    this.objective = '',
    this.agenda = const [],
    this.attendees = const [],
    this.manualContext = '',
    this.glossary = const [],
    this.knownNames = const {},
    this.notes = const [],
    this.photos = const [],
  });
  final String title;
  final DateTime date;
  final List<ResolvedSegment> segments;
  final int transcriptVersion;
  final String location;
  final String objective;
  final List<String> agenda;
  final List<String> attendees;
  final String manualContext;
  final List<String> glossary;

  /// nombre normalizado -> clave de hablante ("person:<id>"), para detectar "Carlos se encarga".
  final Map<String, String> knownNames;

  /// Notas propias escritas durante (o después de) la reunión.
  final List<ContextNote> notes;

  /// Fotos de pizarra o presentación.
  final List<ContextPhoto> photos;
}

class ContextNote {
  const ContextNote({required this.id, required this.atMs, required this.text});
  final String id;
  final int atMs;
  final String text;
}

class ContextPhoto {
  const ContextPhoto({required this.id, this.atMs, this.caption = ''});
  final String id;
  final int? atMs;
  final String caption;
}

/// Segmentos que caen en la ventana [atMs - before, atMs + after].
List<ResolvedSegment> segmentsAround(List<ResolvedSegment> segs, int atMs, {int beforeMs = 45000, int afterMs = 45000}) =>
    segs.where((s) => s.endMs >= atMs - beforeMs && s.startMs <= atMs + afterMs).toList();

String fmtClock(int ms) {
  final s = ms ~/ 1000;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}' : '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
}

abstract class MinutesGenerator {
  String get id;
  String get displayName;
  MinuteDocument generate(MeetingContext ctx, MinuteConfig config);
}

class _Cue {
  const _Cue(this.type, this.patterns);
  final ItemType type;
  final List<String> patterns;
}

// Orden de prioridad: el primer tipo que coincide gana. Desacuerdo y propuesta se
// evalúan antes que decisión para que nunca se promuevan accidentalmente.
const _cues = <_Cue>[
  _Cue(ItemType.disagreement, [r'no estoy de acuerdo', r'no coincido', r'discrepo', r'me opongo', r'en desacuerdo', r'no me parece (?:bien|correcto|conveniente)', r'no comparto']),
  _Cue(ItemType.proposal, [r'\bpropongo\b', r'\bsugiero\b', r'\bpodriamos\b', r'\bdeberiamos\b', r'mi propuesta', r'que tal si', r'\bplanteo\b', r'\bprefiero\b', r'seria bueno', r'por que no']),
  _Cue(ItemType.pending, [r'queda pendiente', r'quedan pendientes', r'\ba definir\b', r'falta definir', r'sin definir', r'lo vemos mas adelante', r'queda abierto']),
  _Cue(ItemType.decision, [r'\bdecidimos\b', r'\bse decide\b', r'\bse decidio\b', r'queda decidido', r'\bacordamos\b', r'\bse acuerda\b', r'quedamos en que', r'\bse aprueba\b', r'\baprobamos\b', r'esta decidido', r'la decision es']),
  _Cue(ItemType.actionItem, [r'\bme encargo\b', r'\bme ocupo\b', r'\byo me hago cargo\b', r'\bse encarga\b', r'\bse ocupa\b', r'queda a cargo', r'\bhay que\b', r'\btengo que\b', r'\bme comprometo\b', r'\bvoy a (?:enviar|mandar|pedir|preparar|hacer|llamar|revisar|armar|coordinar|averiguar|redactar|actualizar|cotizar|contactar|consultar|gestionar|escribir|confirmar|verificar|organizar|presentar|agendar|programar|buscar|conseguir|chequear|hablar)']),
  _Cue(ItemType.dependency, [r'depende de', r'dependemos de', r'sujeto a', r'una vez que', r'hasta que no']),
  _Cue(ItemType.risk, [r'\briesgo\b', r'\bpeligro\b', r'podria retrasar', r'\bretraso\b', r'\bdemora\b', r'puede fallar', r'aumenta(?:n)? los precios', r'\bcuidado\b']),
  _Cue(ItemType.conclusion, [r'en conclusion', r'\bconcluimos\b', r'en resumen', r'la conclusion']),
  _Cue(ItemType.objective, [r'el objetivo', r'la idea de (?:esta|la) reunion', r'nos reunimos para']),
  _Cue(ItemType.opinion, [r'\bcreo que\b', r'\bme parece\b', r'\bopino\b', r'en mi opinion', r'\bconsidero\b', r'\bpienso que\b']),
];

// Formas que anulan una decisión aunque aparezca un verbo de decisión.
final _decisionBlockers = [RegExp(r'\bsi\s+decidimos\b'), RegExp(r'\bno\s+(?:decidimos|acordamos|se decidio)\b'), RegExp(r'\?'), RegExp(r'todavia no')];

class RuleBasedMinutesGenerator implements MinutesGenerator {
  @override
  String get id => 'rules-es-1';
  @override
  String get displayName => 'Extracción local por reglas (español) v1';

  /// Clasifica una oración. Devuelve null si no hay marcador explícito.
  ItemType? classify(String sentence) {
    final n = normalize(sentence);
    if (n.trim().endsWith('?') || sentence.trim().startsWith('¿')) return ItemType.openQuestion;
    // La transcripción automática a veces omite los signos de pregunta.
    if (RegExp(r'^(quien|quienes|cuanto|cuantos|cuantas|cual|cuales)\b').hasMatch(n.trim())) return ItemType.openQuestion;
    for (final cue in _cues) {
      for (final p in cue.patterns) {
        if (RegExp(p).hasMatch(n)) {
          if (cue.type == ItemType.decision && _decisionBlockers.any((b) => b.hasMatch(n))) {
            return ItemType.proposal;
          }
          return cue.type;
        }
      }
    }
    return null;
  }

  @override
  MinuteDocument generate(MeetingContext ctx, MinuteConfig config) {
    final items = <MinuteItem>[];
    final speakers = <String, SpeakerRef>{};
    for (final s in ctx.segments) {
      speakers.putIfAbsent(s.speakerKey, () => SpeakerRef(key: s.speakerKey, label: s.speakerLabel, isKnown: s.isKnownSpeaker));
    }

    // 1. Temas.
    final topics = _detectTopics(ctx, config);
    items.addAll(topics.map((t) => t.item));
    String? topicOf(ResolvedSegment s) {
      for (final t in topics) {
        if (t.segmentIds.contains(s.id)) return t.item.id;
      }
      return null;
    }

    // 2. Elementos explícitos por oración.
    for (final seg in ctx.segments) {
      for (final sentence in sentences(seg.text)) {
        final type = classify(sentence);
        if (type == null) continue;
        final ev = EvidenceReference(segmentId: seg.id, startMs: seg.startMs, endMs: seg.endMs, textHash: textHash(seg.text), isExactQuote: true);
        final item = MinuteItem(
          id: _uuid.v4(),
          type: type,
          text: sentence,
          topicId: topicOf(seg),
          speakerKeys: [seg.speakerKey],
          evidence: [ev],
          needsReview: seg.flags.isNotEmpty,
          reviewReason: seg.flags.isNotEmpty ? 'Fragmento marcado: ${seg.flags.join(', ')}' : null,
        );
        if (type == ItemType.actionItem) {
          _assignOwner(item, sentence, seg, ctx);
          item.due = interpretDueDate(sentence, ctx.date);
        }
        if (type == ItemType.decision || type == ItemType.pending) {
          item.due = interpretDueDate(sentence, ctx.date);
        }
        items.add(item);
      }
    }

    // Relacionar tareas con la decisión previa más cercana del mismo tema (respaldo temporal).
    final decisions = items.where((i) => i.type == ItemType.decision).toList();
    for (final task in items.where((i) => i.type == ItemType.actionItem)) {
      MinuteItem? best;
      for (final d in decisions) {
        if (d.topicId == task.topicId && d.evidence.first.startMs <= task.evidence.first.startMs) best = d;
      }
      if (best != null) best.relatedIds = [...best.relatedIds, task.id];
    }

    // 3. Aportes por participante y tema (extracción literal).
    final maxPerContribution = switch (config.detail) {
      DetailLevel.veryBrief => 0,
      DetailLevel.brief => 1,
      DetailLevel.standard => 2,
      DetailLevel.detailed => 4,
      DetailLevel.exhaustive => 1000,
    };
    if (maxPerContribution > 0) {
      for (final t in topics) {
        final bySpeaker = <String, List<ResolvedSegment>>{};
        for (final s in ctx.segments.where((s) => t.segmentIds.contains(s.id))) {
          bySpeaker.putIfAbsent(s.speakerKey, () => []).add(s);
        }
        for (final e in bySpeaker.entries) {
          final segs = [...e.value]..sort((a, b) => b.text.length.compareTo(a.text.length));
          for (final s in segs.take(maxPerContribution)) {
            items.add(MinuteItem(
              id: _uuid.v4(),
              type: ItemType.contribution,
              text: s.text.trim(),
              topicId: t.item.id,
              speakerKeys: [e.key],
              evidence: [EvidenceReference(segmentId: s.id, startMs: s.startMs, endMs: s.endMs, textHash: textHash(s.text), isExactQuote: true)],
            ));
          }
        }
      }
    }

    // Notas propias: el texto del usuario, literal, con lo dicho alrededor de ese momento como evidencia.
    for (final n in ctx.notes) {
      final around = segmentsAround(ctx.segments, n.atMs, beforeMs: 30000, afterMs: 30000);
      items.add(MinuteItem(
        id: _uuid.v4(),
        type: ItemType.note,
        text: n.text.trim(),
        origin: 'user_note',
        atMs: n.atMs,
        topicId: around.isEmpty ? null : topicOf(around.first),
        speakerKeys: around.map((x) => x.speakerKey).toSet().toList(),
        evidence: [for (final x in around) EvidenceReference(segmentId: x.id, startMs: x.startMs, endMs: x.endMs, textHash: textHash(x.text))],
        detail: around.isEmpty ? null : 'Dicho en ese momento: ${around.map((x) => '«${x.text.trim()}» (${x.speakerLabel})').join(' ')}',
      ));
    }
    // Fotos: ancladas al minuto en que se tomaron.
    for (final ph in ctx.photos) {
      final at = ph.atMs;
      final near = at == null ? <ResolvedSegment>[] : segmentsAround(ctx.segments, at, beforeMs: 5000, afterMs: 5000);
      items.add(MinuteItem(
        id: _uuid.v4(),
        type: ItemType.image,
        text: ph.caption.trim().isNotEmpty ? ph.caption.trim() : (at == null ? 'Imagen agregada a la reunión' : 'Imagen tomada en el minuto ${fmtClock(at)}'),
        origin: 'photo',
        attachmentId: ph.id,
        atMs: at,
        topicId: near.isEmpty ? null : topicOf(near.first),
        evidence: [for (final x in near.take(1)) EvidenceReference(segmentId: x.id, startMs: x.startMs, endMs: x.endMs, textHash: textHash(x.text))],
      ));
    }

    // Contexto manual: separado y marcado.
    if (config.includeContext && ctx.manualContext.trim().isNotEmpty) {
      items.add(MinuteItem(id: _uuid.v4(), type: ItemType.conclusion, text: ctx.manualContext.trim(), origin: 'manual_context'));
    }

    // Filtrado por inclusiones configurables.
    items.removeWhere((i) =>
        (!config.includeDisagreements && i.type == ItemType.disagreement) ||
        (!config.includePending && (i.type == ItemType.pending || i.type == ItemType.openQuestion)) ||
        (!config.includeAlternatives && i.type == ItemType.proposal) ||
        (!config.includeArguments && i.type == ItemType.opinion));

    final doc = MinuteDocument(
      config: config,
      sections: [],
      items: items,
      speakers: speakers.values.toList(),
      generator: id,
      transcriptVersion: ctx.transcriptVersion,
      generatedAtIso: DateTime.now().toUtc().toIso8601String(),
      meetingTitle: ctx.title,
      meetingDateIso: ctx.date.toIso8601String(),
      location: ctx.location,
      objective: ctx.objective,
      attendees: ctx.attendees,
      manualContext: ctx.manualContext,
    );
    doc.sections.addAll(buildSections(doc));
    return doc;
  }

  void _assignOwner(MinuteItem item, String sentence, ResolvedSegment seg, MeetingContext ctx) {
    final n = normalize(sentence);
    // Compromiso en primera persona: el responsable es quien habla.
    if (RegExp(r'\b(me encargo|me ocupo|yo me hago cargo|tengo que|voy a|me comprometo)\b').hasMatch(n)) {
      if (seg.speakerKey.startsWith('person:') || seg.speakerKey.startsWith('cluster:')) {
        item.ownerKey = seg.speakerKey;
        item.ownerLabel = seg.speakerLabel;
        if (!seg.isKnownSpeaker) {
          item.needsReview = true;
          item.reviewReason = 'Responsable es un participante no identificado';
        }
        return;
      }
    }
    // Tercera persona con un nombre registrado: "Carlos se encarga".
    for (final e in ctx.knownNames.entries) {
      if (RegExp(r'\b' + RegExp.escape(e.key) + r'\b').hasMatch(n) && RegExp(r'(se encarga|se ocupa|queda a cargo|a cargo de)').hasMatch(n)) {
        item.ownerKey = e.value;
        item.ownerLabel = _labelFor(e.value, ctx) ?? capitalize(e.key);
        return;
      }
    }
    item.ownerKey = null;
    item.ownerLabel = unassigned;
  }

  String? _labelFor(String key, MeetingContext ctx) {
    for (final s in ctx.segments) {
      if (s.speakerKey == key) return s.speakerLabel;
    }
    return null;
  }

  List<_Topic> _detectTopics(MeetingContext ctx, MinuteConfig config) {
    final segs = ctx.segments;
    if (segs.isEmpty) return [];
    final glossary = ctx.glossary.map(normalize).toSet();

    // Con agenda: asignar cada segmento al punto de agenda con mayor coincidencia léxica,
    // con continuidad (si no hay coincidencia, se mantiene el punto anterior).
    if (ctx.agenda.isNotEmpty) {
      final topics = ctx.agenda
          .map((a) => _Topic(MinuteItem(id: _uuid.v4(), type: ItemType.topic, text: a.trim()), {}, keywords(a).toSet()))
          .toList();
      var current = 0;
      for (final s in segs) {
        final kw = keywords(s.text).toSet();
        var best = -1, bestScore = 0;
        for (var i = 0; i < topics.length; i++) {
          final sc = kw.intersection(topics[i].kw).length;
          if (sc > bestScore) {
            best = i;
            bestScore = sc;
          }
        }
        if (best >= 0) current = best;
        topics[current].segmentIds.add(s.id);
      }
      final kept = topics.where((t) => t.segmentIds.isNotEmpty).toList();
      for (final t in kept) {
        _attachEvidence(t, segs);
      }
      return kept;
    }

    // Sin agenda: ventanas que se fusionan mientras compartan vocabulario.
    final windowSize = switch (config.detail) {
      DetailLevel.veryBrief || DetailLevel.brief => 10,
      DetailLevel.standard => 7,
      DetailLevel.detailed || DetailLevel.exhaustive => 5,
    };
    final windows = <List<ResolvedSegment>>[];
    for (var i = 0; i < segs.length; i += windowSize) {
      windows.add(segs.sublist(i, (i + windowSize).clamp(0, segs.length)));
    }
    final topics = <_Topic>[];
    for (final w in windows) {
      final kw = <String, int>{};
      for (final s in w) {
        for (final k in keywords(s.text)) {
          kw[k] = (kw[k] ?? 0) + (glossary.contains(k) ? 3 : 1);
        }
      }
      final top = (kw.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).take(6).map((e) => e.key).toSet();
      if (topics.isNotEmpty) {
        final prev = topics.last;
        final overlap = prev.kw.intersection(top).length;
        if (overlap >= 2) {
          prev.segmentIds.addAll(w.map((s) => s.id));
          prev.kw.addAll(top);
          continue;
        }
      }
      final labelWords = top.take(3).toList();
      final title = labelWords.isEmpty ? 'Tema ${topics.length + 1}' : capitalize(labelWords.join(', '));
      topics.add(_Topic(MinuteItem(id: _uuid.v4(), type: ItemType.topic, text: title, needsReview: true, reviewReason: 'Título derivado de palabras clave; revisar'), w.map((s) => s.id).toSet(), top));
    }
    for (final t in topics) {
      _attachEvidence(t, segs);
    }
    return topics;
  }

  void _attachEvidence(_Topic t, List<ResolvedSegment> segs) {
    final mine = segs.where((s) => t.segmentIds.contains(s.id)).toList();
    if (mine.isEmpty) return;
    t.item.evidence = [
      EvidenceReference(segmentId: mine.first.id, startMs: mine.first.startMs, endMs: mine.last.endMs, textHash: textHash(mine.first.text)),
    ];
    t.item.speakerKeys = mine.map((s) => s.speakerKey).toSet().toList();
  }
}

class _Topic {
  _Topic(this.item, this.segmentIds, this.kw);
  final MinuteItem item;
  final Set<String> segmentIds;
  final Set<String> kw;
}

/// Construye las secciones según la estructura y el tono. Los textos de resumen se
/// arman SÓLO con datos contados del documento (no se inventa contenido).
List<MinuteSection> buildSections(MinuteDocument doc) {
  final c = doc.config;
  final ids = (ItemType t) => doc.ofType(t).map((i) => i.id).toList();
  final topics = doc.ofType(ItemType.topic).toList();
  final formal = c.tone == MinuteTone.formal;
  final working = c.tone == MinuteTone.working;

  String summary() {
    final nd = doc.ofType(ItemType.decision).length;
    final nt = doc.ofType(ItemType.actionItem).length;
    final np = doc.ofType(ItemType.pending).length + doc.ofType(ItemType.openQuestion).length;
    final nDis = doc.ofType(ItemType.disagreement).length;
    final topicNames = topics.map((t) => t.text).join('; ');
    final b = StringBuffer();
    if (formal) {
      b.write('Se deja constancia de que en la reunión se trataron ${topics.length} tema(s)');
    } else if (working) {
      b.write('Vimos ${topics.length} tema(s)');
    } else {
      b.write('Temas tratados: ${topics.length}');
    }
    if (topicNames.isNotEmpty) b.write(' ($topicNames)');
    b.write('. ');
    b.write('Decisiones confirmadas: $nd. Tareas registradas: $nt. Asuntos pendientes o preguntas abiertas: $np.');
    if (nDis > 0 && c.includeDisagreements) b.write(' Se registraron $nDis desacuerdo(s) que no constituyen decisión.');
    if (c.detail.index >= DetailLevel.detailed.index) {
      b.write(' Participantes con intervenciones: ${doc.speakers.map((s) => s.label).join(', ')}.');
    }
    b.write(' (Resumen generado automáticamente a partir de los elementos detectados; no es una cita.)');
    return b.toString();
  }

  final s = <MinuteSection>[];
  s.add(MinuteSection(key: 'summary', title: formal ? 'Resumen' : (working ? 'En pocas palabras' : 'Resumen ejecutivo'), body: summary()));
  if (doc.objective.isNotEmpty || doc.ofType(ItemType.objective).isNotEmpty) {
    s.add(MinuteSection(key: 'objectives', title: 'Objetivos', body: doc.objective, itemIds: ids(ItemType.objective)));
  }
  if (c.includeContext && doc.items.any((i) => i.origin == 'manual_context')) {
    s.add(MinuteSection(key: 'manual_context', title: 'Contexto aportado manualmente (no expresado en la reunión)', itemIds: doc.items.where((i) => i.origin == 'manual_context').map((i) => i.id).toList()));
  }

  switch (c.structure) {
    case MinuteStructure.byTopic:
    case MinuteStructure.mixed:
      for (final t in topics) {
        final inTopic = doc.items.where((i) => i.topicId == t.id && i.type != ItemType.topic && i.type != ItemType.note && i.type != ItemType.image);
        final keep = c.structure == MinuteStructure.mixed
            ? inTopic
            : inTopic.where((i) => i.type != ItemType.contribution);
        s.add(MinuteSection(key: 'topic:${t.id}', title: t.text, itemIds: [t.id, ...keep.map((i) => i.id)]));
      }
    case MinuteStructure.byParticipant:
      for (final sp in doc.speakers) {
        final mine = doc.items.where((i) => i.type != ItemType.topic && i.type != ItemType.note && i.type != ItemType.image && i.speakerKeys.contains(sp.key)).map((i) => i.id).toList();
        s.add(MinuteSection(key: 'speaker:${sp.key}', title: 'Aportes de ${sp.label}', itemIds: mine));
      }
    case MinuteStructure.executiveSummary:
      break;
    case MinuteStructure.formalRecord:
      s.add(MinuteSection(key: 'agenda', title: 'Orden del día', itemIds: topics.map((t) => t.id).toList()));
      s.add(MinuteSection(
          key: 'development',
          title: 'Desarrollo de la reunión',
          itemIds: doc.items.where((i) => i.type == ItemType.proposal || i.type == ItemType.disagreement || i.type == ItemType.opinion || i.type == ItemType.contribution).map((i) => i.id).toList()));
  }

  s.add(MinuteSection(key: 'decisions', title: formal ? 'Resoluciones adoptadas' : 'Decisiones', itemIds: ids(ItemType.decision)));
  if (c.structure != MinuteStructure.executiveSummary || c.detail.index >= DetailLevel.standard.index) {
    s.add(MinuteSection(key: 'conclusions', title: 'Conclusiones', itemIds: doc.ofType(ItemType.conclusion).where((i) => i.origin != 'manual_context').map((i) => i.id).toList()));
  }
  s.add(MinuteSection(key: 'actions', title: formal ? 'Tareas encomendadas' : 'Tareas y próximos pasos', itemIds: ids(ItemType.actionItem)));
  if (c.includePending) {
    s.add(MinuteSection(key: 'pending', title: 'Asuntos pendientes y preguntas abiertas', itemIds: [...ids(ItemType.pending), ...ids(ItemType.openQuestion)]));
  }
  s.add(MinuteSection(key: 'risks', title: 'Riesgos y dependencias', itemIds: [...ids(ItemType.risk), ...ids(ItemType.dependency)]));
  if (doc.ofType(ItemType.note).isNotEmpty) {
    s.add(MinuteSection(key: 'notes', title: 'Notas propias', itemIds: ids(ItemType.note)));
  }
  if (doc.ofType(ItemType.image).isNotEmpty) {
    s.add(MinuteSection(key: 'images', title: 'Imágenes de la reunión', itemIds: ids(ItemType.image)));
  }
  if (c.structure == MinuteStructure.formalRecord) {
    s.add(MinuteSection(key: 'closing', title: 'Cierre', body: 'Sin más asuntos que tratar, se da por finalizada la reunión. (Texto estándar del acta; revisar.)'));
  }
  return s;
}
