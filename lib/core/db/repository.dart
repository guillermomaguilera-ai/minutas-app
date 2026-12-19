// Acceso a datos de alto nivel. Toda modificación compuesta usa transacciones.

import 'dart:convert';

import 'package:uuid/uuid.dart';

import '../crypto/vault.dart';
import '../minutes/minute_document.dart';
import '../minutes/minutes_engine.dart';
import '../model/entities.dart';
import 'database.dart';

const _uuid = Uuid();

class MinuteVersionRow {
  MinuteVersionRow({required this.id, required this.meetingId, required this.number, required this.parentId, required this.document, required this.generator, required this.reason, required this.isApproved, required this.createdAt});
  final String id;
  final String meetingId;
  final int number;
  final String? parentId;
  final MinuteDocument document;
  final String generator;
  final String reason;
  final bool isApproved;
  final int createdAt;
}

extension _Also<T> on T {
  T also(void Function(T) f) {
    f(this);
    return this;
  }
}

class Repository {
  Repository(this.db, this.vault);
  final AppDatabase db;
  final Vault vault;

  // ---------- Reuniones ----------
  void saveMeeting(Meeting m) {
    m.updatedAt = nowMs();
    db.insert('meetings', m.toRow(), replace: true);
  }

  Meeting? meeting(String id) => db.query('SELECT * FROM meetings WHERE id = ?', [id]).map(Meeting.fromRow).firstOrNull;

  List<Meeting> meetings({String search = ''}) {
    if (search.trim().isEmpty) {
      return db.query('SELECT * FROM meetings ORDER BY scheduled_at DESC').map(Meeting.fromRow).toList();
    }
    final q = '%${search.trim()}%';
    return db
        .query(
            'SELECT DISTINCT m.* FROM meetings m LEFT JOIN transcript_segments s ON s.meeting_id = m.id '
            'WHERE m.title LIKE ? OR m.objective LIKE ? OR m.location LIKE ? OR s.text LIKE ? ORDER BY m.scheduled_at DESC',
            [q, q, q, q])
        .map(Meeting.fromRow)
        .toList();
  }

  void setParticipants(String meetingId, List<String> personIds) {
    db.transaction(() {
      db.db.execute('DELETE FROM meeting_participants WHERE meeting_id = ?', [meetingId]);
      for (final pid in personIds) {
        db.insert('meeting_participants', {'meeting_id': meetingId, 'person_id': pid});
      }
    });
  }

  List<Person> participants(String meetingId) => db
      .query('SELECT p.* FROM persons p JOIN meeting_participants mp ON mp.person_id = p.id WHERE mp.meeting_id = ? ORDER BY p.display_name', [meetingId])
      .map(Person.fromRow)
      .toList();

  /// Elimina la reunión y devuelve los archivos que el llamador debe borrar del disco.
  List<AudioAsset> deleteMeeting(String id) {
    final assets = meetingAssets(id);
    db.transaction(() {
      db.db.execute('DELETE FROM meetings WHERE id = ?', [id]);
      removeFromIndex(id);
    });
    return assets;
  }

  // ---------- Personas, consentimientos, voz ----------
  void savePerson(Person p) {
    p.updatedAt = nowMs();
    db.insert('persons', p.toRow(), replace: true);
  }

  Person? person(String id) => db.query('SELECT * FROM persons WHERE id = ?', [id]).map(Person.fromRow).firstOrNull;
  List<Person> persons() => db.query('SELECT * FROM persons ORDER BY display_name').map(Person.fromRow).toList();

  /// Elimina persona, perfiles, muestras y consentimientos. Devuelve archivos a borrar.
  List<AudioAsset> deletePerson(String id) {
    final assets = db
        .query('SELECT a.* FROM audio_assets a JOIN voice_samples v ON v.audio_asset_id = a.id WHERE v.person_id = ?', [id])
        .map(AudioAsset.fromRow)
        .toList();
    db.transaction(() {
      for (final a in assets) {
        db.db.execute('DELETE FROM audio_assets WHERE id = ?', [a.id]);
      }
      db.db.execute('DELETE FROM persons WHERE id = ?', [id]);
    });
    return assets;
  }

  void addConsent(ConsentRecord c) => db.insert('consent_records', c.toRow());
  List<ConsentRecord> consents(String personId) =>
      db.query('SELECT * FROM consent_records WHERE person_id = ? ORDER BY granted_at DESC', [personId]).map(ConsentRecord.fromRow).toList();
  bool hasActiveVoiceConsent(String personId) => consents(personId).any((c) => c.scope == 'voice_profile' && c.isActive);

