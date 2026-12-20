// Base de datos local transaccional (SQLite / SQLite3MultipleCiphers) con
// migraciones versionadas mediante PRAGMA user_version.

import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

typedef Migration = void Function(Database db);

/// Migraciones en orden. NUNCA modificar una migración publicada: agregar una nueva.
final List<Migration> migrations = [
  // v1: esquema inicial
  (db) {
    db.execute('''
CREATE TABLE meetings (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  scheduled_at INTEGER NOT NULL,
  location TEXT NOT NULL DEFAULT '',
  objective TEXT NOT NULL DEFAULT '',
  agenda TEXT NOT NULL DEFAULT '',
  manual_context TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL,
  language_code TEXT NOT NULL DEFAULT 'es',
  is_demo INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  content_hash TEXT
);
CREATE TABLE persons (
  id TEXT PRIMARY KEY,
  display_name TEXT NOT NULL,
  organization TEXT NOT NULL DEFAULT '',
  role TEXT NOT NULL DEFAULT '',
  notes TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE meeting_participants (
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  PRIMARY KEY (meeting_id, person_id)
);
CREATE TABLE consent_records (
  id TEXT PRIMARY KEY,
  person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  scope TEXT NOT NULL,
  statement TEXT NOT NULL,
  granted_by TEXT NOT NULL,
  granted_at INTEGER NOT NULL,
  revoked_at INTEGER
);
CREATE TABLE audio_assets (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  relative_path TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  meeting_id TEXT REFERENCES meetings(id) ON DELETE CASCADE,
  duration_ms INTEGER NOT NULL DEFAULT 0,
  sample_rate INTEGER NOT NULL DEFAULT 16000,
  encrypted INTEGER NOT NULL DEFAULT 0,
  segment_index INTEGER,
  offset_ms INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_assets_meeting ON audio_assets(meeting_id, segment_index);
CREATE TABLE voice_samples (
  id TEXT PRIMARY KEY,
  person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  duration_ms INTEGER NOT NULL,
  quality_json TEXT NOT NULL,
  audio_asset_id TEXT REFERENCES audio_assets(id) ON DELETE SET NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE voice_profiles (
  id TEXT PRIMARY KEY,
  person_id TEXT NOT NULL REFERENCES persons(id) ON DELETE CASCADE,
  model_id TEXT NOT NULL,
  model_version TEXT NOT NULL,
  embedding BLOB NOT NULL,
  sample_ids TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE speaker_clusters (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  label TEXT NOT NULL,
  person_id TEXT REFERENCES persons(id) ON DELETE SET NULL,
  match_score REAL,
  second_score REAL,
  match_model_id TEXT,
  assignment TEXT NOT NULL,
  review TEXT NOT NULL
);
CREATE TABLE transcript_versions (
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  version INTEGER NOT NULL,
  source TEXT NOT NULL,
  model_info TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  PRIMARY KEY (meeting_id, version)
);
CREATE TABLE transcript_segments (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  transcript_version INTEGER NOT NULL,
  start_ms INTEGER NOT NULL,
  end_ms INTEGER NOT NULL,
  text TEXT NOT NULL,
  cluster_id TEXT REFERENCES speaker_clusters(id) ON DELETE SET NULL,
  speaker_override_person_id TEXT REFERENCES persons(id) ON DELETE SET NULL,
  confidence REAL,
  flags TEXT NOT NULL DEFAULT '',
  origin TEXT NOT NULL,
  original_text TEXT,
  note TEXT NOT NULL DEFAULT '',
  parent_id TEXT
);
CREATE INDEX idx_segments_meeting ON transcript_segments(meeting_id, transcript_version, start_ms);
CREATE TABLE corrections (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  payload TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE markers (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  at_ms INTEGER NOT NULL,
  label TEXT NOT NULL,
  note TEXT NOT NULL DEFAULT '',
  created_at INTEGER NOT NULL
);
CREATE TABLE glossary_terms (
  id TEXT PRIMARY KEY,
  term TEXT NOT NULL,
  category TEXT NOT NULL,
  variants TEXT NOT NULL DEFAULT ''
);
CREATE TABLE minute_versions (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  number INTEGER NOT NULL,
  parent_id TEXT,
  document_json TEXT NOT NULL,
  generator TEXT NOT NULL,
  reason TEXT NOT NULL,
  is_approved INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_minutes_meeting ON minute_versions(meeting_id, number);
CREATE TABLE templates (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  description TEXT NOT NULL,
  version INTEGER NOT NULL,
  asset_id TEXT NOT NULL REFERENCES audio_assets(id),
  fields_json TEXT NOT NULL,
  is_builtin INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
CREATE TABLE export_jobs (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  minute_version_id TEXT NOT NULL,
  template_id TEXT,
  output_path TEXT NOT NULL,
  warnings_json TEXT NOT NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE processing_jobs (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL,
  payload TEXT NOT NULL,
  meeting_id TEXT REFERENCES meetings(id) ON DELETE CASCADE,
  state TEXT NOT NULL,
  progress REAL,
  stage TEXT NOT NULL DEFAULT '',
  attempts INTEGER NOT NULL DEFAULT 0,
  max_attempts INTEGER NOT NULL DEFAULT 3,
  error TEXT,
  cancel_requested INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX idx_jobs_state ON processing_jobs(state, created_at);
CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
CREATE TABLE installed_models (
  id TEXT PRIMARY KEY,
  version TEXT NOT NULL,
  path TEXT NOT NULL,
  sha256 TEXT NOT NULL,
  size_bytes INTEGER NOT NULL,
  installed_at INTEGER NOT NULL,
  source TEXT NOT NULL
);
''');
  },
  // v2: fotos ancladas al minuto, índice de búsqueda de texto completo (FTS5) y
  // eliminación de marcadores al editar notas propias.
  (db) {
    db.execute('''
CREATE TABLE photos (
  id TEXT PRIMARY KEY,
  meeting_id TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  asset_id TEXT NOT NULL REFERENCES audio_assets(id) ON DELETE CASCADE,
  at_ms INTEGER,
  caption TEXT NOT NULL DEFAULT '',
  width INTEGER NOT NULL DEFAULT 0,
  height INTEGER NOT NULL DEFAULT 0,
  source TEXT NOT NULL DEFAULT 'file',
  created_at INTEGER NOT NULL
);
CREATE INDEX idx_photos_meeting ON photos(meeting_id, at_ms);
''');
    db.execute(searchIndexDdl);
  },
];

