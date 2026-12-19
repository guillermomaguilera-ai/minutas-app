// Tablero de tareas entre reuniones. Las tareas viven en la minuta de cada reunión
// (fuente única); el tablero lee la versión vigente de cada minuta y, al cambiar
// estado, responsable o plazo, guarda una NUEVA versión de esa minuta (el
// historial se conserva).

import '../db/repository.dart';
import '../minutes/minute_document.dart';

class BoardTask {
  BoardTask({required this.meetingId, required this.meetingTitle, required this.meetingDate, required this.versionId, required this.versionNumber, required this.item, this.isDemo = false});
  final String meetingId;
  final String meetingTitle;
  final DateTime meetingDate;
  final String versionId;
  final int versionNumber;
  final MinuteItem item;
  final bool isDemo;

  DateTime? get dueDate => item.due?.proposedIso == null ? null : DateTime.tryParse(item.due!.proposedIso!);

  bool get isOverdue {
    final d = dueDate;
    if (d == null || item.taskStatus == TaskStatus.done) return false;
    final now = DateTime.now();
    return d.isBefore(DateTime(now.year, now.month, now.day));
  }

  /// Id de persona del responsable, si es una persona registrada.
  String? get ownerPersonId => item.ownerKey != null && item.ownerKey!.startsWith('person:') ? item.ownerKey!.substring(7) : null;
}

class TaskBoard {
  TaskBoard(this.repo);
  final Repository repo;

  List<BoardTask> all() {
    final out = <BoardTask>[];
    for (final m in repo.meetings()) {
      final v = repo.latestMinute(m.id);
      if (v == null) continue;
      for (final i in v.document.ofType(ItemType.actionItem)) {
        out.add(BoardTask(
          meetingId: m.id,
          meetingTitle: m.title,
          meetingDate: DateTime.fromMillisecondsSinceEpoch(m.scheduledAt),
          versionId: v.id,
          versionNumber: v.number,
          item: i,
          isDemo: m.isDemo,
        ));
      }
    }
    out.sort((a, b) {
      final s = a.item.taskStatus.index.compareTo(b.item.taskStatus.index);
      if (s != 0) return s;
      final da = a.dueDate, db = b.dueDate;
      if (da != null && db != null) return da.compareTo(db);
      if (da != null) return -1;
      if (db != null) return 1;
      return b.meetingDate.compareTo(a.meetingDate);
    });
    return out;
  }

  /// Tareas no completadas de OTRAS reuniones que involucran a estas personas: primero las que
  /// tienen a una de ellas como responsable, luego las de reuniones donde participaron.
  List<BoardTask> pendingFor(Set<String> personIds, {String? excludeMeetingId}) {
    if (personIds.isEmpty) return [];
    final owned = <BoardTask>[], shared = <BoardTask>[];
    final participantsCache = <String, Set<String>>{};
    for (final t in all()) {
      if (t.meetingId == excludeMeetingId || t.item.taskStatus == TaskStatus.done) continue;
      if (t.ownerPersonId != null && personIds.contains(t.ownerPersonId)) {
        owned.add(t);
        continue;
      }
      final ps = participantsCache.putIfAbsent(t.meetingId, () => repo.participants(t.meetingId).map((p) => p.id).toSet());
      final speakers = t.item.speakerKeys.where((k) => k.startsWith('person:')).map((k) => k.substring(7));
      if (ps.intersection(personIds).isNotEmpty || speakers.any(personIds.contains)) shared.add(t);
    }
    return [...owned, ...shared];
  }

  /// Aplica cambios a una tarea guardando una nueva versión de la minuta de su reunión.
  MinuteVersionRow? update(BoardTask t, {TaskStatus? status, String? ownerKey, String? ownerLabel, bool clearOwner = false, DueDate? due, bool clearDue = false}) {
    final v = repo.latestMinute(t.meetingId);
    if (v == null) return null;
    final doc = v.document.copy();
    final item = doc.item(t.item.id);
    if (item == null) return null; // la minuta cambió y la tarea ya no existe
    final changes = <String>[];
    if (status != null && status != item.taskStatus) {
      item.taskStatus = status;
      changes.add('estado: ${taskStatusLabels[status]}');
    }
    if (clearOwner) {
      item.ownerKey = null;
      item.ownerLabel = unassigned;
      changes.add('responsable: $unassigned');
    } else if (ownerKey != null) {
      item.ownerKey = ownerKey;
      item.ownerLabel = ownerLabel ?? ownerKey;
      if (item.reviewReason?.contains('esponsable') ?? false) {
        item.needsReview = false;
        item.reviewReason = null;
      }
      changes.add('responsable: ${item.ownerLabel}');
    }
    if (clearDue) {
      item.due = null;
      changes.add('plazo: $noDate');
    } else if (due != null) {
      item.due = due;
      changes.add('plazo: ${due.proposedIso ?? due.originalExpression}');
    }
    if (changes.isEmpty) return null;
    if (ownerKey != null || clearOwner || due != null || clearDue) item.origin = 'manual';
    return repo.saveMinuteVersion(t.meetingId, doc, reason: 'Tablero de tareas: ${changes.join(', ')}', parentId: v.id);
  }
}
