// Entidades del dominio. Sin dependencias de Flutter: se prueban con `dart test`.
//
// Convenciones:
// - Identificadores estables tipo UUID v4 (String).
// - Marcas de tiempo en milisegundos UTC (int) en la base de datos.
// - Tiempos dentro del audio en milisegundos desde el inicio de la reunión.
// - `origin` indica de dónde proviene un contenido: 'model' (generado por un motor
//   local), 'manual' (escrito por el usuario), 'import' (traído de un paquete) o
//   'demo' (dato de demostración claramente identificado).

import 'dart:convert';

enum ContentOrigin { model, manual, import, demo }

enum ReviewState { unreviewed, needsReview, reviewed }

enum JobState { pending, running, interrupted, completed, failed, cancelled }

enum MeetingStatus { draft, recording, recorded, processing, processed, approved }

T enumByName<T extends Enum>(List<T> values, String? name, T fallback) {
  if (name == null) return fallback;
  for (final v in values) {
    if (v.name == name) return v;
  }
  return fallback;
}

int nowMs() => DateTime.now().toUtc().millisecondsSinceEpoch;

class Meeting {
  Meeting({
    required this.id,
    required this.title,
    required this.scheduledAt,
    this.location = '',
    this.objective = '',
    this.agenda = '',
    this.manualContext = '',
    this.status = MeetingStatus.draft,
    this.languageCode = 'es',
    this.isDemo = false,
    int? createdAt,
    int? updatedAt,
    this.contentHash,
  })  : createdAt = createdAt ?? nowMs(),
        updatedAt = updatedAt ?? nowMs();

  final String id;
  String title;
  int scheduledAt;
  String location;
  String objective;
  String agenda;

  /// Contexto escrito por el usuario. Se muestra siempre separado de lo dicho en la reunión.
  String manualContext;
  MeetingStatus status;
  String languageCode;
  bool isDemo;
  final int createdAt;
  int updatedAt;
  String? contentHash;

  Map<String, Object?> toRow() => {
        'id': id,
        'title': title,
        'scheduled_at': scheduledAt,
        'location': location,
        'objective': objective,
        'agenda': agenda,
        'manual_context': manualContext,
        'status': status.name,
        'language_code': languageCode,
        'is_demo': isDemo ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
        'content_hash': contentHash,
      };

  static Meeting fromRow(Map<String, Object?> r) => Meeting(
        id: r['id'] as String,
        title: r['title'] as String,
        scheduledAt: r['scheduled_at'] as int,
        location: (r['location'] as String?) ?? '',
        objective: (r['objective'] as String?) ?? '',
        agenda: (r['agenda'] as String?) ?? '',
        manualContext: (r['manual_context'] as String?) ?? '',
        status: enumByName(MeetingStatus.values, r['status'] as String?, MeetingStatus.draft),
        languageCode: (r['language_code'] as String?) ?? 'es',
        isDemo: (r['is_demo'] as int? ?? 0) == 1,
        createdAt: r['created_at'] as int,
        updatedAt: r['updated_at'] as int,
        contentHash: r['content_hash'] as String?,
      );
}

/// Persona registrada (persistente entre reuniones). No es lo mismo que un hablante detectado.
class Person {
  Person({
    required this.id,
    required this.displayName,
    this.organization = '',
    this.role = '',
    this.notes = '',
    int? createdAt,
    int? updatedAt,
  })  : createdAt = createdAt ?? nowMs(),
        updatedAt = updatedAt ?? nowMs();
  final String id;
  String displayName;
  String organization;
  String role;
  String notes;
  final int createdAt;
  int updatedAt;

  Map<String, Object?> toRow() => {
        'id': id,
        'display_name': displayName,
        'organization': organization,
        'role': role,
        'notes': notes,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };
  static Person fromRow(Map<String, Object?> r) => Person(
        id: r['id'] as String,
        displayName: r['display_name'] as String,
        organization: (r['organization'] as String?) ?? '',
        role: (r['role'] as String?) ?? '',
        notes: (r['notes'] as String?) ?? '',
        createdAt: r['created_at'] as int,
        updatedAt: r['updated_at'] as int,
      );
}

/// Autorización explícita para registrar y reutilizar la voz de una persona.
class ConsentRecord {
  ConsentRecord({
    required this.id,
    required this.personId,
    required this.scope,
    required this.statement,
    required this.grantedBy,
    int? grantedAt,
    this.revokedAt,
  }) : grantedAt = grantedAt ?? nowMs();
  final String id;
  final String personId;

  /// 'voice_profile' (registrar y reutilizar el perfil de voz).
  final String scope;

  /// Texto exacto mostrado al momento de autorizar.
  final String statement;
  final String grantedBy;
  final int grantedAt;
  int? revokedAt;
  bool get isActive => revokedAt == null;