/// Índice de texto completo (derivado: se puede reconstruir en cualquier momento).
const searchIndexDdl = '''
CREATE VIRTUAL TABLE search_index USING fts5(
  body,
  meeting_id UNINDEXED,
  ref_kind UNINDEXED,
  ref_id UNINDEXED,
  at_ms UNINDEXED,
  tokenize = 'unicode61 remove_diacritics 2'
);
''';

int get schemaVersion => migrations.length;

class DatabaseDamaged implements Exception {
  DatabaseDamaged(this.backupPath, this.detail);
  final String backupPath;
  final String detail;
  @override
  String toString() => 'La base de datos está dañada y no se pudo reparar automáticamente. No se borró nada: '
      'hay una copia en $backupPath. Detalle técnico: $detail';
}

class AppDatabase {
  AppDatabase._(this.db);
  final Database db;

  /// Abre (o crea) la base. Si [encryptionKey] no es nulo y la biblioteca nativa es
  /// SQLite3MultipleCiphers, la base queda cifrada en reposo.
  static AppDatabase open(String path, {String? encryptionKey}) {
    final db = sqlite3.open(path);
    return _init(db, encryptionKey);
  }

  static AppDatabase inMemory() => _init(sqlite3.openInMemory(), null);

  /// Abre la base comprobando su integridad. Si está dañada, guarda una copia de la base
  /// y de sus archivos -wal/-shm en [backupDir] (nunca borra nada sin copiarlo antes) y
  /// prueba, en orden: (1) abrirla sin el registro WAL pendiente (se pierden sólo cambios
  /// de los últimos segundos que no se habían consolidado); (2) reconstruir el índice de
  /// búsqueda, que es derivado y se regenera solo. Devuelve la base y, si hubo reparación,
  /// un aviso para el usuario. Si nada funciona, lanza [DatabaseDamaged] con la ubicación
  /// de la copia.
  static (AppDatabase, String?) openChecked(String path, {String? encryptionKey, required Directory Function() backupDir}) {
    final sep = Platform.pathSeparator;
    String name(String suf) => '${File(path).uri.pathSegments.last}$suf';
    // Si quedó un registro WAL pendiente (cierre sin consolidar), se toma una instantánea ANTES de abrir:
    // al cerrar una conexión fallida SQLite consolida el WAL en la base, y si ese WAL es ajeno la daña.
    final wal = File('$path-wal');
    final snapDir = Directory('${File(path).parent.path}${sep}respaldos${sep}antes-de-abrir');
    final hasSnap = wal.existsSync() && wal.lengthSync() > 0 && File(path).existsSync();
    if (hasSnap) {
      if (snapDir.existsSync()) snapDir.deleteSync(recursive: true);
      snapDir.createSync(recursive: true);
      for (final suf in ['', '-wal', '-shm']) {
        final f = File('$path$suf');
        if (f.existsSync()) f.copySync('${snapDir.path}$sep${name(suf)}');
      }
    }
    AppDatabase? db;
    Object? firstError;
    try {
      db = open(path, encryptionKey: encryptionKey);
      final problem = db.quickCheck();
      if (problem == null) return (db, null);
      firstError = problem;
    } on SqliteException catch (e) {
      firstError = e;
    }
    db?.close();
    // Copia de seguridad del estado anterior (la instantánea previa si existe; si no, los archivos actuales).
    final bdir = backupDir()..createSync(recursive: true);
    for (final suf in ['', '-wal', '-shm']) {
      final src = hasSnap ? File('${snapDir.path}$sep${name(suf)}') : File('$path$suf');
      if (src.existsSync()) src.copySync('${bdir.path}$sep${name(suf)}');
    }
    // (1) Base tal como estaba antes de abrir, sin el WAL pendiente.
    if (hasSnap) File('${snapDir.path}$sep${name('')}').copySync(path);
    for (final suf in ['-wal', '-shm']) {
      final f = File('$path$suf');
      if (f.existsSync()) f.deleteSync();
    }
    try {
      db = open(path, encryptionKey: encryptionKey);
      final problem = db.quickCheck();
      if (problem == null) {
        return (db, 'La base de datos tenía cambios recientes dañados (probablemente por abrir la app dos veces a la vez o un cierre brusco). '
            'Se recuperó descartando sólo los últimos segundos sin consolidar. Copia de seguridad del estado anterior: ${bdir.path}');
      }
      // (2) El índice de búsqueda es derivado: se reconstruye.
      if (problem.contains('search_index')) {
        db.db.execute('DROP TABLE IF EXISTS search_index');
        db.db.execute(searchIndexDdl);
        db.db.execute("DELETE FROM settings WHERE key = 'search.index_version'");
        if (db.quickCheck() == null) {
          return (db, 'El índice de búsqueda estaba dañado y se reconstruyó. Sus reuniones no se modificaron. Copia de seguridad: ${bdir.path}');
        }
      }
      db.close();
      throw DatabaseDamaged(bdir.path, '$firstError / $problem');
    } on SqliteException catch (e) {
      db?.close();
      throw DatabaseDamaged(bdir.path, '$firstError / $e');
    }
  }

