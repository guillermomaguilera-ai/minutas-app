// Composición de servicios de la aplicación (un único punto de arranque).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import '../core/audio/segment_recorder.dart';
import '../core/crypto/vault.dart';
import '../core/db/database.dart';
import '../core/db/repository.dart';
import '../core/docx/docx_template.dart';
import '../core/jobs/job_queue.dart';
import '../core/model/entities.dart';
import '../core/storage/file_store.dart';
import '../core/transfer/data_package.dart';
import '../engines/model_manager.dart';
import '../platform/secure_key_provider.dart';
import '../platform/system_info.dart';
import 'processing.dart';

class RecoveryNotice {
  RecoveryNotice(this.meetingId, this.title, this.message);
  final String meetingId;
  final String title;
  final String message;
}

class AppServices {
  AppServices._();
  static late AppServices instance;

  late final Directory dataDir;
  late final Directory recordingsDir;
  late final Directory tempDir;
  late final Vault vault;
  late final AppDatabase db;
  late final Repository repo;
  late final FileStore store;
  late final JobQueue jobs;
  late final ModelManager models;
  late final SystemInfo system;
  late final DataPackager packager;
  final recoveryNotices = <RecoveryNotice>[];
  final interruptedJobs = <ProcessingJob>[];
  String? encryptionWarning;

  static Future<AppServices> init({KeyProvider? keys, Directory? baseDir}) async {
    final s = AppServices._();
    final base = baseDir ?? await getApplicationSupportDirectory();
    s.dataDir = Directory(p.join(base.path, 'minutas'))..createSync(recursive: true);
    s.recordingsDir = Directory(p.join(s.dataDir.path, 'grabaciones_en_curso'))..createSync(recursive: true);
    s.tempDir = Directory(p.join(s.dataDir.path, 'tmp'));
    if (s.tempDir.existsSync()) s.tempDir.deleteSync(recursive: true); // copias descifradas temporales
    s.tempDir.createSync(recursive: true);
    s.vault = Vault(keys ?? SecureStorageKeyProvider());
    final dbPath = p.join(s.dataDir.path, 'minutas.db');
    final key = await s.vault.databaseKey();
    try {
      s.db = AppDatabase.open(dbPath, encryptionKey: key);
    } on StateError catch (e) {
      // La biblioteca nativa sin cifrado: se informa claramente y se usa sin cifrar.
      s.encryptionWarning = 'La base de datos no pudo cifrarse: $e';
      s.db = AppDatabase.open(dbPath);
    }
    s.repo = Repository(s.db, s.vault);
    s.store = FileStore(Directory(p.join(s.dataDir.path, 'archivos')), s.vault);
    s.system = SystemInfo(s.dataDir.path)..startMonitoring();
    s.models = ModelManager(Directory(p.join(s.dataDir.path, 'modelos')), freeBytes: () => s.system.cachedFreeBytes ?? (1 << 62));
    s.packager = DataPackager(s.repo, s.store);
    s.jobs = JobQueue(s.db);
    registerProcessingHandlers(s);
    s.interruptedJobs.addAll(s.jobs.recoverAfterRestart());
    await s._recoverRecordings();
    await s._installBuiltInTemplates();
    unawaited(s.jobs.pump());
    instance = s;
    return s;
  }

  Directory recordingDirFor(String meetingId) => Directory(p.join(recordingsDir.path, meetingId));

  /// Recupera grabaciones interrumpidas y las incorpora al almacén cifrado.
  Future<void> _recoverRecordings() async {
    for (final d in recordingsDir.listSync().whereType<Directory>()) {
      final report = recoverRecording(d);
      final mf = File(p.join(d.path, 'recording.json'));
      if (!mf.existsSync()) continue;
      final manifest = RecordingManifest.fromJson((jsonDecode(mf.readAsStringSync()) as Map).cast());
      final meeting = repo.meeting(manifest.meetingId);
      if (meeting == null) continue;
      await ingestRecording(d, manifest);
      if (report != null) {
        meeting.status = MeetingStatus.recorded;
        repo.saveMeeting(meeting);
        recoveryNotices.add(RecoveryNotice(meeting.id, meeting.title, report.explain()));
      }
    }
  }

