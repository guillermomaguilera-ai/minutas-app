// Almacén de archivos con referencias consistentes: cada archivo guardado tiene
// una fila en audio_assets con su ruta relativa, tamaño y SHA-256 del contenido
// en claro. Las escrituras son atómicas (archivo temporal + renombrado).

import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../crypto/vault.dart';
import '../model/entities.dart';

class IntegrityError implements Exception {
  IntegrityError(this.message);
  final String message;
  @override
  String toString() => message;
}

String sha256Hex(List<int> bytes) => sha256.convert(bytes).toString();

/// Valida un nombre de archivo importado (sin rutas, sin caracteres de control).
String safeFileName(String name, {int maxLength = 120}) {
  final base = p.basename(name.replaceAll('\\', '/'));
  final cleaned = base.replaceAll(RegExp(r'[\x00-\x1f<>:"/\\|?*]'), '_').trim();
  if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') throw ArgumentError('Nombre de archivo inválido.');
  return cleaned.length > maxLength ? cleaned.substring(cleaned.length - maxLength) : cleaned;
}

class FileStore {
  FileStore(this.root, this.vault);
  final Directory root;
  final Vault vault;

  File fileFor(String relativePath) {
    final full = p.normalize(p.join(root.path, relativePath));
    if (!p.isWithin(root.path, full)) throw ArgumentError('Ruta fuera del almacén: $relativePath');
    return File(full);
  }

  Future<AudioAsset> putBytes(
    Uint8List plain, {
    required String relativePath,
    required String kind,
    String? meetingId,
    bool encrypt = true,
    int durationMs = 0,
    int sampleRate = 16000,
    int? segmentIndex,
    int offsetMs = 0,
  }) async {
    final f = fileFor(relativePath);
    f.parent.createSync(recursive: true);
    final data = encrypt ? await vault.encrypt(plain) : plain;
    final tmp = File('${f.path}.tmp');
    tmp.writeAsBytesSync(data, flush: true);
    tmp.renameSync(f.path);
    return AudioAsset(
      id: const Uuid().v4(),
      kind: kind,
      relativePath: relativePath,
      sha256: sha256Hex(plain),
      sizeBytes: plain.length,
      meetingId: meetingId,
      durationMs: durationMs,
      sampleRate: sampleRate,
      encrypted: encrypt,
      segmentIndex: segmentIndex,
      offsetMs: offsetMs,
    );
  }

  /// Lee y verifica la integridad (SHA-256 del contenido en claro).
  Future<Uint8List> read(AudioAsset a) async {
    final f = fileFor(a.relativePath);
    if (!f.existsSync()) throw IntegrityError('Falta el archivo ${a.relativePath}.');
    final raw = f.readAsBytesSync();
    final plain = a.encrypted ? await vault.decrypt(raw) : raw;
    if (sha256Hex(plain) != a.sha256) throw IntegrityError('El archivo ${a.relativePath} está dañado (suma de verificación distinta).');
    return plain;
  }

  /// Escribe una copia descifrada temporal (para reproducir o procesar). El llamador la borra.
  Future<File> materialize(AudioAsset a, Directory tmpDir) async {
    final bytes = await read(a);
    final out = File(p.join(tmpDir.path, '${a.id}${p.extension(a.relativePath)}'));
    out.parent.createSync(recursive: true);
    out.writeAsBytesSync(bytes, flush: true);
    return out;
  }

  Future<List<String>> verify(Iterable<AudioAsset> assets) async {
    final problems = <String>[];
    for (final a in assets) {
      try {
        await read(a);
      } on Object catch (e) {
        problems.add(e.toString());
      }
    }
    return problems;
  }

  void delete(AudioAsset a) {
    final f = fileFor(a.relativePath);
    if (f.existsSync()) f.deleteSync();
  }
}