  /// null si la comprobación rápida de integridad da "ok"; si no, el detalle.
  String? quickCheck() {
    final rows = db.select('PRAGMA quick_check').map((r) => r.columnAt(0).toString()).toList();
    // Lectura real de tablas clave (detecta páginas dañadas que quick_check en WAL no siempre ve).
    db.select('SELECT count(*) FROM settings');
    db.select('SELECT count(*) FROM meetings');
    return rows.length == 1 && rows.first == 'ok' ? null : rows.take(5).join('; ');
  }

  static AppDatabase _init(Database db, String? key) {
    if (key != null) {
      final cipher = db.select('PRAGMA cipher').firstOrNull;
      if (cipher == null) {
        db.dispose();
        throw StateError('La biblioteca SQLite no admite cifrado (se esperaba SQLite3MultipleCiphers).');
      }
      final escaped = key.replaceAll("'", "''");
      db.execute("PRAGMA key = '$escaped'");
    }
    try {
      db.execute('PRAGMA foreign_keys = ON');
      db.execute('PRAGMA journal_mode = WAL');
      db.execute('PRAGMA synchronous = NORMAL');
      final adb = AppDatabase._(db);
      adb.migrate();
      return adb;
    } catch (_) {
      db.dispose(); // no dejar conexiones abiertas: impedirían reparar el archivo
      rethrow;
    }
  }

