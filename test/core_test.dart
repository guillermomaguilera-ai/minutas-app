import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/audio/segment_recorder.dart';
import 'package:minutas/core/audio/wav.dart';
import 'package:minutas/core/crypto/vault.dart';
import 'package:minutas/core/db/database.dart';
import 'package:minutas/core/db/repository.dart';
import 'package:minutas/core/jobs/job_queue.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/minutes/minutes_engine.dart';
import 'package:minutas/core/model/entities.dart';
import 'package:minutas/core/storage/file_store.dart';
import 'package:path/path.dart' as p;

Uint8List tone(int ms, {int sr = 16000, double f = 440}) {
  final n = sr * ms ~/ 1000;
  final x = Float32List(n);
  for (var i = 0; i < n; i++) {
    x[i] = 0.3 * sin(2 * pi * f * i / sr);
  }
  return floatToPcm16(x);
}

void main() {
  late Directory tmp;
  setUp(() => tmp = Directory.systemTemp.createTempSync('minutas_test'));
  // En Windows un archivo abierto no se puede borrar: algunas pruebas simulan un
  // cierre inesperado dejando archivos abiertos a propósito.
  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // temporal del sistema; se limpia luego
    }
  });

  group('base de datos', () {
    test('migraciones versionadas y reapertura', () {
      final path = p.join(tmp.path, 'a.db');
      var db = AppDatabase.open(path);
      expect(db.userVersion, schemaVersion);
      db.insert('settings', {'key': 'k', 'value': 'v'});
      db.close();
      db = AppDatabase.open(path);
      expect(db.query('SELECT value FROM settings').single['value'], 'v');
      db.close();
    });

    test('cifrado en reposo con SQLite3MultipleCiphers', () {
      final path = p.join(tmp.path, 'enc.db');
      final db = AppDatabase.open(path, encryptionKey: 'clave-de-prueba');
      expect(db.isEncryptionAvailable, isTrue);
      db.insert('settings', {'key': 'secreto', 'value': 'contenido sensible de la reunión'});
      db.close();
      final raw = File(path).readAsBytesSync();
      expect(String.fromCharCodes(raw).contains('contenido sensible'), isFalse);
      expect(String.fromCharCodes(raw.sublist(0, 15)) == 'SQLite format 3', isFalse);
      expect(() => AppDatabase.open(path, encryptionKey: 'otra-clave'), throwsA(anything));
      final again = AppDatabase.open(path, encryptionKey: 'clave-de-prueba');
      expect(again.query('SELECT value FROM settings WHERE key = ?', ['secreto']).single['value'], 'contenido sensible de la reunión');
      again.close();
    });
  });

  group('grabación por segmentos', () {
    test('rota segmentos y conserva la continuidad temporal', () {
      final r = SegmentRecorder(directory: Directory(p.join(tmp.path, 'rec')), meetingId: 'm1', segmentSeconds: 2, headerRefreshSeconds: 1);
      r.start();
      for (var i = 0; i < 10; i++) {
        r.addPcm(tone(500));
      }
      r.pause();
      r.addPcm(tone(1000)); // ignorado durante la pausa
      r.resume();
      r.addPcm(tone(500));
      final m = r.stop();
      expect(m.totalMs, 5500);
      expect(m.segments.length, 3);
      expect(m.segments[1].offsetMs, 2000);
      expect(m.segments[2].offsetMs, 4000);
      final audio = concatSegments(r.directory, m);
      expect(audio.length, 16000 * 5.5);
      expect(m.events.map((e) => e['type']), containsAll(['start', 'pause', 'resume', 'stop']));
    });

    test('recupera una grabación interrumpida sin cierre', () {
      final dir = Directory(p.join(tmp.path, 'crash'));
      final r = SegmentRecorder(directory: dir, meetingId: 'm1', segmentSeconds: 2, headerRefreshSeconds: 1);
      r.start();
      for (var i = 0; i < 7; i++) {
        r.addPcm(tone(500));
      }
      // Simular cierre abrupto: datos escritos tras la última actualización de encabezado.
      final last = File(p.join(dir.path, r.manifest.segments.last.fileName));
      last.writeAsBytesSync(tone(300), mode: FileMode.append, flush: true);
      // (no se llama a stop)
      final report = recoverRecording(dir)!;
      expect(report.manifest.state, 'recovered');
      expect(report.recoveredMs, 3800);
      expect(report.explain(), contains('Se recuperaron'));
      final audio = concatSegments(dir, report.manifest);
      expect(audio.length, closeTo(16000 * report.recoveredMs / 1000, 16));
      expect(recoverRecording(dir), isNull, reason: 'no se recupera dos veces');
    });

    test('se detiene conservando el audio si falta almacenamiento', () {
      var free = 1 << 30;
      String? reason;
      final r = SegmentRecorder(directory: Directory(p.join(tmp.path, 'low')), meetingId: 'm', segmentSeconds: 1, headerRefreshSeconds: 1, freeBytes: () => free)
        ..onAutoStop = (s) => reason = s;
      r.start();
      r.addPcm(tone(1500));
      free = 10;
      r.addPcm(tone(1000));
      expect(r.state, RecorderState.stopped);
      expect(reason, contains('Almacenamiento insuficiente'));
      expect(r.manifest.totalMs, greaterThan(0));
    });

    test('rechaza formatos no soportados con mensaje claro', () {
      expect(() => parseWav(Uint8List.fromList([0x49, 0x44, 0x33, 3, 0, 0, 0, 0, 0, 0, 0, 0])), throwsA(isA<UnsupportedAudioFormat>().having((e) => e.message, 'msg', contains('MP3'))));
      expect(() => parseWav(Uint8List(5)), throwsA(isA<UnsupportedAudioFormat>()));
    });
  });

  group('cola de trabajos', () {
    test('progreso, recuperación tras reinicio, reintentos y cancelación', () async {
      final path = p.join(tmp.path, 'jobs.db');
      var db = AppDatabase.open(path);
      var q = JobQueue(db, retryDelay: const Duration(milliseconds: 10));
      // Simular un trabajo en curso al cerrarse la app.
      final j = q.enqueue('nada'); // sin procesador: falla
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(q.get(j.id)!.state, JobState.failed);
      db.insert('processing_jobs', ProcessingJob(id: 'x', kind: 'transcribe', payload: {}, state: JobState.running, attempts: 1).toRow());
      q.dispose();
      db.close();

      db = AppDatabase.open(path);
      q = JobQueue(db, retryDelay: const Duration(milliseconds: 10));
      final interrupted = q.recoverAfterRestart();
      expect(interrupted.single.id, 'x');
      expect(q.get('x')!.state, JobState.interrupted);
      var calls = 0;
      final progressSeen = <double?>[];
      q.register('transcribe', (ctx) async {
        calls++;
        if (calls == 1) throw const FileSystemException('fallo transitorio');
        ctx.report(stage: 'Transcribiendo', progress: 0.5);
        progressSeen.add(q.get('x')!.progress);
      });
      unawaited(q.pump());
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(q.get('x')!.state, JobState.completed);
      expect(calls, 2);
      expect(progressSeen, [0.5]);

      final gate = Completer<void>();
      q.register('long', (ctx) async {
        await gate.future;
        ctx.throwIfCancelled();
      });
      final lj = q.enqueue('long');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(q.get(lj.id)!.state, JobState.running);
      q.cancel(lj.id);
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(q.get(lj.id)!.state, JobState.cancelled);
      q.dispose();
      db.close();
    });
  });

  group('repositorio', () {
    late Repository repo;
    setUp(() => repo = Repository(AppDatabase.inMemory(), Vault(InMemoryKeyProvider())));

    test('perfil de voz requiere consentimiento y se guarda cifrado', () async {
      final person = Person(id: 'p1', displayName: 'Ana');
      repo.savePerson(person);
      final vp = VoiceProfile(id: 'v1', personId: 'p1', modelId: 'wespeaker', modelVersion: '1', embedding: [0.1, 0.2, 0.3], sampleIds: ['s1']);
      expect(() => repo.saveVoiceProfile(vp), throwsStateError);
      repo.addConsent(ConsentRecord(id: 'c1', personId: 'p1', scope: 'voice_profile', statement: 'Autorizo', grantedBy: 'organizador'));
      await repo.saveVoiceProfile(vp);
      final raw = repo.db.query('SELECT embedding FROM voice_profiles').single['embedding'] as List<int>;
      expect(raw.length, greaterThan(12 + 16));
      final back = await repo.voiceProfiles();
      expect(back.single.embedding.first, closeTo(0.1, 1e-6));
      repo.revokeVoiceConsent('p1');
      expect(await repo.voiceProfiles(), isEmpty);
    });

    test('correcciones: cluster, fragmento, fusión y separación, con historial', () {
      repo.saveMeeting(Meeting(id: 'm', title: 'R', scheduledAt: 0));
      repo.savePerson(Person(id: 'ana', displayName: 'Ana'));
      repo.savePerson(Person(id: 'beto', displayName: 'Beto'));
      final c1 = SpeakerCluster(id: 'c1', meetingId: 'm', label: 'Participante 1');
      final c2 = SpeakerCluster(id: 'c2', meetingId: 'm', label: 'Participante 2');
      final segs = [
        for (var i = 0; i < 4; i++)
          TranscriptSegment(id: 's$i', meetingId: 'm', transcriptVersion: 0, startMs: i * 1000, endMs: i * 1000 + 900, text: 'texto $i', clusterId: i.isEven ? 'c1' : 'c2', originalText: 'texto $i'),
      ];
      repo.saveTranscript('m', [c1, c2], segs, source: 'test', modelInfo: {});
      expect(repo.resolvedSegments('m').first.speakerLabel, 'Participante 1');
      repo.assignCluster('c1', 'ana');
      expect(repo.resolvedSegments('m').where((s) => s.speakerLabel == 'Ana').length, 2);
      repo.assignSegment(repo.segments('m')[1], 'beto');
      expect(repo.resolvedSegments('m')[1].speakerLabel, 'Beto');
      final edited = repo.editSegmentText(repo.segments('m')[0], 'texto corregido');
      expect(repo.segments('m').first.text, 'texto corregido');
      expect(repo.segmentHistory(edited.id).map((s) => s.text), ['texto corregido', 'texto 0']);
      repo.mergeClusters('c1', 'c2');
      expect(repo.clusters('m').length, 1);
      final nc = repo.splitCluster('c1', ['s3']);
      expect(repo.segments('m').firstWhere((s) => s.id == 's3').clusterId, nc.id);
      expect(repo.corrections('m').map((c) => c['kind']), ['assign_cluster', 'assign_segment', 'edit_text', 'merge_clusters', 'split_cluster']);
    });

    test('versiones de minuta: restaurar y aprobar sin borrar borradores', () {
      repo.saveMeeting(Meeting(id: 'm', title: 'R', scheduledAt: 0));
      final doc = RuleBasedMinutesGenerator().generate(MeetingContext(title: 'R', date: DateTime(2026), segments: [], transcriptVersion: 1), MinuteConfig());
      final v1 = repo.saveMinuteVersion('m', doc, reason: 'Generada');
      final edited = doc.copy()..sections.first.body = 'Editado';
      repo.saveMinuteVersion('m', edited, reason: 'Edición manual', parentId: v1.id);
      final v3 = repo.restoreMinute(v1.id);
      expect(v3.number, 3);
      repo.approveMinute(v3.id);
      final all = repo.minuteVersions('m');
      expect(all.length, 3);
      expect(all.where((v) => v.isApproved).single.id, v3.id);
      expect(repo.meeting('m')!.status, MeetingStatus.approved);
    });

    test('almacén de archivos verifica integridad y bloquea rutas externas', () async {
      final store = FileStore(Directory(p.join(tmp.path, 'store')), Vault(InMemoryKeyProvider()));
      final a = await store.putBytes(Uint8List.fromList(List.generate(1000, (i) => i % 256)), relativePath: 'x/a.bin', kind: 'test');
      expect((await store.read(a)).length, 1000);
      final f = store.fileFor('x/a.bin');
      final bytes = f.readAsBytesSync();
      bytes[30] ^= 0xFF;
      f.writeAsBytesSync(bytes);
      expect(() => store.read(a), throwsA(anything));
      expect(() => store.fileFor('../../etc/passwd'), throwsArgumentError);
      expect(safeFileName('../../mal\x00o.docx'), 'mal_o.docx');
    });
  });
}