  Map<String, Object?> toRow() => {
        'id': id,
        'person_id': personId,
        'scope': scope,
        'statement': statement,
        'granted_by': grantedBy,
        'granted_at': grantedAt,
        'revoked_at': revokedAt,
      };
  static ConsentRecord fromRow(Map<String, Object?> r) => ConsentRecord(
        id: r['id'] as String,
        personId: r['person_id'] as String,
        scope: r['scope'] as String,
        statement: r['statement'] as String,
        grantedBy: r['granted_by'] as String,
        grantedAt: r['granted_at'] as int,
        revokedAt: r['revoked_at'] as int?,
      );
}

/// Muestra de voz registrada. El audio original es opcional: puede eliminarse
/// conservando la representación (embedding).
class VoiceSample {
  VoiceSample({
    required this.id,
    required this.personId,
    required this.durationMs,
    required this.qualityJson,
    this.audioAssetId,
    int? createdAt,
  }) : createdAt = createdAt ?? nowMs();
  final String id;
  final String personId;
  final int durationMs;
  final String qualityJson;
  String? audioAssetId;
  final int createdAt;

  Map<String, Object?> toRow() => {
        'id': id,
        'person_id': personId,
        'duration_ms': durationMs,
        'quality_json': qualityJson,
        'audio_asset_id': audioAssetId,
        'created_at': createdAt,
      };
  static VoiceSample fromRow(Map<String, Object?> r) => VoiceSample(
        id: r['id'] as String,
        personId: r['person_id'] as String,
        durationMs: r['duration_ms'] as int,
        qualityJson: r['quality_json'] as String,
        audioAssetId: r['audio_asset_id'] as String?,
        createdAt: r['created_at'] as int,
      );
}

/// Representación de voz (embedding) vinculada a la versión exacta del modelo.
class VoiceProfile {
  VoiceProfile({
    required this.id,
    required this.personId,
    required this.modelId,
    required this.modelVersion,
    required this.embedding,
    required this.sampleIds,
    int? createdAt,
  }) : createdAt = createdAt ?? nowMs();
  final String id;
  final String personId;
  final String modelId;
  final String modelVersion;
  final List<double> embedding;
  final List<String> sampleIds;
  final int createdAt;
}

/// Archivo almacenado (audio, plantilla, documento). Referencia + suma de verificación.
class AudioAsset {
  AudioAsset({
    required this.id,
    required this.kind,
    required this.relativePath,
    required this.sha256,
    required this.sizeBytes,
    this.meetingId,
    this.durationMs = 0,
    this.sampleRate = 16000,
    this.encrypted = false,
    this.segmentIndex,
    this.offsetMs = 0,
    int? createdAt,
  }) : createdAt = createdAt ?? nowMs();
  final String id;

  /// 'meeting_segment', 'meeting_import', 'voice_sample', 'template', 'export'.
  final String kind;
  final String relativePath;
  final String sha256;
  final int sizeBytes;
  final String? meetingId;
  final int durationMs;
  final int sampleRate;
  final bool encrypted;
  final int? segmentIndex;

  /// Posición del segmento dentro de la línea de tiempo de la reunión.
  final int offsetMs;
  final int createdAt;

  Map<String, Object?> toRow() => {
        'id': id,
        'kind': kind,
        'relative_path': relativePath,
        'sha256': sha256,
        'size_bytes': sizeBytes,
        'meeting_id': meetingId,
        'duration_ms': durationMs,
        'sample_rate': sampleRate,
        'encrypted': encrypted ? 1 : 0,
        'segment_index': segmentIndex,
        'offset_ms': offsetMs,
        'created_at': createdAt,
      };
  static AudioAsset fromRow(Map<String, Object?> r) => AudioAsset(
        id: r['id'] as String,
        kind: r['kind'] as String,
        relativePath: r['relative_path'] as String,
        sha256: r['sha256'] as String,
        sizeBytes: r['size_bytes'] as int,
        meetingId: r['meeting_id'] as String?,
        durationMs: (r['duration_ms'] as int?) ?? 0,
        sampleRate: (r['sample_rate'] as int?) ?? 16000,
        encrypted: (r['encrypted'] as int? ?? 0) == 1,
        segmentIndex: r['segment_index'] as int?,
        offsetMs: (r['offset_ms'] as int?) ?? 0,
        createdAt: r['created_at'] as int,
      );
}

/// Hablante detectado en una reunión concreta (agrupación de la diarización).
/// Puede estar vinculado a una persona registrada, o quedar como desconocido.
class SpeakerCluster {
  SpeakerCluster({
    required this.id,
    required this.meetingId,
    required this.label,
    this.personId,
    this.matchScore,
    this.secondScore,
    this.matchModelId,
    this.assignment = 'unknown',
    this.review = ReviewState.unreviewed,
  });
  final String id;
  final String meetingId;