  bool get isEncryptionAvailable => db.select('PRAGMA cipher').isNotEmpty;

  int get userVersion => db.select('PRAGMA user_version').first.columnAt(0) as int;

  void migrate() {
    final current = userVersion;
    if (current > migrations.length) {
      throw StateError('La base de datos es de una versión más nueva de la app ($current > ${migrations.length}).');
    }
    for (var v = current; v < migrations.length; v++) {
      transaction(() {
        migrations[v](db);
        db.execute('PRAGMA user_version = ${v + 1}');
      });
    }
  }

  T transaction<T>(T Function() body) {
    db.execute('BEGIN IMMEDIATE');
    try {
      final r = body();
      db.execute('COMMIT');
      return r;
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  /// Inserta una fila. Con [replace] hace un "upsert" sobre la clave primaria (`id`, o `key`
  /// en settings): actualiza la fila existente EN SU LUGAR. No se usa `INSERT OR REPLACE`
  /// porque borra y vuelve a crear la fila, y eso dispara `ON DELETE CASCADE` sobre todos los
  /// datos dependientes (audio, notas, trabajos, perfiles de voz…).
  void insert(String table, Map<String, Object?> row, {bool replace = false}) {
    final cols = row.keys.toList();
    final values = 'VALUES (${List.filled(cols.length, '?').join(',')})';
    if (!replace) {
      db.execute('INSERT INTO $table (${cols.join(',')}) $values', row.values.toList());
      return;
    }
    final key = _primaryKey(table);
    if (key == null) {
      db.execute('INSERT OR REPLACE INTO $table (${cols.join(',')}) $values', row.values.toList());
      return;
    }
    final updates = cols.where((c) => !key.contains(c)).map((c) => '$c = excluded.$c').join(', ');
    db.execute(
        'INSERT INTO $table (${cols.join(',')}) $values ON CONFLICT(${key.join(',')}) DO ${updates.isEmpty ? 'NOTHING' : 'UPDATE SET $updates'}', row.values.toList());
  }

  final Map<String, List<String>?> _pkCache = {};
  List<String>? _primaryKey(String table) => _pkCache.putIfAbsent(table, () {
        final cols = db.select('PRAGMA table_info($table)').where((r) => (r['pk'] as int) > 0).toList()
          ..sort((a, b) => (a['pk'] as int).compareTo(b['pk'] as int));
        return cols.isEmpty ? null : cols.map((r) => r['name'] as String).toList();
      });

  void update(String table, Map<String, Object?> row, String where, List<Object?> args) {
    final sets = row.keys.map((k) => '$k = ?').join(', ');
    db.execute('UPDATE $table SET $sets WHERE $where', [...row.values, ...args]);
  }

  List<Map<String, Object?>> query(String sql, [List<Object?> args = const []]) =>
      db.select(sql, args).map((r) => Map<String, Object?>.from(r)).toList();

  void close() => db.dispose();
}
