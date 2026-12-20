// Instalación desde .tar.bz2: la descompresión y la verificación corren en otro isolate
// e informan etapas; un archivo alterado no se instala.

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/engines/contracts.dart';
import 'package:minutas/engines/model_manager.dart';

void main() {
  test('instala un .tar.bz2 en segundo plano con etapas y verifica SHA-256', () async {
    final dir = Directory.systemTemp.createTempSync('minutas_models');
    final content = utf8.encode('modelo de prueba ' * 50000);
    final arch = Archive()..addFile(ArchiveFile('sherpa-x/model.onnx', content.length, content));
    final tarBz2 = File('${dir.path}/m.tar.bz2')..writeAsBytesSync(BZip2Encoder().encode(TarEncoder().encode(arch)));
    ModelDescriptor desc(String sha) => ModelDescriptor(
        id: 'prueba', name: 'Prueba', kind: ModelKind.values.first, version: '1', license: 'MIT', licenseUrl: '', url: 'https://example.invalid/m.tar.bz2',
        downloadBytes: tarBz2.lengthSync(), files: [ModelFile(path: 'model.onnx', sha256: sha, sizeBytes: content.length)], minRamMb: 1, description: '');
    final mm = ModelManager(Directory('${dir.path}/modelos'));
    final stages = <String>[];
    await mm.installFrom(desc(sha256.convert(content).toString()), tarBz2, onStage: stages.add);
    expect(stages.first, startsWith('Descomprimiendo'));
    expect(stages.last, startsWith('Verificando'));
    expect((await mm.state(desc(sha256.convert(content).toString()), deep: true)).status, ModelStatus.installed);
    // Huella distinta: no se instala.
    await expectLater(mm.installFrom(desc('0' * 64), tarBz2), throwsStateError);
    dir.deleteSync(recursive: true);
  });
}
