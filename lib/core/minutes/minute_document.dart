// Documento estructurado de minuta. TODAS las vistas (tarjetas, mapa, línea de
// tiempo, tablero, diagrama, DOCX) derivan de esta misma estructura.

import 'dart:convert';

enum MinuteStructure { byTopic, byParticipant, mixed, executiveSummary, formalRecord }

enum DetailLevel { veryBrief, brief, standard, detailed, exhaustive }

enum MinuteTone { formal, executive, working }

/// Tipo de elemento. La distinción entre propuesta, opinión, desacuerdo,
/// decisión confirmada y asunto pendiente es obligatoria.
enum ItemType {
  objective,
  topic,
  contribution,
  proposal,
  opinion,
  disagreement,
  decision,
  conclusion,
  actionItem,
  risk,
  dependency,
  openQuestion,
  pending,
  note,
  image,
}

const itemTypeLabels = {
  ItemType.objective: 'Objetivo',
  ItemType.topic: 'Tema',
  ItemType.contribution: 'Aporte',
  ItemType.proposal: 'Propuesta',
  ItemType.opinion: 'Opinión',
  ItemType.disagreement: 'Desacuerdo',
  ItemType.decision: 'Decisión confirmada',
  ItemType.conclusion: 'Conclusión',
  ItemType.actionItem: 'Tarea',
  ItemType.risk: 'Riesgo',
  ItemType.dependency: 'Dependencia',
  ItemType.openQuestion: 'Pregunta abierta',
  ItemType.pending: 'Asunto pendiente',
  ItemType.note: 'Nota propia',
  ItemType.image: 'Imagen',
};

enum TaskStatus { pending, inProgress, done }

const taskStatusLabels = {
  TaskStatus.pending: 'Pendiente',
  TaskStatus.inProgress: 'En curso',
  TaskStatus.done: 'Completada',
};

const unassigned = 'Sin asignar';
const noDate = 'Sin fecha definida';

class MinuteConfig {
  MinuteConfig({
    this.structure = MinuteStructure.mixed,
    this.detail = DetailLevel.standard,
    this.tone = MinuteTone.executive,
    this.includeContext = true,
    this.includeArguments = true,
    this.includeAlternatives = true,
    this.includeDisagreements = true,
    this.includePending = true,
  });
  MinuteStructure structure;
  DetailLevel detail;
  MinuteTone tone;
  bool includeContext;
  bool includeArguments;
  bool includeAlternatives;
  bool includeDisagreements;
  bool includePending;

  Map<String, Object?> toJson() => {
        'structure': structure.name,
        'detail': detail.name,
        'tone': tone.name,
        'includeContext': includeContext,
        'includeArguments': includeArguments,
        'includeAlternatives': includeAlternatives,
        'includeDisagreements': includeDisagreements,
        'includePending': includePending,
      };
  static MinuteConfig fromJson(Map<String, Object?> j) => MinuteConfig(
        structure: MinuteStructure.values.byName(j['structure'] as String? ?? 'mixed'),
        detail: DetailLevel.values.byName(j['detail'] as String? ?? 'standard'),
        tone: MinuteTone.values.byName(j['tone'] as String? ?? 'executive'),
        includeContext: j['includeContext'] as bool? ?? true,
        includeArguments: j['includeArguments'] as bool? ?? true,
        includeAlternatives: j['includeAlternatives'] as bool? ?? true,
        includeDisagreements: j['includeDisagreements'] as bool? ?? true,
        includePending: j['includePending'] as bool? ?? true,
      );
}

/// Referencia a la evidencia: un segmento de la transcripción y su intervalo.
class EvidenceReference {
  EvidenceReference({required this.segmentId, required this.startMs, required this.endMs, required this.textHash, this.isExactQuote = false});
  final String segmentId;
  final int startMs;
  final int endMs;

  /// Hash del texto del segmento al momento de generar: si cambia, el elemento requiere revisión.
  final String textHash;

  /// true sólo si el texto del elemento es literal. Si fue parafraseado, nunca se presenta como cita.
  final bool isExactQuote;

  Map<String, Object?> toJson() => {'segmentId': segmentId, 'startMs': startMs, 'endMs': endMs, 'textHash': textHash, 'isExactQuote': isExactQuote};
  static EvidenceReference fromJson(Map<String, Object?> j) => EvidenceReference(
        segmentId: j['segmentId'] as String,
        startMs: j['startMs'] as int,
        endMs: j['endMs'] as int,
        textHash: j['textHash'] as String,
        isExactQuote: j['isExactQuote'] as bool? ?? false,
      );
}