  /// Revocar el consentimiento elimina los perfiles de voz (las muestras se conservan sólo si el usuario lo decide).
  void revokeVoiceConsent(String personId) {
    db.transaction(() {
      db.db.execute("UPDATE consent_records SET revoked_at = ? WHERE person_id = ? AND scope = 'voice_profile' AND revoked_at IS NULL", [nowMs(), personId]);
      db.db.execute('DELETE FROM voice_profiles WHERE person_id = ?', [personId]);
    });
  }

  void addVoiceSample(VoiceSample s, AudioAsset? asset) {
    db.transaction(() {
      if (asset != null) db.insert('audio_assets', asset.toRow());
      db.insert('voice_samples', s.toRow());
    });
  }

  List<VoiceSample> voiceSamples(String personId) =>
      db.query('SELECT * FROM voice_samples WHERE person_id = ? ORDER BY created_at', [personId]).map(VoiceSample.fromRow).toList();

  /// Elimina el audio original de una muestra, conservando la representación de voz.
  AudioAsset? deleteSampleAudio(String sampleId) {
    final row = db.query('SELECT a.* FROM audio_assets a JOIN voice_samples v ON v.audio_asset_id = a.id WHERE v.id = ?', [sampleId]).firstOrNull;
    if (row == null) return null;
    final a = AudioAsset.fromRow(row);
    db.transaction(() {
      db.db.execute('UPDATE voice_samples SET audio_asset_id = NULL WHERE id = ?', [sampleId]);
      db.db.execute('DELETE FROM audio_assets WHERE id = ?', [a.id]);
    });
    return a;
  }

  Future<void> saveVoiceProfile(VoiceProfile vp) async {
    if (!hasActiveVoiceConsent(vp.personId)) {
      throw StateError('No hay autorización vigente para guardar el perfil de voz de esta persona.');
    }
    final enc = await vault.encrypt(floatsToBytes(vp.embedding));
    db.transaction(() {
      // Un perfil vigente por persona y modelo.
      db.db.execute('DELETE FROM voice_profiles WHERE person_id = ? AND model_id = ?', [vp.personId, vp.modelId]);
      db.insert('voice_profiles', {
        'id': vp.id,
        'person_id': vp.personId,
        'model_id': vp.modelId,
        'model_version': vp.modelVersion,
        'embedding': enc,
        'sample_ids': jsonEncode(vp.sampleIds),
        'created_at': vp.createdAt,
      });
    });
  }

  Future<List<VoiceProfile>> voiceProfiles({String? modelId}) async {
    final rows = db.query('SELECT * FROM voice_profiles ${modelId != null ? 'WHERE model_id = ?' : ''}', [if (modelId != null) modelId]);
    final out = <VoiceProfile>[];
    for (final r in rows) {
      final emb = bytesToFloats(await vault.decrypt(r['embedding'] as List<int>));
      out.add(VoiceProfile(
        id: r['id'] as String,
        personId: r['person_id'] as String,
        modelId: r['model_id'] as String,
        modelVersion: r['model_version'] as String,
        embedding: emb,
        sampleIds: (jsonDecode(r['sample_ids'] as String) as List).cast<String>(),
        createdAt: r['created_at'] as int,
      ));
    }
    return out;
  }

  // ---------- Archivos ----------
  void addAsset(AudioAsset a) => db.insert('audio_assets', a.toRow());
  List<AudioAsset> meetingAssets(String meetingId, {String? kind}) => db
      .query('SELECT * FROM audio_assets WHERE meeting_id = ? ${kind != null ? 'AND kind = ?' : ''} ORDER BY segment_index, created_at', [meetingId, if (kind != null) kind])
      .map(AudioAsset.fromRow)
      .toList();
  AudioAsset? asset(String id) => db.query('SELECT * FROM audio_assets WHERE id = ?', [id]).map(AudioAsset.fromRow).firstOrNull;
  List<AudioAsset> allAssets() => db.query('SELECT * FROM audio_assets').map(AudioAsset.fromRow).toList();

  // ---------- Hablantes y transcripción ----------
  List<SpeakerCluster> clusters(String meetingId) =>
      db.query('SELECT * FROM speaker_clusters WHERE meeting_id = ? ORDER BY label', [meetingId]).map(SpeakerCluster.fromRow).toList();

