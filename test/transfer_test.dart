import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/crypto/vault.dart';
import 'package:minutas/core/db/database.dart';
import 'package:minutas/core/db/repository.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/minutes/minutes_engine.dart';
import 'package:minutas/core/model/entities.dart';
import 'package:minutas/core/storage/file_store.dart';
import 'package:minutas/core/transfer/data_package.dart';
import 'package:path/path.dart' as p;

class Device {
  Device(Directory root)
      : repo = Repository(AppDatabase.inMemory(), Vault(InMemoryKeyProvider())),
        store = FileStore(Directory(p.join(root.path, 'files')), Vault(InMemoryKeyProvider()));
  final Repository repo;
  final FileStore store;
  DataPackager get packager => DataPackager(repo, store);
}

Future<void> seed(Device d, {String title = 'Reunión A'}) async {
  d.repo.savePerson(Person(id: 'ana', displayName: 'Ana'));
  d.repo.addConsent(ConsentRecord(id: 'c1', personId: 'ana', scope: 'voice_profile', statement: 'ok', grantedBy: 'org'));
  await d.repo.saveVoiceProfile(VoiceProfile(id: 'v1', personId: 'ana', modelId: 'm', modelVersion: '1', embedding: [0.5, 0.25], sampleIds: []));
  d.repo.saveMeeting(Meeting(id: 'm1', title: title, scheduledAt: 1, createdAt: 1, updatedAt: 1));
  d.repo.setParticipants('m1', ['ana']);
  d.repo.saveTranscript('m1', [SpeakerCluster(id: 'c1', meetingId: 'm1', label: 'Participante 1', personId: 'ana', assignment: 'auto')],
      [TranscriptSegment(id: 's1', meetingId: 'm1', transcriptVersion: 0, startMs: 0, endMs: 1000, text: 'Decidimos avanzar.', clusterId: 'c1')], source: 't', modelInfo: {});
  final doc = RuleBasedMinutesGenerator().generate(MeetingContext(title: title, date: DateTime(2026), segments: d.repo.resolvedSegments('m1'), transcriptVersion: 1), MinuteConfig());
  d.repo.saveMinuteVersion('m1', doc, reason: 'gen');
  final a = await d.store.putBytes(Uint8List.fromList(List.generate(5000, (i) => i % 251)), relativePath: 'meetings/m1/seg_00000.wav', kind: 'meeting_segment', meetingId: 'm1', durationMs: 1000, segmentIndex: 0);
  d.repo.addAsset(a);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('minutas_tr'));
  tearDown(() => tmp.deleteSync(recursive: true));

  test('traslado entre dispositivos: importar, idéntico, conflicto sin sobrescribir', () async {
    final a = Device(Directory(p.join(tmp.path, 'a')));
    final b = Device(Directory(p.join(tmp.path, 'b')));
    await seed(a);
    final pkg = File(p.join(tmp.path, 'r.minuta'));
    await a.packager.export(pkg, 'contraseña-segura', meetingIds: ['m1']);
    expect(() => b.packager.preview(pkg, 'otra-clave-xx'), throwsA(isA<FormatException>()));
    final prev = await b.packager.preview(pkg, 'contraseña-segura');
    expect(prev.meetings.single.conflict, ConflictKind.none);
    expect(prev.voiceProfileCount, 0, reason: 'los perfiles de voz no viajan salvo pedido explícito');
    final r1 = await b.packager.import(pkg, 'contraseña-segura');
    expect(r1.imported, ['Reunión A']);
    expect(b.repo.segments('m1').single.text, 'Decidimos avanzar.');
    expect((await b.store.read(b.repo.meetingAssets('m1').single)).length, 5000);
    expect(b.repo.latestMinute('m1'), isNotNull);

    // Reimportar el mismo paquete: idéntico, se omite.
    final r2 = await b.packager.import(pkg, 'contraseña-segura');
    expect(r2.skippedIdentical, ['Reunión A']);

    // Edición local en B y nuevo paquete desde A: conflicto.
    b.repo.editSegmentText(b.repo.segments('m1').single, 'Texto cambiado en B');
    expect((await b.packager.preview(pkg, 'contraseña-segura')).meetings.single.conflict, ConflictKind.different);
    final r3 = await b.packager.import(pkg, 'contraseña-segura');
    expect(r3.skippedConflicts, ['Reunión A']);
    expect(b.repo.segments('m1').single.text, 'Texto cambiado en B', reason: 'no se sobrescribe');
    final r4 = await b.packager.import(pkg, 'contraseña-segura', resolutions: {'m1': ConflictResolution.importAsCopy});
    final copyId = r4.importedAsCopy.values.single;
    expect(b.repo.meeting(copyId)!.title, contains('copia importada'));
    expect(b.repo.segments(copyId).single.text, 'Decidimos avanzar.');
    expect(b.repo.segments('m1').single.text, 'Texto cambiado en B');
  });

  test('respaldo completo verificable y restauración en dispositivo nuevo', () async {
    final a = Device(Directory(p.join(tmp.path, 'a')));
    await seed(a);
    final bk = File(p.join(tmp.path, 'respaldo.minuta'));
    await a.packager.export(bk, 'clave-respaldo', scope: PackageScope.fullBackup);
    expect(await a.packager.verify(bk, 'clave-respaldo'), isEmpty);
    // Alterar un byte de un archivo -> la verificación lo detecta.
    final bytes = bk.readAsBytesSync();
    final bad = File(p.join(tmp.path, 'malo.minuta'))..writeAsBytesSync(Uint8List.fromList(bytes)..[bytes.length - 200] ^= 0xFF);
    expect(() async => a.packager.verify(bad, 'clave-respaldo'), throwsA(anything));

    final n = Device(Directory(p.join(tmp.path, 'n')));
    final r = await n.packager.import(bk, 'clave-respaldo');
    expect(r.imported, ['Reunión A']);
    expect((await n.repo.voiceProfiles()).single.embedding, [0.5, 0.25]);
    expect(n.repo.hasActiveVoiceConsent('ana'), isTrue);
  });
}
