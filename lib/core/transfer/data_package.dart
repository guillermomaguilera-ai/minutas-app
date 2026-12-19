// Paquetes protegidos para trasladar reuniones entre dispositivos y para copias de
// seguridad. Formato (.minuta):
//   zip con entradas cifradas individualmente (AES-256-GCM, clave derivada de la
//   contraseña con PBKDF2-SHA256, 210.000 iteraciones):
//     header.json   (sin cifrar: formato, versión, sal, alcance; sin datos de reuniones)
//     data.bin      (JSON cifrado con filas de la base)
//     files/<id>    (archivos cifrados; SHA-256 del contenido en claro en data.bin)
// La importación nunca sobrescribe datos existentes: detecta conflictos y ofrece
// importar como copia u omitir.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

import '../crypto/vault.dart';
import '../db/repository.dart';
import '../model/entities.dart';
import '../storage/file_store.dart';

const packageFormat = 'minutas-paquete';
const packageVersion = 1;
const _maxPackageBytes = 4 * 1024 * 1024 * 1024; // 4 GB
const _uuid = Uuid();

enum PackageScope { meetings, fullBackup }

enum ConflictKind { none, identical, different }

enum ConflictResolution { skip, importAsCopy }

class PackageMeetingInfo {
  PackageMeetingInfo(this.id, this.title, this.contentHash, this.conflict);
  final String id;
  final String title;
  final String contentHash;
  final ConflictKind conflict;
}

class PackagePreview {
  PackagePreview(this.scope, this.exportedAt, this.meetings, this.personCount, this.voiceProfileCount, this.fileCount);
  final PackageScope scope;
  final String exportedAt;
  final List<PackageMeetingInfo> meetings;
  final int personCount;
  final int voiceProfileCount;
  final int fileCount;
}

class ImportReport {
  final imported = <String>[];
  final skippedIdentical = <String>[];
  final skippedConflicts = <String>[];
  final importedAsCopy = <String, String>{};
  final personsAdded = <String>[];
  final personsKeptLocal = <String>[];
  final problems = <String>[];
}

const _meetingTables = ['speaker_clusters', 'transcript_versions', 'transcript_segments', 'corrections', 'markers', 'minute_versions', 'export_jobs', 'photos'];

class DataPackager {
  DataPackager(this.repo, this.store);
  final Repository repo;
  final FileStore store;
  final _aes = AesGcm.with256bits();

  /// Hash estable del contenido de una reunión (para detectar conflictos).
  String meetingContentHash(String meetingId) {
    final b = StringBuffer();
    final m = repo.db.query('SELECT * FROM meetings WHERE id = ?', [meetingId]).single..remove('updated_at')..remove('content_hash')..remove('status');
    b.write(jsonEncode(m));
    for (final t in ['transcript_segments', 'minute_versions', 'speaker_clusters']) {
      b.write(jsonEncode(repo.db.query('SELECT * FROM $t WHERE meeting_id = ? ORDER BY id', [meetingId])));
    }
    for (final a in repo.meetingAssets(meetingId)) {
      b.write(a.sha256);
    }
    return sha256Hex(utf8.encode(b.toString()));
  }

  Future<Uint8List> _enc(SecretKey k, List<int> plain) async {
    final box = await _aes.encrypt(plain, secretKey: k);
    return Uint8List.fromList([...box.nonce, ...box.cipherText, ...box.mac.bytes]);
  }

  Future<Uint8List> _dec(SecretKey k, List<int> data) async {
    try {
      return Uint8List.fromList(await _aes.decrypt(SecretBox(data.sublist(12, data.length - 16), nonce: data.sublist(0, 12), mac: Mac(data.sublist(data.length - 16))), secretKey: k));
    } on SecretBoxAuthenticationError {
      throw const FormatException('Contraseña incorrecta o paquete alterado.');
    }
  }