  void saveCluster(SpeakerCluster c) => db.insert('speaker_clusters', c.toRow(), replace: true);

  int latestTranscriptVersion(String meetingId) =>
      (db.query('SELECT MAX(version) v FROM transcript_versions WHERE meeting_id = ?', [meetingId]).first['v'] as int?) ?? 0;

  /// Guarda una nueva versión completa de transcripción (resultado de un motor o importación).
  int saveTranscript(String meetingId, List<SpeakerCluster> clusters, List<TranscriptSegment> segments, {required String source, required Map<String, Object?> modelInfo}) {
    return db.transaction(() {
      final v = latestTranscriptVersion(meetingId) + 1;
      db.insert('transcript_versions', {'meeting_id': meetingId, 'version': v, 'source': source, 'model_info': jsonEncode(modelInfo), 'created_at': nowMs()});
      for (final c in clusters) {
        db.insert('speaker_clusters', c.toRow(), replace: true);
      }
      for (final s in segments) {
        final row = s.toRow()..['transcript_version'] = v;
        db.insert('transcript_segments', row);
      }
      return v;
    }).also((_) => reindexMeeting(meetingId));
  }

  /// Segmentos vigentes de la última versión (la edición más reciente de cada uno).
  List<TranscriptSegment> segments(String meetingId, {int? version}) {
    final v = version ?? latestTranscriptVersion(meetingId);
    final rows = db.query('SELECT * FROM transcript_segments WHERE meeting_id = ? AND transcript_version = ? ORDER BY start_ms', [meetingId, v]).map(TranscriptSegment.fromRow).toList();
    final replaced = rows.map((r) => r.parentId).whereType<String>().toSet();
    return rows.where((r) => !replaced.contains(r.id)).toList();
  }

  /// Historial de un segmento (original y ediciones).
  List<TranscriptSegment> segmentHistory(String segmentId) {
    final out = <TranscriptSegment>[];
    String? cur = segmentId;
    while (cur != null) {
      final s = db.query('SELECT * FROM transcript_segments WHERE id = ?', [cur]).map(TranscriptSegment.fromRow).firstOrNull;
      if (s == null) break;
      out.add(s);
      cur = s.parentId;
    }
    return out;
  }

  /// Edita el texto conservando el original: crea una fila nueva que reemplaza a la anterior.
  TranscriptSegment editSegmentText(TranscriptSegment s, String newText, {String? note}) {
    final edited = TranscriptSegment(
      id: _uuid.v4(),
      meetingId: s.meetingId,
      transcriptVersion: s.transcriptVersion,
      startMs: s.startMs,
      endMs: s.endMs,
      text: newText,
      clusterId: s.clusterId,
      speakerOverridePersonId: s.speakerOverridePersonId,
      confidence: s.confidence,
      flags: s.flags,
      origin: ContentOrigin.manual,
      originalText: s.originalText ?? s.text,
      note: note ?? s.note,
      parentId: s.id,
    );
    db.transaction(() {
      db.insert('transcript_segments', edited.toRow());
      _logCorrection(s.meetingId, 'edit_text', {'from': s.id, 'to': edited.id});
    });
    reindexMeeting(s.meetingId);
    return edited;
  }

  void annotateSegment(String segmentId, String note) => db.update('transcript_segments', {'note': note}, 'id = ?', [segmentId]);

  /// Corrige la persona de un hablante en toda la reunión.
  void assignCluster(String clusterId, String? personId) {
    final c = db.query('SELECT * FROM speaker_clusters WHERE id = ?', [clusterId]).map(SpeakerCluster.fromRow).first;
    db.transaction(() {
      db.update('speaker_clusters', {'person_id': personId, 'assignment': personId == null ? 'unknown' : 'manual', 'review': ReviewState.reviewed.name}, 'id = ?', [clusterId]);
      _logCorrection(c.meetingId, 'assign_cluster', {'cluster': clusterId, 'from': c.personId, 'to': personId});
    });
  }

  /// Corrige la persona de un único fragmento.
  void assignSegment(TranscriptSegment s, String? personId) {
    db.transaction(() {
      db.update('transcript_segments', {'speaker_override_person_id': personId}, 'id = ?', [s.id]);
      _logCorrection(s.meetingId, 'assign_segment', {'segment': s.id, 'from': s.speakerOverridePersonId, 'to': personId});
    });
  }