/// Fecha propuesta a partir de una expresión relativa ("antes del viernes").
class DueDate {
  DueDate({required this.originalExpression, this.proposedIso, this.confirmed = false});
  final String originalExpression;
  final String? proposedIso;
  bool confirmed;
  Map<String, Object?> toJson() => {'originalExpression': originalExpression, 'proposedIso': proposedIso, 'confirmed': confirmed};
  static DueDate fromJson(Map<String, Object?> j) =>
      DueDate(originalExpression: j['originalExpression'] as String, proposedIso: j['proposedIso'] as String?, confirmed: j['confirmed'] as bool? ?? false);
}

class MinuteItem {
  MinuteItem({
    required this.id,
    required this.type,
    required this.text,
    this.topicId,
    this.speakerKeys = const [],
    this.ownerKey,
    this.ownerLabel = unassigned,
    this.due,
    this.taskStatus = TaskStatus.pending,
    this.evidence = const [],
    this.origin = 'model',
    this.needsReview = false,
    this.reviewReason,
    this.relatedIds = const [],
    this.parentTopicId,
    this.detail,
    this.attachmentId,
    this.atMs,
  });
  final String id;
  ItemType type;
  String text;
  String? topicId;

  /// Claves de hablante ("person:<id>" o "cluster:<id>").
  List<String> speakerKeys;
  String? ownerKey;
  String ownerLabel;
  DueDate? due;
  TaskStatus taskStatus;
  List<EvidenceReference> evidence;

  /// 'model' (reglas) | 'llm' (redactado por la IA local) | 'manual' | 'manual_context'
  /// (contexto aportado manualmente, no dicho en la reunión) | 'user_note' | 'photo'.
  String origin;
  bool needsReview;
  String? reviewReason;

  /// Relaciones respaldadas (p. ej. decisión -> tareas que derivan de ella).
  List<String> relatedIds;

  /// Para subtemas en el mapa conceptual.
  String? parentTopicId;

  /// Texto complementario: ampliación de una nota propia (IA local) o extracto literal.
  String? detail;

  /// Foto asociada (tipo [ItemType.image]).
  String? attachmentId;

  /// Momento de la reunión al que está anclado (notas y fotos).
  int? atMs;

  Map<String, Object?> toJson() => {
        'id': id,
        'type': type.name,
        'text': text,
        'topicId': topicId,
        'speakerKeys': speakerKeys,
        'ownerKey': ownerKey,
        'ownerLabel': ownerLabel,
        'due': due?.toJson(),
        'taskStatus': taskStatus.name,
        'evidence': evidence.map((e) => e.toJson()).toList(),
        'origin': origin,
        'needsReview': needsReview,
        'reviewReason': reviewReason,
        'relatedIds': relatedIds,
        'parentTopicId': parentTopicId,
        if (detail != null) 'detail': detail,
        if (attachmentId != null) 'attachmentId': attachmentId,
        if (atMs != null) 'atMs': atMs,
      };
  static MinuteItem fromJson(Map<String, Object?> j) => MinuteItem(
        id: j['id'] as String,
        type: ItemType.values.byName(j['type'] as String),
        text: j['text'] as String,
        topicId: j['topicId'] as String?,
        speakerKeys: (j['speakerKeys'] as List? ?? const []).cast<String>(),
        ownerKey: j['ownerKey'] as String?,
        ownerLabel: j['ownerLabel'] as String? ?? unassigned,
        due: j['due'] == null ? null : DueDate.fromJson((j['due'] as Map).cast()),
        taskStatus: TaskStatus.values.byName(j['taskStatus'] as String? ?? 'pending'),
        evidence: (j['evidence'] as List? ?? const []).map((e) => EvidenceReference.fromJson((e as Map).cast())).toList(),
        origin: j['origin'] as String? ?? 'model',
        needsReview: j['needsReview'] as bool? ?? false,
        reviewReason: j['reviewReason'] as String?,
        relatedIds: (j['relatedIds'] as List? ?? const []).cast<String>(),
        parentTopicId: j['parentTopicId'] as String?,
        detail: j['detail'] as String?,
        attachmentId: j['attachmentId'] as String?,
        atMs: j['atMs'] as int?,
      );
}

/// Sección editable de la minuta.
class MinuteSection {
  MinuteSection({
    required this.key,
    required this.title,
    this.body = '',
    this.itemIds = const [],
    this.locked = false,
    this.userEdited = false,
  });
  final String key;
  String title;

