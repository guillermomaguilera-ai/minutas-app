// Gestor de modelos: descarga inicial EXPLÍCITA (el usuario la inicia), importación
// manual para instalaciones sin conexión, verificación SHA-256 y estado.
// Después de instalar, nada de esta clase vuelve a usar la red.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/engines/contracts.dart';
import 'model_catalog.dart';

enum ModelStatus { missing, installed, corrupt, partial }

class ModelState {
  ModelState(this.descriptor, this.status, this.directory, this.problems);
  final ModelDescriptor descriptor;
  final ModelStatus status;
  final Directory directory;
  final List<String> problems;
}

class InsufficientStorage implements Exception {
  InsufficientStorage(this.neededBytes, this.freeBytes);
  final int neededBytes;
  final int freeBytes;
  @override
  String toString() =>
      'Espacio insuficiente: se necesitan ${(neededBytes / 1e6).toStringAsFixed(0)} MB y hay ${(freeBytes / 1e6).toStringAsFixed(0)} MB libres.';
}

Future<String> sha256OfFile(File f) async => (await sha256.bind(f.openRead()).first).toString();

/// SHA-256 calculado en otro isolate (archivos de cientos de MB sin bloquear la interfaz).
Future<String> sha256OfFileInBackground(String path) => Isolate.run(() => sha256OfFile(File(path)));

/// Descomprime un .tar.bz2 y extrae sólo los archivos [wanted] en [outDir]. Se ejecuta en otro
/// isolate: el decodificador bzip2 es sincrónico y tarda minutos con modelos grandes.
Future<void> extractTarBz2InBackground(String source, String outDir, Set<String> wanted) => Isolate.run(() {
      final tarPath = p.join(outDir, '_tmp.tar');
      final input = InputFileStream(source);
      final out = OutputFileStream(tarPath);
      BZip2Decoder().decodeStream(input, out);
      input.closeSync();
      out.closeSync();
      final tin = InputFileStream(tarPath);
      TarDecoder().decodeStream(tin, keepEntries: false, callback: (entry) {
        if (!entry.isFile) return;
        final name = p.posix.basename(entry.name);
        if (!wanted.contains(name)) return;
        final o = OutputFileStream(p.join(outDir, name));
        entry.writeContent(o);
        o.closeSync();
      });
      tin.closeSync();
      File(tarPath).deleteSync();
    });

class ModelManager {
  ModelManager(this.root, {this.freeBytes, HttpClient Function()? httpFactory}) : _http = httpFactory ?? HttpClient.new;
  final Directory root;
  final int Function()? freeBytes;
  final HttpClient Function() _http;

  Directory dirFor(ModelDescriptor m) => Directory(p.join(root.path, m.id));

  String filePath(ModelDescriptor m, String name) => p.join(dirFor(m).path, name);

  /// Estado rápido (tamaños). [deep] verifica SHA-256 (lento para modelos grandes).
  Future<ModelState> state(ModelDescriptor m, {bool deep = false}) async {
    final d = dirFor(m);
    final problems = <String>[];
    var present = 0;
    for (final f in m.files) {
      final file = File(p.join(d.path, f.path));
      if (!file.existsSync()) {
        problems.add('Falta ${f.path}');
        continue;
      }
      present++;
      if (file.lengthSync() != f.sizeBytes) {
        problems.add('Tamaño incorrecto en ${f.path}');
      } else if (deep && await sha256OfFileInBackground(file.path) != f.sha256) {
        problems.add('Suma de verificación incorrecta en ${f.path}');
      }
    }
    final status = present == 0
        ? ModelStatus.missing
        : problems.isEmpty
            ? ModelStatus.installed
            : (present < m.files.length ? ModelStatus.partial : ModelStatus.corrupt);
    return ModelState(m, status, d, problems);
  }

  void _checkSpace(int needed) {
    final fb = freeBytes?.call();
    if (fb != null && fb < needed) throw InsufficientStorage(needed, fb);
  }

  /// Descarga, verifica e instala. [onProgress] recibe bytes reales recibidos/total.
  Future<void> download(ModelDescriptor m, {void Function(int received, int total)? onProgress, bool Function()? isCancelled, void Function(String stage)? onStage}) async {
    _checkSpace(m.downloadBytes + m.installedBytes);
    final tmpDir = Directory(p.join(root.path, '.tmp'))..createSync(recursive: true);
    final part = File(p.join(tmpDir.path, '${m.id}${p.extension(m.url) == '.bz2' ? '.tar.bz2' : p.extension(m.url)}.part'));
    final client = _http();
    try {
      final req = await client.getUrl(Uri.parse(m.url));
      final resp = await req.close();
      if (resp.statusCode != 200) throw HttpException('Descarga fallida (HTTP ${resp.statusCode}) desde ${m.url}');
      final total = resp.contentLength > 0 ? resp.contentLength : m.downloadBytes;
      final sink = part.openWrite();
      var received = 0;
      await for (final chunk in resp) {
        if (isCancelled?.call() ?? false) {
          await sink.close();
          part.deleteSync();
          throw StateError('Descarga cancelada.');
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.close();
      await installFrom(m, part, onStage: onStage);
    } finally {
      client.close(force: true);
      if (part.existsSync()) part.deleteSync();
    }
  }

  /// Instala desde un archivo local (.tar.bz2 publicado o un .onnx suelto) o una carpeta.
  /// Verifica SHA-256 de cada archivo antes de darlo por instalado. No sobrescribe un modelo válido.
  Future<void> installFrom(ModelDescriptor m, FileSystemEntity source, {void Function(String stage)? onStage}) async {
    final staging = Directory(p.join(root.path, '.staging', m.id));
    if (staging.existsSync()) staging.deleteSync(recursive: true);
    staging.createSync(recursive: true);
    final wanted = {for (final f in m.files) f.path: f};
    try {
      if (source is Directory) {
        for (final f in m.files) {
          final src = File(p.join(source.path, f.path));
          if (src.existsSync()) await src.copy(p.join(staging.path, f.path));
        }
      } else if (source is File && (source.path.endsWith('.tar.bz2') || source.path.endsWith('.tar.bz2.part'))) {
        onStage?.call('Descomprimiendo… (puede tardar varios minutos)');
        await extractTarBz2InBackground(source.path, staging.path, wanted.keys.toSet());
      } else if (source is File) {
        final name = p.basename(source.path).replaceAll('.part', '');
        final target = wanted.containsKey(name) ? name : (m.files.length == 1 ? m.files.single.path : name);
        await source.copy(p.join(staging.path, target));
      }
      final problems = <String>[];
      onStage?.call('Verificando la integridad de los archivos…');
      for (final f in m.files) {
        final file = File(p.join(staging.path, f.path));
        if (!file.existsSync()) {
          problems.add('Falta ${f.path}');
        } else if (await sha256OfFileInBackground(file.path) != f.sha256) {
          problems.add('La suma de verificación de ${f.path} no coincide');
        }
      }
      if (problems.isNotEmpty) throw StateError('No se instaló ${m.name}: ${problems.join('; ')}.');
      final dest = dirFor(m);
      if (dest.existsSync()) dest.deleteSync(recursive: true);
      dest.parent.createSync(recursive: true);
      staging.renameSync(dest.path);
    } finally {
      if (staging.existsSync()) staging.deleteSync(recursive: true);
    }
  }

  void uninstall(ModelDescriptor m) {
    final d = dirFor(m);
    if (d.existsSync()) d.deleteSync(recursive: true);
  }

  Future<List<ModelState>> all() async => [for (final m in modelCatalog) await state(m)];
}