  /// Fusiona [from] dentro de [into].
  void mergeClusters(String into, String from) {
    final c = db.query('SELECT * FROM speaker_clusters WHERE id = ?', [from]).map(SpeakerCluster.fromRow).first;
    db.transaction(() {
      db.db.execute('UPDATE transcript_segments SET cluster_id = ? WHERE cluster_id = ?', [into, from]);
      db.db.execute('DELETE FROM speaker_clusters WHERE id = ?', [from]);
      _logCorrection(c.meetingId, 'merge_clusters', {'into': into, 'from': from});
    });
  }

  /// Separa los fragmentos indicados en un nuevo hablante.
  SpeakerCluster splitCluster(String clusterId, List<String> segmentIds) {
    final c = db.query('SELECT * FROM speaker_clusters WHERE id = ?', [clusterId]).map(SpeakerCluster.fromRow).first;
    final n = clusters(c.meetingId).length + 1;
    final nc = SpeakerCluster(id: _uuid.v4(), meetingId: c.meetingId, label: 'Participante $n', assignment: 'unknown');
    db.transaction(() {
      db.insert('speaker_clusters', nc.toRow());
      for (final sid in segmentIds) {
        db.db.execute('UPDATE transcript_segments SET cluster_id = ? WHERE id = ? OR parent_id = ?', [nc.id, sid, sid]);
      }
      _logCorrection(c.meetingId, 'split_cluster', {'from': clusterId, 'new': nc.id, 'segments': segmentIds});
    });
    return nc;
  }

  void _logCorrection(String meetingId, String kind, Map<String, Object?> payload) =>
      db.insert('corrections', CorrectionRecord(id: _uuid.v4(), meetingId: meetingId, kind: kind, payload: payload).toRow());

  List<Map<String, Object?>> corrections(String meetingId) => db.query('SELECT * FROM corrections WHERE meeting_id = ? ORDER BY created_at', [meetingId]);

  /// Resuelve el hablante vigente de cada segmento: corrección por fragmento > persona del cluster > etiqueta del cluster.
  List<ResolvedSegment> resolvedSegments(String meetingId) {
    final cl = {for (final c in clusters(meetingId)) c.id: c};
    final people = {for (final p in persons()) p.id: p};
    return segments(meetingId).map((s) {
      String key, label;
      var known = false;
      final flags = {...s.flags};
      final override = s.speakerOverridePersonId;
      final c = s.clusterId != null ? cl[s.clusterId] : null;
      if (override != null && people[override] != null) {
        key = 'person:$override';
        label = people[override]!.displayName;
        known = true;
      } else if (c?.personId != null && people[c!.personId] != null) {
        key = 'person:${c.personId}';
        label = people[c.personId]!.displayName;
        known = true;
        if (c.assignment == 'auto' && c.review != ReviewState.reviewed) flags.add('auto_identified');
      } else if (c != null) {
        key = 'cluster:${c.id}';
        label = c.label;
        if (c.assignment == 'ambiguous') flags.add('uncertain_speaker');
      } else {
        key = 'unknown';
        label = 'Participante desconocido';
      }
      return ResolvedSegment(id: s.id, startMs: s.startMs, endMs: s.endMs, text: s.text, speakerKey: key, speakerLabel: label, isKnownSpeaker: known, flags: flags);
    }).toList();
  }

  // ---------- Marcadores, notas propias y glosario ----------
  void addMarker(Marker m) {
    db.insert('markers', {'id': m.id, 'meeting_id': m.meetingId, 'at_ms': m.atMs, 'label': m.label, 'note': m.note, 'created_at': m.createdAt});
    reindexMeeting(m.meetingId);
  }

  void updateMarkerNote(String markerId, String note) {
    final r = db.query('SELECT meeting_id FROM markers WHERE id = ?', [markerId]).firstOrNull;
    if (r == null) return;
    db.update('markers', {'note': note}, 'id = ?', [markerId]);
    reindexMeeting(r['meeting_id'] as String);
  }

  void deleteMarker(String markerId) {
    final r = db.query('SELECT meeting_id FROM markers WHERE id = ?', [markerId]).firstOrNull;
    if (r == null) return;
    db.db.execute('DELETE FROM markers WHERE id = ?', [markerId]);
    reindexMeeting(r['meeting_id'] as String);
  }