  /// Exporta reuniones (o todo, para respaldo) a [out].
  Future<void> export(File out, String password, {PackageScope scope = PackageScope.meetings, List<String> meetingIds = const [], bool includeVoiceProfiles = false}) async {
    if (password.length < 8) throw ArgumentError('La contraseña debe tener al menos 8 caracteres.');
    final salt = randomBytes(16);
    final key = await Vault.keyFromPassword(password, salt);
    final ids = scope == PackageScope.fullBackup ? repo.meetings().map((m) => m.id).toList() : meetingIds;
    final data = <String, Object?>{'tables': <String, List<Map<String, Object?>>>{}};
    final tables = data['tables'] as Map<String, List<Map<String, Object?>>>;
    List<Map<String, Object?>> rowsOf(String sql, [List<Object?> args = const []]) => repo.db.query(sql, args);
    final assetRows = <Map<String, Object?>>[];
    final meetingsInfo = <Map<String, Object?>>[];
    for (final id in ids) {
      final hash = meetingContentHash(id);
      tables.putIfAbsent('meetings', () => []).addAll(rowsOf('SELECT * FROM meetings WHERE id = ?', [id]).map((r) => {...r, 'content_hash': hash}));
      for (final t in _meetingTables) {
        tables.putIfAbsent(t, () => []).addAll(rowsOf('SELECT * FROM $t WHERE meeting_id = ?', [id]));
      }
      tables.putIfAbsent('meeting_participants', () => []).addAll(rowsOf('SELECT * FROM meeting_participants WHERE meeting_id = ?', [id]));
      assetRows.addAll(rowsOf('SELECT * FROM audio_assets WHERE meeting_id = ?', [id]));
      final title = rowsOf('SELECT title FROM meetings WHERE id = ?', [id]).single['title'];
      meetingsInfo.add({'id': id, 'title': title, 'contentHash': hash});
    }
    // Personas referenciadas (o todas en respaldo completo).
    final personIds = scope == PackageScope.fullBackup
        ? repo.persons().map((p) => p.id).toSet()
        : {
            ...tables['meeting_participants']!.map((r) => r['person_id'] as String),
            ...tables['speaker_clusters']!.map((r) => r['person_id']).whereType<String>(),
            ...tables['transcript_segments']!.map((r) => r['speaker_override_person_id']).whereType<String>(),
          };
    tables['persons'] = [for (final pid in personIds) ...rowsOf('SELECT * FROM persons WHERE id = ?', [pid])];
    if (includeVoiceProfiles || scope == PackageScope.fullBackup) {
      tables['consent_records'] = [for (final pid in personIds) ...rowsOf('SELECT * FROM consent_records WHERE person_id = ?', [pid])];
      final profiles = <Map<String, Object?>>[];
      for (final v in await repo.voiceProfiles()) {
        if (!personIds.contains(v.personId)) continue;
        profiles.add({'id': v.id, 'person_id': v.personId, 'model_id': v.modelId, 'model_version': v.modelVersion, 'embedding': base64Encode(floatsToBytes(v.embedding)), 'sample_ids': jsonEncode(v.sampleIds), 'created_at': v.createdAt});
      }
      tables['voice_profiles_plain'] = profiles;
    }
    if (scope == PackageScope.fullBackup) {
      tables['voice_samples'] = rowsOf('SELECT * FROM voice_samples');
      tables['glossary_terms'] = rowsOf('SELECT * FROM glossary_terms');
      tables['templates'] = rowsOf('SELECT * FROM templates');
      tables['settings'] = rowsOf("SELECT * FROM settings WHERE key NOT LIKE 'secret.%'");
      assetRows.addAll(rowsOf("SELECT * FROM audio_assets WHERE meeting_id IS NULL"));
    }
    tables['audio_assets'] = assetRows.map((r) => {...r, 'encrypted': 0}).toList();

    final arc = Archive();
    final header = utf8.encode(jsonEncode({
      'format': packageFormat,
      'version': packageVersion,
      'scope': scope.name,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'salt': base64Encode(salt),
      'kdf': 'pbkdf2-sha256-210000',
      'cipher': 'aes-256-gcm',
    }));
    arc.addFile(ArchiveFile('header.json', header.length, header));
    data['meetings'] = meetingsInfo;
    final dataBytes = await _enc(key, utf8.encode(jsonEncode(data)));
    arc.addFile(ArchiveFile('data.bin', dataBytes.length, dataBytes));
    for (final r in assetRows) {
      final a = AudioAsset.fromRow(r);
      final plain = await store.read(a);
      final enc = await _enc(key, plain);
      arc.addFile(ArchiveFile('files/${a.id}', enc.length, enc)..compression = CompressionType.none);
    }
    final tmp = File('${out.path}.tmp');
    tmp.writeAsBytesSync(ZipEncoder().encode(arc), flush: true);
    tmp.renameSync(out.path);
  }