  /// Etiqueta visible por defecto: "Participante 1", "Participante 2"...
  String label;
  String? personId;

  /// Puntuación técnica de similitud coseno. NO es una probabilidad calibrada.
  double? matchScore;
  double? secondScore;
  String? matchModelId;

  /// 'auto' (identificado por el motor), 'manual' (corregido por el usuario),
  /// 'unknown' (evidencia insuficiente), 'ambiguous' (dos candidatos cercanos).
  String assignment;
  ReviewState review;

  Map<String, Object?> toRow() => {
        'id': id,
        'meeting_id': meetingId,
        'label': label,
        'person_id': personId,
        'match_score': matchScore,
        'second_score': secondScore,
        'match_model_id': matchModelId,
        'assignment': assignment,
        'review': review.name,
      };
  static SpeakerCluster fromRow(Map<String, Object?> r) => SpeakerCluster(
        id: r['id'] as String,
        meetingId: r['meeting_id'] as String,
        label: r['label'] as String,
        personId: r['person_id'] as String?,
        matchScore: (r['match_score'] as num?)?.toDouble(),
        secondScore: (r['second_score'] as num?)?.toDouble(),
        matchModelId: r['match_model_id'] as String?,
        assignment: (r['assignment'] as String?) ?? 'unknown',
        review: enumByName(ReviewState.values, r['review'] as String?, ReviewState.unreviewed),
      );
}

/// Segmento de transcripción. Los segmentos forman parte de una versión de
/// transcripción; las ediciones manuales crean una nueva fila con `parentId`.
class TranscriptSegment {
  TranscriptSegment({
    required this.id,
    required this.meetingId,
    required this.transcriptVersion,
    required this.startMs,
    required this.endMs,
    required this.text,
    this.clusterId,
    this.speakerOverridePersonId,
    this.confidence,
    this.flags = const {},
    this.origin = ContentOrigin.model,
    this.originalText,
    this.note = '',
    this.parentId,
  });
  final String id;
  final String meetingId;
  final int transcriptVersion;
  final int startMs;
  final int endMs;
  String text;
  String? clusterId;

  /// Corrección de hablante sólo para este fragmento.
  String? speakerOverridePersonId;
  double? confidence;

  /// Marcas: 'overlap', 'low_confidence', 'far_voice', 'uncertain_speaker', 'truncated'.
  Set<String> flags;
  ContentOrigin origin;

  /// Texto producido por el motor, conservado aunque el usuario edite.
  String? originalText;
  String note;
  String? parentId;

  Map<String, Object?> toRow() => {
        'id': id,
        'meeting_id': meetingId,
        'transcript_version': transcriptVersion,
        'start_ms': startMs,
        'end_ms': endMs,
        'text': text,
        'cluster_id': clusterId,
        'speaker_override_person_id': speakerOverridePersonId,
        'confidence': confidence,
        'flags': flags.join(','),
        'origin': origin.name,
        'original_text': originalText,
        'note': note,
        'parent_id': parentId,
      };
  static TranscriptSegment fromRow(Map<String, Object?> r) => TranscriptSegment(
        id: r['id'] as String,
        meetingId: r['meeting_id'] as String,
        transcriptVersion: r['transcript_version'] as int,
        startMs: r['start_ms'] as int,
        endMs: r['end_ms'] as int,
        text: r['text'] as String,
        clusterId: r['cluster_id'] as String?,
        speakerOverridePersonId: r['speaker_override_person_id'] as String?,
        confidence: (r['confidence'] as num?)?.toDouble(),
        flags: ((r['flags'] as String?) ?? '').split(',').where((s) => s.isNotEmpty).toSet(),
        origin: enumByName(ContentOrigin.values, r['origin'] as String?, ContentOrigin.model),
        originalText: r['original_text'] as String?,
        note: (r['note'] as String?) ?? '',
        parentId: r['parent_id'] as String?,
      );
}

/// Registro de correcciones (atribución de hablante, texto, fusión, separación).
class CorrectionRecord {
  CorrectionRecord({
    required this.id,
    required this.meetingId,
    required this.kind,
    required this.payload,
    int? createdAt,
  }) : createdAt = createdAt ?? nowMs();
  final String id;
  final String meetingId;

  /// 'assign_cluster', 'assign_segment', 'merge_clusters', 'split_cluster', 'edit_text'.
  final String kind;
  final Map<String, Object?> payload;
  final int createdAt;
  Map<String, Object?> toRow() => {
        'id': id,
        'meeting_id': meetingId,
        'kind': kind,
        'payload': jsonEncode(payload),
        'created_at': createdAt,
      };
}

class GlossaryTerm {
  GlossaryTerm({required this.id, required this.term, this.category = 'término', this.variants = const []});
  final String id;
  final String term;
  final String category;
  final List<String> variants;
}