  // ---------- Fotos ----------
  void addPhoto(MeetingPhoto p) => db.insert('photos', p.toRow());
  List<MeetingPhoto> photos(String meetingId) =>
      db.query('SELECT * FROM photos WHERE meeting_id = ? ORDER BY COALESCE(at_ms, 9223372036854775807), created_at', [meetingId]).map(MeetingPhoto.fromRow).toList();
  MeetingPhoto? photo(String id) => db.query('SELECT * FROM photos WHERE id = ?', [id]).map(MeetingPhoto.fromRow).firstOrNull;
  void updatePhoto(MeetingPhoto p) => db.update('photos', {'caption': p.caption, 'at_ms': p.atMs}, 'id = ?', [p.id]);

  /// Borra la foto y devuelve su archivo para eliminarlo del disco.
  AudioAsset? deletePhoto(String id) {
    final p = photo(id);
    if (p == null) return null;
    final a = asset(p.assetId);
    db.transaction(() {
      db.db.execute('DELETE FROM photos WHERE id = ?', [id]);
      db.db.execute('DELETE FROM audio_assets WHERE id = ?', [p.assetId]);
    });
    return a;
  }

  // ---------- Índice de búsqueda (FTS5, dentro de la base cifrada) ----------
  static const searchIndexVersion = '1';

  /// Reconstruye el índice de una reunión: segmentos vigentes y notas propias.
  void reindexMeeting(String meetingId) {
    final segs = resolvedSegments(meetingId);
    final notes = markers(meetingId).where((m) => m.note.trim().isNotEmpty);
    db.transaction(() {
      db.db.execute('DELETE FROM search_index WHERE meeting_id = ?', [meetingId]);
      final stmt = db.db.prepare('INSERT INTO search_index (body, meeting_id, ref_kind, ref_id, at_ms) VALUES (?, ?, ?, ?, ?)');
      try {
        for (final s in segs) {
          stmt.execute([s.text, meetingId, 'segment', s.id, s.startMs]);
        }
        for (final n in notes) {
          stmt.execute([n.note, meetingId, 'note', n.id, n.atMs]);
        }
      } finally {
        stmt.close();
      }
    });
  }

  void removeFromIndex(String meetingId) => db.db.execute('DELETE FROM search_index WHERE meeting_id = ?', [meetingId]);

  /// Reconstruye todo el índice si cambió su versión (o si se pide).
  void ensureSearchIndex({bool force = false}) {
    if (!force && setting('search.index_version') == searchIndexVersion) return;
    db.db.execute('DELETE FROM search_index');
    for (final m in meetings()) {
      reindexMeeting(m.id);
    }
    setSetting('search.index_version', searchIndexVersion);
  }

  /// Búsqueda de texto completo. [ftsQuery] ya debe estar en sintaxis FTS5.
  List<Map<String, Object?>> searchIndex(String ftsQuery, {int limit = 30, String? meetingId}) => db.query(
      'SELECT body, meeting_id, ref_kind, ref_id, at_ms, bm25(search_index) AS rank FROM search_index '
      'WHERE search_index MATCH ? ${meetingId != null ? 'AND meeting_id = ?' : ''} ORDER BY rank LIMIT ?',
      [ftsQuery, if (meetingId != null) meetingId, limit]);
  List<Marker> markers(String meetingId) => db
      .query('SELECT * FROM markers WHERE meeting_id = ? ORDER BY at_ms', [meetingId])
      .map((r) => Marker(id: r['id'] as String, meetingId: meetingId, atMs: r['at_ms'] as int, label: r['label'] as String, note: r['note'] as String, createdAt: r['created_at'] as int))
      .toList();

  void saveGlossaryTerm(GlossaryTerm t) => db.insert('glossary_terms', {'id': t.id, 'term': t.term, 'category': t.category, 'variants': t.variants.join('|')}, replace: true);
  void deleteGlossaryTerm(String id) => db.db.execute('DELETE FROM glossary_terms WHERE id = ?', [id]);
  List<GlossaryTerm> glossary() => db
      .query('SELECT * FROM glossary_terms ORDER BY term')
      .map((r) => GlossaryTerm(id: r['id'] as String, term: r['term'] as String, category: r['category'] as String, variants: (r['variants'] as String).split('|').where((s) => s.isNotEmpty).toList()))
      .toList();

