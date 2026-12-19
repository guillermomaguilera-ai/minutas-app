// Composición de servicios de la aplicación (un único punto de arranque).

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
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
import 'llm_service.dart';
import 'processing.dart';

class RecoveryNotice {
  RecoveryNotice(this.meetingId, this.title, this.message);
  final String? meetingId;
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
  late final LlmService llm;
  final recoveryNotices = <RecoveryNotice>[];
  final interruptedJobs = <ProcessingJob>[];
  String? encryptionWarning;
  // Se mantiene abierto mientras viva el proceso (bloqueo de instancia única).
  // ignore: unused_field
  RandomAccessFile? _lock;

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
    // Una sola instancia por carpeta de datos: dos procesos sobre la misma base pueden dañarla.
    try {
      s._lock = File(p.join(s.dataDir.path, 'minutas.lock')).openSync(mode: FileMode.write)..lockSync(FileLock.exclusive);
    } on FileSystemException {
      throw StateError('Minutas ya está abierta en otra ventana. Cierre esa ventana (o espere unos segundos) y vuelva a intentar.');
    }
    try {
      final (db, notice) = AppDatabase.openChecked(dbPath,
          encryptionKey: key, backupDir: () => Directory(p.join(s.dataDir.path, 'respaldos', 'base-${DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first}')));
      s.db = db;
      if (notice != null) s.recoveryNotices.add(RecoveryNotice(null, 'Base de datos reparada', notice));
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
    s.llm = LlmService(s.repo, s.models);
    s.repo.ensureSearchIndex();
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
    final startOffset = baseOffset;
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
      repo.addMarker(Marker(id: const Uuid().v4(), meetingId: m.meetingId, atMs: startOffset + ((e['atMs'] as int?) ?? 0), label: (e['label'] as String?) ?? 'Marcador', note: (e['note'] as String?) ?? ''));
    }
    dir.deleteSync(recursive: true);
  }

  Future<void> _installBuiltInTemplates() async {
    // Las plantillas de ejemplo se actualizan con cada versión de la app (v2: notas propias y fotos).
    const builtinVersion = 2;
    final upgrade = repo.setting('templates.builtin_version') != '$builtinVersion';
    final current = {for (final t in repo.templates().where((t) => t.isBuiltIn)) t.id: t};
    final existing = upgrade ? <String>{} : current.keys.toSet();
    const builtins = {
      'builtin-ejecutiva': ('Minuta ejecutiva (ejemplo)', 'Resumen, decisiones, tareas, notas propias, diagrama e imágenes.', 'assets/templates/ejecutiva.docx'),
      'builtin-formal': ('Acta formal (ejemplo)', 'Acta con asistentes, orden del día, resoluciones, notas, imágenes y firmas.', 'assets/templates/formal.docx'),
    };
    for (final e in builtins.entries) {
      if (existing.contains(e.key)) continue;
      final bytes = (await rootBundle.load(e.value.$3)).buffer.asUint8List();
      final old = current[e.key];
      await addTemplate(bytes, name: e.value.$1, description: e.value.$2, id: e.key, builtIn: true, version: builtinVersion);
      if (old != null && old.assetId != repo.templates().firstWhere((t) => t.id == e.key).assetId) {
        final a = repo.asset(old.assetId);
        if (a != null) {
          store.delete(a);
          db.db.execute('DELETE FROM audio_assets WHERE id = ?', [a.id]);
        }
      }
    }
    repo.setSetting('templates.builtin_version', '$builtinVersion');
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

  /// Agrega una foto (pizarra, presentación, captura) a la reunión: se reduce a un
  /// máximo de 2000 px, se guarda como JPEG y se cifra en reposo.
  Future<MeetingPhoto> addPhoto(String meetingId, Uint8List original, {int? atMs, String source = 'file', String caption = ''}) async {
    final prepared = await Isolate.run(() => preparePhoto(original));
    final id = const Uuid().v4();
    final asset = await store.putBytes(prepared.$1, relativePath: 'meetings/$meetingId/photo_$id.jpg', kind: 'photo', meetingId: meetingId);
    repo.addAsset(asset);
    final ph = MeetingPhoto(id: id, meetingId: meetingId, assetId: asset.id, atMs: atMs, caption: caption, width: prepared.$2, height: prepared.$3, source: source);
    repo.addPhoto(ph);
    return ph;
  }

  Future<Uint8List> photoBytes(MeetingPhoto p) async => store.read(repo.asset(p.assetId)!);

  void deletePhoto(String id) {
    final a = repo.deletePhoto(id);
    if (a != null) store.delete(a);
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

/// Decodifica, orienta según EXIF, reduce y recodifica como JPEG. Devuelve (bytes, ancho, alto).
(Uint8List, int, int) preparePhoto(Uint8List original) {
  final decoded = img.decodeImage(original);
  if (decoded == null) throw const FormatException('El archivo no es una imagen admitida (JPEG, PNG, BMP, GIF o WebP).');
  var im = img.bakeOrientation(decoded);
  const maxSide = 2000;
  if (im.width > maxSide || im.height > maxSide) {
    im = im.width >= im.height ? img.copyResize(im, width: maxSide) : img.copyResize(im, height: maxSide);
  }
  return (Uint8List.fromList(img.encodeJpg(im, quality: 85)), im.width, im.height);
}
