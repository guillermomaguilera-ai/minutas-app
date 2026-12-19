// Base de datos local transaccional (SQLite / SQLite3MultipleCiphers) con
// migraciones versionadas mediante PRAGMA user_version.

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
CREATE VIRTUAL TABLE search_index USING fts5(
  body,
  meeting_id UNINDEXED,
  ref_kind UNINDEXED,
  ref_id UNINDEXED,
  at_ms UNINDEXED,
  tokenize = 'unicode61 remove_diacritics 2'
);
''');
  },
];

int get schemaVersion => migrations.length;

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
    db.execute('PRAGMA foreign_keys = ON');
    db.execute('PRAGMA journal_mode = WAL');
    db.execute('PRAGMA synchronous = NORMAL');
    final adb = AppDatabase._(db);
    adb.migrate();
    return adb;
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

  void insert(String table, Map<String, Object?> row, {bool replace = false}) {
    final cols = row.keys.toList();
    final sql = '${replace ? 'INSERT OR REPLACE' : 'INSERT'} INTO $table (${cols.join(',')}) '
        'VALUES (${List.filled(cols.length, '?').join(',')})';
    db.execute(sql, row.values.toList());
  }

  void update(String table, Map<String, Object?> row, String where, List<Object?> args) {
    final sets = row.keys.map((k) => '$k = ?').join(', ');
    db.execute('UPDATE $table SET $sets WHERE $where', [...row.values, ...args]);
  }

  List<Map<String, Object?>> query(String sql, [List<Object?> args = const []]) =>
      db.select(sql, args).map((r) => Map<String, Object?>.from(r)).toList();

  void close() => db.dispose();
}