  // ---------- Minutas ----------
  MinuteVersionRow saveMinuteVersion(String meetingId, MinuteDocument doc, {required String reason, String? parentId}) {
    return db.transaction(() {
      final n = ((db.query('SELECT MAX(number) n FROM minute_versions WHERE meeting_id = ?', [meetingId]).first['n'] as int?) ?? 0) + 1;
      final id = _uuid.v4();
      final created = nowMs();
      db.insert('minute_versions', {
        'id': id,
        'meeting_id': meetingId,
        'number': n,
        'parent_id': parentId,
        'document_json': doc.encode(),
        'generator': doc.generator,
        'reason': reason,
        'is_approved': 0,
        'created_at': created,
      });
      return MinuteVersionRow(id: id, meetingId: meetingId, number: n, parentId: parentId, document: doc, generator: doc.generator, reason: reason, isApproved: false, createdAt: created);
    });
  }

  MinuteVersionRow _minuteFromRow(Map<String, Object?> r) => MinuteVersionRow(
        id: r['id'] as String,
        meetingId: r['meeting_id'] as String,
        number: r['number'] as int,
        parentId: r['parent_id'] as String?,
        document: MinuteDocument.decode(r['document_json'] as String),
        generator: r['generator'] as String,
        reason: r['reason'] as String,
        isApproved: (r['is_approved'] as int) == 1,
        createdAt: r['created_at'] as int,
      );

  List<MinuteVersionRow> minuteVersions(String meetingId) =>
      db.query('SELECT * FROM minute_versions WHERE meeting_id = ? ORDER BY number DESC', [meetingId]).map(_minuteFromRow).toList();

  MinuteVersionRow? latestMinute(String meetingId) => minuteVersions(meetingId).firstOrNull;

  MinuteVersionRow? minuteVersion(String id) => db.query('SELECT * FROM minute_versions WHERE id = ?', [id]).map(_minuteFromRow).firstOrNull;

  /// Restaura una versión anterior creando una versión nueva (no se borra historial).
  MinuteVersionRow restoreMinute(String versionId) {
    final v = minuteVersion(versionId)!;
    return saveMinuteVersion(v.meetingId, v.document.copy(), reason: 'Restaurada desde la versión ${v.number}', parentId: v.id);
  }

  /// Aprueba una versión como final; los borradores se conservan.
  void approveMinute(String versionId) {
    final v = minuteVersion(versionId)!;
    db.transaction(() {
      db.db.execute('UPDATE minute_versions SET is_approved = 0 WHERE meeting_id = ?', [v.meetingId]);
      db.db.execute('UPDATE minute_versions SET is_approved = 1 WHERE id = ?', [versionId]);
      db.db.execute("UPDATE meetings SET status = 'approved', updated_at = ? WHERE id = ?", [nowMs(), v.meetingId]);
    });
  }

  // ---------- Plantillas y exportaciones ----------
  void saveTemplate(TemplateRecord t, AudioAsset asset) {
    db.transaction(() {
      db.insert('audio_assets', asset.toRow(), replace: true);
      db.insert('templates', {
        'id': t.id,
        'name': t.name,
        'description': t.description,
        'version': t.version,
        'asset_id': t.assetId,
        'fields_json': t.fieldsJson,
        'is_builtin': t.isBuiltIn ? 1 : 0,
        'created_at': t.createdAt,
      }, replace: true);
    });
  }

  List<TemplateRecord> templates() => db
      .query('SELECT * FROM templates ORDER BY is_builtin DESC, name')
      .map((r) => TemplateRecord(
            id: r['id'] as String,
            name: r['name'] as String,
            description: r['description'] as String,
            version: r['version'] as int,
            assetId: r['asset_id'] as String,
            fieldsJson: r['fields_json'] as String,
            isBuiltIn: (r['is_builtin'] as int) == 1,
            createdAt: r['created_at'] as int,
          ))
      .toList();

  void addExportJob(ExportJobRecord e) => db.insert('export_jobs', {
        'id': e.id,
        'meeting_id': e.meetingId,
        'minute_version_id': e.minuteVersionId,
        'template_id': e.templateId,
        'output_path': e.outputPath,
        'warnings_json': e.warningsJson,
        'created_at': e.createdAt,
      });

  // ---------- Configuración ----------
  String? setting(String key) => db.query('SELECT value FROM settings WHERE key = ?', [key]).firstOrNull?['value'] as String?;
  void setSetting(String key, String value) => db.insert('settings', {'key': key, 'value': value}, replace: true);
}