  Future<(Archive, Map<String, Object?>, SecretKey, Map<String, Object?>)> _open(File f, String password) async {
    if (!f.existsSync()) throw ArgumentError('No existe el archivo.');
    if (f.lengthSync() > _maxPackageBytes) throw ArgumentError('El paquete supera el tamaño máximo admitido.');
    final Archive arc;
    try {
      arc = ZipDecoder().decodeStream(InputMemoryStream(f.readAsBytesSync()));
    } on Object {
      throw const FormatException('El archivo no es un paquete válido o está dañado.');
    }
    final hf = arc.findFile('header.json');
    final df = arc.findFile('data.bin');
    if (hf == null || df == null) throw const FormatException('El archivo no es un paquete de Minutas.');
    for (final e in arc.files) {
      if (!(e.name == 'header.json' || e.name == 'data.bin' || RegExp(r'^files/[0-9a-f-]{36}$').hasMatch(e.name))) {
        throw FormatException('Entrada no permitida en el paquete: ${e.name}');
      }
    }
    final header = (jsonDecode(utf8.decode(hf.content)) as Map).cast<String, Object?>();
    if (header['format'] != packageFormat) throw const FormatException('Formato de paquete desconocido.');
    if ((header['version'] as int) > packageVersion) throw const FormatException('El paquete fue creado por una versión más nueva de la aplicación.');
    final key = await Vault.keyFromPassword(password, base64Decode(header['salt'] as String));
    final data = (jsonDecode(utf8.decode(await _dec(key, df.content))) as Map).cast<String, Object?>();
    return (arc, header, key, data);
  }

  ConflictKind _conflictFor(String id, String hash) {
    if (repo.meeting(id) == null) return ConflictKind.none;
    return meetingContentHash(id) == hash ? ConflictKind.identical : ConflictKind.different;
  }

  Future<PackagePreview> preview(File f, String password) async {
    final (arc, header, _, data) = await _open(f, password);
    final tables = (data['tables'] as Map).cast<String, Object?>();
    final ms = (data['meetings'] as List).cast<Map>().map((m) => PackageMeetingInfo(m['id'] as String, m['title'] as String, m['contentHash'] as String, _conflictFor(m['id'] as String, m['contentHash'] as String))).toList();
    return PackagePreview(PackageScope.values.byName(header['scope'] as String), header['exportedAt'] as String, ms, (tables['persons'] as List? ?? []).length,
        (tables['voice_profiles_plain'] as List? ?? []).length, arc.files.where((e) => e.name.startsWith('files/')).length);
  }

  /// Verifica un respaldo: descifra todo y comprueba la suma de cada archivo. Devuelve problemas (vacío = válido).
  Future<List<String>> verify(File f, String password) async {
    final problems = <String>[];
    final (arc, _, key, data) = await _open(f, password);
    final tables = (data['tables'] as Map).cast<String, Object?>();
    for (final r in (tables['audio_assets'] as List).cast<Map>()) {
      final e = arc.findFile('files/${r['id']}');
      if (e == null) {
        problems.add('Falta el archivo ${r['relative_path']}');
        continue;
      }
      try {
        final plain = await _dec(key, e.content);
        if (sha256Hex(plain) != r['sha256']) problems.add('Suma incorrecta: ${r['relative_path']}');
      } on FormatException {
        problems.add('No se pudo descifrar ${r['relative_path']}');
      }
    }
    return problems;
  }