  /// Texto redactado de la sección (resumen, introducción...).
  String body;
  List<String> itemIds;

  /// Bloqueada: se preserva tal cual en las regeneraciones.
  bool locked;

  /// Editada manualmente: una regeneración muestra diferencias antes de reemplazar.
  bool userEdited;

  Map<String, Object?> toJson() => {'key': key, 'title': title, 'body': body, 'itemIds': itemIds, 'locked': locked, 'userEdited': userEdited};
  static MinuteSection fromJson(Map<String, Object?> j) => MinuteSection(
        key: j['key'] as String,
        title: j['title'] as String,
        body: j['body'] as String? ?? '',
        itemIds: (j['itemIds'] as List? ?? const []).cast<String>(),
        locked: j['locked'] as bool? ?? false,
        userEdited: j['userEdited'] as bool? ?? false,
      );
}

class SpeakerRef {
  SpeakerRef({required this.key, required this.label, this.isKnown = false});
  final String key;
  final String label;
  final bool isKnown;
  Map<String, Object?> toJson() => {'key': key, 'label': label, 'isKnown': isKnown};
  static SpeakerRef fromJson(Map<String, Object?> j) => SpeakerRef(key: j['key'] as String, label: j['label'] as String, isKnown: j['isKnown'] as bool? ?? false);
}

class MinuteDocument {
  MinuteDocument({
    required this.config,
    required this.sections,
    required this.items,
    required this.speakers,
    required this.generator,
    required this.transcriptVersion,
    required this.generatedAtIso,
    this.meetingTitle = '',
    this.meetingDateIso = '',
    this.location = '',
    this.objective = '',
    this.attendees = const [],
    this.manualContext = '',
  });
  final MinuteConfig config;
  final List<MinuteSection> sections;
  final List<MinuteItem> items;
  final List<SpeakerRef> speakers;
  final String generator;
  final int transcriptVersion;
  final String generatedAtIso;
  String meetingTitle;
  String meetingDateIso;
  String location;
  String objective;
  List<String> attendees;
  String manualContext;

  MinuteItem? item(String id) {
    for (final i in items) {
      if (i.id == id) return i;
    }
    return null;
  }

  MinuteSection? section(String key) {
    for (final s in sections) {
      if (s.key == key) return s;
    }
    return null;
  }

  Iterable<MinuteItem> ofType(ItemType t) => items.where((i) => i.type == t);

  String speakerLabel(String key) {
    for (final s in speakers) {
      if (s.key == key) return s.label;
    }
    return 'Participante desconocido';
  }

  Map<String, Object?> toJson() => {
        'schema': 1,
        'config': config.toJson(),
        'sections': sections.map((s) => s.toJson()).toList(),
        'items': items.map((i) => i.toJson()).toList(),
        'speakers': speakers.map((s) => s.toJson()).toList(),
        'generator': generator,
        'transcriptVersion': transcriptVersion,
        'generatedAtIso': generatedAtIso,
        'meetingTitle': meetingTitle,
        'meetingDateIso': meetingDateIso,
        'location': location,
        'objective': objective,
        'attendees': attendees,
        'manualContext': manualContext,
      };

  String encode() => jsonEncode(toJson());

  static MinuteDocument decode(String s) => fromJson((jsonDecode(s) as Map).cast());

  static MinuteDocument fromJson(Map<String, Object?> j) => MinuteDocument(
        config: MinuteConfig.fromJson((j['config'] as Map).cast()),
        sections: (j['sections'] as List).map((e) => MinuteSection.fromJson((e as Map).cast())).toList(),
        items: (j['items'] as List).map((e) => MinuteItem.fromJson((e as Map).cast())).toList(),
        speakers: (j['speakers'] as List).map((e) => SpeakerRef.fromJson((e as Map).cast())).toList(),
        generator: j['generator'] as String,
        transcriptVersion: j['transcriptVersion'] as int,
        generatedAtIso: j['generatedAtIso'] as String,
        meetingTitle: j['meetingTitle'] as String? ?? '',
        meetingDateIso: j['meetingDateIso'] as String? ?? '',
        location: j['location'] as String? ?? '',
        objective: j['objective'] as String? ?? '',
        attendees: (j['attendees'] as List? ?? const []).cast<String>(),
        manualContext: j['manualContext'] as String? ?? '',
      );

  MinuteDocument copy() => decode(encode());
}