  /// Mueve los segmentos de una grabación finalizada o recuperada al almacén (cifrados) y borra los temporales.
  Future<void> ingestRecording(Directory dir, RecordingManifest m) async {
    final existing = repo.meetingAssets(m.meetingId, kind: 'meeting_segment');
    var baseIndex = existing.length;
    var baseOffset = existing.fold<int>(0, (a, s) => a + s.durationMs);
    for (final s in m.segments) {
      final f = File(p.join(dir.path, s.fileName));
      if (!f.existsSync()) continue;
      final bytes = f.readAsBytesSync();
      final idx = baseIndex++;
      final a = await store.putBytes(bytes, relativePath: 'meetings/${m.meetingId}/seg_${idx.toString().padLeft(5, '0')}.wav', kind: 'meeting_segment', meetingId: m.meetingId, durationMs: s.durationMs, segmentIndex: idx, offsetMs: baseOffset);
      baseOffset += s.durationMs;
      repo.addAsset(a);
    }
    // Eventos (pausas, interrupciones) y marcadores quedan en el registro de la reunión.
    for (final e in m.events.where((e) => e['type'] == 'marker')) {
      repo.addMarker(Marker(id: const Uuid().v4(), meetingId: m.meetingId, atMs: (e['atMs'] as int?) ?? 0, label: (e['label'] as String?) ?? 'Marcador', note: (e['note'] as String?) ?? ''));
    }
    dir.deleteSync(recursive: true);
  }

  Future<void> _installBuiltInTemplates() async {
    final existing = repo.templates().where((t) => t.isBuiltIn).map((t) => t.id).toSet();
    const builtins = {
      'builtin-ejecutiva': ('Minuta ejecutiva (ejemplo)', 'Resumen, decisiones, tabla de tareas y diagrama.', 'assets/templates/ejecutiva.docx'),
      'builtin-formal': ('Acta formal (ejemplo)', 'Acta con asistentes, orden del día, resoluciones y firmas.', 'assets/templates/formal.docx'),
    };
    for (final e in builtins.entries) {
      if (existing.contains(e.key)) continue;
      final bytes = (await rootBundle.load(e.value.$3)).buffer.asUint8List();
      await addTemplate(bytes, name: e.value.$1, description: e.value.$2, id: e.key, builtIn: true);
    }
  }

  Future<TemplateRecord> addTemplate(Uint8List bytes, {required String name, required String description, String? id, bool builtIn = false, int version = 1}) async {
    final insp = inspectTemplate(bytes); // valida y rechaza macros/formatos no admitidos
    final tid = id ?? const Uuid().v4();
    final asset = await store.putBytes(bytes, relativePath: 'templates/$tid-v$version.docx', kind: 'template');
    final t = TemplateRecord(
      id: tid,
      name: name,
      description: description,
      version: version,
      assetId: asset.id,
      fieldsJson: jsonEncode({'fields': insp.fields.toList(), 'blocks': insp.blocks.toList(), 'images': insp.images.toList(), 'contentControls': insp.contentControls.toList(), 'warnings': insp.warnings}),
      isBuiltIn: builtIn,
    );
    repo.saveTemplate(t, asset);
    return t;
  }

  /// Elimina una reunión y sus archivos locales.
  void deleteMeeting(String id) {
    for (final a in repo.deleteMeeting(id)) {
      store.delete(a);
    }
    final rec = recordingDirFor(id);
    if (rec.existsSync()) rec.deleteSync(recursive: true);
  }

  void deletePerson(String id) {
    for (final a in repo.deletePerson(id)) {
      store.delete(a);
    }
  }

  /// Retención configurable: elimina el audio de reuniones más antiguas que N días (conserva texto y minutas).
  int applyAudioRetention() {
    final days = int.tryParse(repo.setting('retention.audio_days') ?? '') ?? 0;
    if (days <= 0) return 0;
    final limit = DateTime.now().subtract(Duration(days: days)).toUtc().millisecondsSinceEpoch;
    var n = 0;
    for (final m in repo.meetings().where((m) => m.scheduledAt < limit)) {
      for (final a in repo.meetingAssets(m.id, kind: 'meeting_segment')) {
        store.delete(a);
        db.db.execute('DELETE FROM audio_assets WHERE id = ?', [a.id]);
        n++;
      }
    }
    return n;
  }
}