  Future<ImportReport> import(File f, String password, {Map<String, ConflictResolution> resolutions = const {}}) async {
    final (arc, _, key, data) = await _open(f, password);
    final tables = (data['tables'] as Map).map((k, v) => MapEntry(k as String, (v as List).map((r) => (r as Map).cast<String, Object?>()).toList()));
    final report = ImportReport();
    // Verificar archivos antes de tocar la base.
    final files = <String, Uint8List>{};
    for (final r in tables['audio_assets'] ?? const <Map<String, Object?>>[]) {
      final e = arc.findFile('files/${r['id']}');
      if (e == null) throw FormatException('Falta el archivo ${r['relative_path']} en el paquete.');
      final plain = await _dec(key, e.content);
      if (sha256Hex(plain) != r['sha256']) throw FormatException('Archivo dañado en el paquete: ${r['relative_path']}');
      files[r['id'] as String] = plain;
    }

    // Personas: por id; si ya existe, se conserva la local (sin sobrescribir).
    final personMap = <String, String>{};
    for (final p in tables['persons'] ?? const <Map<String, Object?>>[]) {
      final id = p['id'] as String;
      personMap[id] = id;
      if (repo.person(id) == null) {
        repo.db.insert('persons', p);
        report.personsAdded.add(p['display_name'] as String);
      } else {
        report.personsKeptLocal.add(p['display_name'] as String);
      }
    }
    for (final c in tables['consent_records'] ?? const <Map<String, Object?>>[]) {
      if (repo.db.query('SELECT 1 FROM consent_records WHERE id = ?', [c['id']]).isEmpty) repo.db.insert('consent_records', c);
    }
    for (final v in tables['voice_profiles_plain'] ?? const <Map<String, Object?>>[]) {
      final pid = v['person_id'] as String;
      final exists = repo.db.query('SELECT 1 FROM voice_profiles WHERE person_id = ? AND model_id = ?', [pid, v['model_id']]).isNotEmpty;
      if (exists || !repo.hasActiveVoiceConsent(pid)) continue;
      await repo.saveVoiceProfile(VoiceProfile(
          id: v['id'] as String,
          personId: pid,
          modelId: v['model_id'] as String,
          modelVersion: v['model_version'] as String,
          embedding: bytesToFloats(base64Decode(v['embedding'] as String)),
          sampleIds: (jsonDecode(v['sample_ids'] as String) as List).cast<String>()));
    }

    for (final m in tables['meetings'] ?? const <Map<String, Object?>>[]) {
      final id = m['id'] as String;
      final conflict = _conflictFor(id, m['content_hash'] as String);
      if (conflict == ConflictKind.identical) {
        report.skippedIdentical.add(m['title'] as String);
        continue;
      }
      final idMap = <String, String>{};
      String mapId(String? old) => old == null ? '' : idMap.putIfAbsent(old, () => conflict == ConflictKind.different ? _uuid.v4() : old);
      if (conflict == ConflictKind.different) {
        if ((resolutions[id] ?? ConflictResolution.skip) == ConflictResolution.skip) {
          report.skippedConflicts.add(m['title'] as String);
          continue;
        }
      }
      repo.db.transaction(() {
        final newId = mapId(id);
        final row = {...m, 'id': newId};
        if (conflict == ConflictKind.different) row['title'] = '${m['title']} (copia importada)';
        repo.db.insert('meetings', row);
        for (final t in ['speaker_clusters', 'transcript_versions', 'transcript_segments', 'corrections', 'markers', 'minute_versions']) {
          // (las fotos se insertan después de sus archivos)
          for (final r0 in (tables[t] ?? const []).where((r) => r['meeting_id'] == id)) {
            final r = {...r0, 'meeting_id': newId};
            if (r.containsKey('id')) r['id'] = mapId(r0['id'] as String);
            if (t == 'transcript_segments') {
              if (r0['cluster_id'] != null) r['cluster_id'] = mapId(r0['cluster_id'] as String);
              if (r0['parent_id'] != null) r['parent_id'] = mapId(r0['parent_id'] as String);
            }
            if (t == 'minute_versions' && r0['parent_id'] != null) r['parent_id'] = mapId(r0['parent_id'] as String);
            if (t == 'minute_versions') {
              var json = r['document_json'] as String;
              for (final ph in (tables['photos'] ?? const []).where((x) => x['meeting_id'] == id)) {
                json = json.replaceAll('"${ph['id']}"', '"${mapId(ph['id'] as String)}"');
              }
              r['document_json'] = json;
            }
            repo.db.insert(t, r);
          }
        }
        for (final mp in (tables['meeting_participants'] ?? const []).where((r) => r['meeting_id'] == id)) {
          repo.db.insert('meeting_participants', {'meeting_id': newId, 'person_id': personMap[mp['person_id']] ?? mp['person_id']});
        }
      });
      for (final a0 in (tables['audio_assets'] ?? const []).where((r) => r['meeting_id'] == id)) {
        final newAssetId = mapId(a0['id'] as String);
        final rel = 'meetings/${mapId(id)}/${safeFileName((a0['relative_path'] as String).split('/').last)}';
        final a = await store.putBytes(files[a0['id']]!, relativePath: rel, kind: a0['kind'] as String, meetingId: mapId(id), durationMs: a0['duration_ms'] as int, sampleRate: a0['sample_rate'] as int, segmentIndex: a0['segment_index'] as int?, offsetMs: a0['offset_ms'] as int);
        repo.addAsset(AudioAsset(id: newAssetId, kind: a.kind, relativePath: a.relativePath, sha256: a.sha256, sizeBytes: a.sizeBytes, meetingId: a.meetingId, durationMs: a.durationMs, sampleRate: a.sampleRate, encrypted: a.encrypted, segmentIndex: a.segmentIndex, offsetMs: a.offsetMs));
      }
      // Fotos: después de sus archivos (clave foránea al archivo cifrado).
      for (final ph in (tables['photos'] ?? const []).where((r) => r['meeting_id'] == id)) {
        repo.db.insert('photos', {...ph, 'id': mapId(ph['id'] as String), 'meeting_id': mapId(id), 'asset_id': mapId(ph['asset_id'] as String)});
      }
      repo.reindexMeeting(mapId(id));
      if (conflict == ConflictKind.different) {
        report.importedAsCopy[m['title'] as String] = mapId(id);
      } else {
        report.imported.add(m['title'] as String);
      }
    }
    // Respaldo completo: glosario, plantillas y archivos sin reunión.
    for (final g in tables['glossary_terms'] ?? const <Map<String, Object?>>[]) {
      if (repo.db.query('SELECT 1 FROM glossary_terms WHERE id = ?', [g['id']]).isEmpty) repo.db.insert('glossary_terms', g);
    }
    for (final a0 in (tables['audio_assets'] ?? const []).where((r) => r['meeting_id'] == null)) {
      if (repo.asset(a0['id'] as String) != null) continue;
      final a = await store.putBytes(files[a0['id']]!, relativePath: a0['relative_path'] as String, kind: a0['kind'] as String);
      repo.addAsset(AudioAsset(id: a0['id'] as String, kind: a.kind, relativePath: a.relativePath, sha256: a.sha256, sizeBytes: a.sizeBytes, encrypted: a.encrypted));
    }
    for (final t in tables['templates'] ?? const <Map<String, Object?>>[]) {
      if (repo.db.query('SELECT 1 FROM templates WHERE id = ?', [t['id']]).isEmpty && repo.asset(t['asset_id'] as String) != null) repo.db.insert('templates', t);
    }
    for (final s in tables['voice_samples'] ?? const <Map<String, Object?>>[]) {
      if (repo.db.query('SELECT 1 FROM voice_samples WHERE id = ?', [s['id']]).isEmpty && repo.person(s['person_id'] as String) != null) {
        repo.db.insert('voice_samples', {...s, 'audio_asset_id': s['audio_asset_id'] != null && repo.asset(s['audio_asset_id'] as String) != null ? s['audio_asset_id'] : null});
      }
    }
    return report;
  }
}