class Marker {
  Marker({required this.id, required this.meetingId, required this.atMs, required this.label, this.note = '', int? createdAt})
      : createdAt = createdAt ?? nowMs();
  final String id;
  final String meetingId;
  final int atMs;
  final String label;
  final String note;
  final int createdAt;
}

/// Foto de pizarra o presentación, cifrada en reposo y anclada al minuto de la reunión.
class MeetingPhoto {
  MeetingPhoto({required this.id, required this.meetingId, required this.assetId, this.atMs, this.caption = '', this.width = 0, this.height = 0, this.source = 'file', int? createdAt})
      : createdAt = createdAt ?? nowMs();
  final String id;
  final String meetingId;
  final String assetId;

  /// Minuto de la grabación en que se tomó (null si se agregó después sin indicar momento).
  int? atMs;
  String caption;
  final int width;
  final int height;

  /// 'camera' | 'clipboard' | 'file'
  final String source;
  final int createdAt;

  Map<String, Object?> toRow() => {
        'id': id,
        'meeting_id': meetingId,
        'asset_id': assetId,
        'at_ms': atMs,
        'caption': caption,
        'width': width,
        'height': height,
        'source': source,
        'created_at': createdAt,
      };
  static MeetingPhoto fromRow(Map<String, Object?> r) => MeetingPhoto(
        id: r['id'] as String,
        meetingId: r['meeting_id'] as String,
        assetId: r['asset_id'] as String,
        atMs: r['at_ms'] as int?,
        caption: r['caption'] as String? ?? '',
        width: r['width'] as int? ?? 0,
        height: r['height'] as int? ?? 0,
        source: r['source'] as String? ?? 'file',
        createdAt: r['created_at'] as int,
      );
}

class ProcessingJob {
  ProcessingJob({
    required this.id,
    required this.kind,
    required this.payload,
    this.meetingId,
    this.state = JobState.pending,
    this.progress,
    this.stage = '',
    this.attempts = 0,
    this.maxAttempts = 3,
    this.error,
    this.cancelRequested = false,
    int? createdAt,
    int? updatedAt,
  })  : createdAt = createdAt ?? nowMs(),
        updatedAt = updatedAt ?? nowMs();
  final String id;
  final String kind;
  final Map<String, Object?> payload;
  final String? meetingId;
  JobState state;

  /// Progreso real 0..1 si el motor lo informa; null = indeterminado (no se inventa).
  double? progress;
  String stage;
  int attempts;
  int maxAttempts;
  String? error;
  bool cancelRequested;
  final int createdAt;
  int updatedAt;

  Map<String, Object?> toRow() => {
        'id': id,
        'kind': kind,
        'payload': jsonEncode(payload),
        'meeting_id': meetingId,
        'state': state.name,
        'progress': progress,
        'stage': stage,
        'attempts': attempts,
        'max_attempts': maxAttempts,
        'error': error,
        'cancel_requested': cancelRequested ? 1 : 0,
        'created_at': createdAt,
        'updated_at': updatedAt,
      };
  static ProcessingJob fromRow(Map<String, Object?> r) => ProcessingJob(
        id: r['id'] as String,
        kind: r['kind'] as String,
        payload: (jsonDecode(r['payload'] as String) as Map).cast<String, Object?>(),
        meetingId: r['meeting_id'] as String?,
        state: enumByName(JobState.values, r['state'] as String?, JobState.pending),
        progress: (r['progress'] as num?)?.toDouble(),
        stage: (r['stage'] as String?) ?? '',
        attempts: r['attempts'] as int,
        maxAttempts: r['max_attempts'] as int,
        error: r['error'] as String?,
        cancelRequested: (r['cancel_requested'] as int? ?? 0) == 1,
        createdAt: r['created_at'] as int,
        updatedAt: r['updated_at'] as int,
      );
}

class TemplateRecord {
  TemplateRecord({
    required this.id,
    required this.name,
    required this.description,
    required this.version,
    required this.assetId,
    required this.fieldsJson,
    this.isBuiltIn = false,
    int? createdAt,
  }) : createdAt = createdAt ?? nowMs();
  final String id;
  final String name;
  final String description;
  final int version;
  final String assetId;
  final String fieldsJson;
  final bool isBuiltIn;
  final int createdAt;
}

class ExportJobRecord {
  ExportJobRecord({
    required this.id,
    required this.meetingId,
    required this.minuteVersionId,
    required this.templateId,
    required this.outputPath,
    required this.warningsJson,
    int? createdAt,
  }) : createdAt = createdAt ?? nowMs();
  final String id;
  final String meetingId;
  final String minuteVersionId;
  final String? templateId;
  final String outputPath;
  final String warningsJson;
  final int createdAt;
}
