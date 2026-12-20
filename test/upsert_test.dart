// Regresión: guardar una entidad existente no debe borrar sus datos dependientes
// (INSERT OR REPLACE disparaba ON DELETE CASCADE).

import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/crypto/vault.dart';
import 'package:minutas/core/db/database.dart';
import 'package:minutas/core/db/repository.dart';
import 'package:minutas/core/model/entities.dart';

void main() {
  test('saveMeeting y savePerson actualizan sin borrar participantes, notas, trabajos ni autorizaciones', () {
    final repo = Repository(AppDatabase.inMemory(), Vault(InMemoryKeyProvider()));
    final m = Meeting(id: 'm1', title: 'Reunión', scheduledAt: 0);
    repo.saveMeeting(m);
    final p = Person(id: 'p1', displayName: 'Ana');
    repo.savePerson(p);
    repo.addConsent(ConsentRecord(id: 'c1', personId: 'p1', scope: 'voice_profile', statement: 'ok', grantedBy: 'x'));
    repo.setParticipants('m1', ['p1']);
    repo.addMarker(Marker(id: 'k1', meetingId: 'm1', atMs: 1000, label: 'Nota', note: 'algo'));
    repo.db.insert('processing_jobs', {'id': 'j1', 'kind': 'x', 'payload': '{}', 'meeting_id': 'm1', 'state': 'pending', 'created_at': 0, 'updated_at': 0});
    m.status = MeetingStatus.processing;
    m.title = 'Reunión editada';
    repo.saveMeeting(m);
    p.role = 'Gerente';
    repo.savePerson(p);
    expect(repo.meeting('m1')!.title, 'Reunión editada');
    expect(repo.participants('m1').single.role, 'Gerente');
    expect(repo.markers('m1'), hasLength(1));
    expect(repo.db.query('SELECT * FROM processing_jobs'), hasLength(1));
    expect(repo.hasActiveVoiceConsent('p1'), isTrue);
    repo.setSetting('a', '1');
    repo.setSetting('a', '2');
    expect(repo.setting('a'), '2');
  });
}
