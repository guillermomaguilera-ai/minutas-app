// Edición segura de minutas: regeneración que respeta bloqueos y ediciones
// manuales, diferencias previas al reemplazo y detección de fuentes modificadas.

import 'minute_document.dart';
import 'minutes_engine.dart';
import 'text_utils.dart';

enum DiffOp { equal, insert, delete }

class DiffLine {
  DiffLine(this.op, this.text);
  final DiffOp op;
  final String text;
  @override
  String toString() => '${op == DiffOp.insert ? '+' : op == DiffOp.delete ? '-' : ' '} $text';
}

/// Diferencia por líneas (LCS). Suficiente para secciones de minuta.
List<DiffLine> diffLines(String a, String b) {
  final x = a.split('\n'), y = b.split('\n');
  final n = x.length, m = y.length;
  final dp = List.generate(n + 1, (_) => List.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      dp[i][j] = x[i] == y[j] ? dp[i + 1][j + 1] + 1 : (dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1]);
    }
  }
  final out = <DiffLine>[];
  var i = 0, j = 0;
  while (i < n && j < m) {
    if (x[i] == y[j]) {
      out.add(DiffLine(DiffOp.equal, x[i]));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      out.add(DiffLine(DiffOp.delete, x[i++]));
    } else {
      out.add(DiffLine(DiffOp.insert, y[j++]));
    }
  }
  while (i < n) {
    out.add(DiffLine(DiffOp.delete, x[i++]));
  }
  while (j < m) {
    out.add(DiffLine(DiffOp.insert, y[j++]));
  }
  return out;
}

/// Texto plano de una sección (para diferencias y vista previa).
String sectionText(MinuteDocument doc, MinuteSection s) {
  final b = StringBuffer();
  if (s.body.isNotEmpty) b.writeln(s.body);
  for (final id in s.itemIds) {
    final i = doc.item(id);
    if (i == null) continue;
    final who = i.speakerKeys.map(doc.speakerLabel).join(', ');
    b.write('[${itemTypeLabels[i.type]}] ${i.text}');
    if (i.type == ItemType.actionItem) {
      b.write(' | Responsable: ${i.ownerLabel} | Plazo: ${i.due == null ? noDate : '${i.due!.originalExpression} (propuesta: ${i.due!.proposedIso ?? noDate})'}');
    } else if (who.isNotEmpty && i.type != ItemType.topic) {
      b.write(' — $who');
    }
    b.writeln();
  }
  return b.toString().trimRight();
}

class PendingReplacement {
  PendingReplacement({required this.sectionKey, required this.current, required this.proposed, required this.diff});
  final String sectionKey;
  final MinuteSection current;
  final MinuteSection proposed;
  final List<DiffLine> diff;
}

class MergeResult {
  MergeResult(this.document, this.pending);
  final MinuteDocument document;

  /// Secciones editadas por el usuario con propuesta de reemplazo: se aplican sólo si el usuario acepta.
  final List<PendingReplacement> pending;
}

/// Combina una minuta existente con una regeneración.
/// - Sección bloqueada: se conserva intacta (con sus elementos).
/// - Sección editada por el usuario: se conserva y se devuelve una propuesta con diferencias.
/// - Elementos manuales o editados (origin 'manual'): se conservan siempre.
/// - [onlySection]: regenerar sólo esa sección.
MergeResult mergeRegeneration(MinuteDocument old, MinuteDocument fresh, {String? onlySection}) {
  final result = fresh.copy();
  final pending = <PendingReplacement>[];
  final oldByKey = {for (final s in old.sections) s.key: s};

  void keepOldSection(MinuteSection os) {
    final idx = result.sections.indexWhere((s) => s.key == os.key);
    final restored = MinuteSection.fromJson(os.toJson());
    if (idx >= 0) {
      result.sections[idx] = restored;
    } else {
      result.sections.add(restored);
    }
    for (final id in os.itemIds) {
      final it = old.item(id);
      if (it != null && result.item(id) == null) result.items.add(MinuteItem.fromJson(it.toJson()));
    }
  }

  for (final os in old.sections) {
    final ns = fresh.section(os.key);
    final outOfScope = onlySection != null && os.key != onlySection;
    if (os.locked || outOfScope) {
      keepOldSection(os);
      continue;
    }
    if (os.userEdited && ns != null) {
      final cur = sectionText(old, os), prop = sectionText(fresh, ns);
      keepOldSection(os);
      if (cur != prop) pending.add(PendingReplacement(sectionKey: os.key, current: os, proposed: ns, diff: diffLines(cur, prop)));
    }
  }
  if (onlySection != null) {
    // Las secciones nuevas fuera del alcance no se agregan.
    result.sections.removeWhere((s) => !oldByKey.containsKey(s.key) && s.key != onlySection);
  }
  // Elementos manuales que no estén en ninguna sección conservada.
  for (final it in old.items.where((i) => i.origin == 'manual')) {
    if (result.item(it.id) == null) result.items.add(MinuteItem.fromJson(it.toJson()));
  }
  // Recolectar elementos huérfanos (no referenciados) que provengan de la regeneración descartada.
  final referenced = result.sections.expand((s) => s.itemIds).toSet();
  result.items.removeWhere((i) => !referenced.contains(i.id) && i.origin != 'manual' && i.type != ItemType.topic && i.type != ItemType.contribution);
  return MergeResult(result, pending);
}

/// Aplica una propuesta aceptada por el usuario.
void acceptReplacement(MinuteDocument doc, MinuteDocument fresh, PendingReplacement p) {
  final idx = doc.sections.indexWhere((s) => s.key == p.sectionKey);
  final ns = MinuteSection.fromJson(p.proposed.toJson());
  if (idx >= 0) doc.sections[idx] = ns;
  for (final id in ns.itemIds) {
    final it = fresh.item(id);
    if (it != null && doc.item(id) == null) doc.items.add(MinuteItem.fromJson(it.toJson()));
  }
}

/// Marca para revisión los elementos cuyas fuentes cambiaron (texto editado,
/// segmento eliminado o hablante corregido) y actualiza las etiquetas de hablante.
int refreshAgainstSources(MinuteDocument doc, List<ResolvedSegment> segments) {
  final byId = {for (final s in segments) s.id: s};
  var changed = 0;
  // Actualizar catálogo de hablantes con las etiquetas vigentes.
  final speakers = <String, SpeakerRef>{};
  for (final s in segments) {
    speakers.putIfAbsent(s.speakerKey, () => SpeakerRef(key: s.speakerKey, label: s.speakerLabel, isKnown: s.isKnownSpeaker));
  }
  doc.speakers
    ..clear()
    ..addAll(speakers.values);

  for (final item in doc.items) {
    if (item.evidence.isEmpty) continue;
    final reasons = <String>[];
    final newSpeakers = <String>{};
    for (final ev in item.evidence) {
      final seg = byId[ev.segmentId];
      if (seg == null) {
        reasons.add('El fragmento de origen ya no existe');
        continue;
      }
      if (textHash(seg.text) != ev.textHash && item.type != ItemType.topic) reasons.add('El texto de la transcripción fue editado');
      newSpeakers.add(seg.speakerKey);
    }
    if (item.type != ItemType.topic && newSpeakers.isNotEmpty && !_sameSet(newSpeakers, item.speakerKeys.toSet())) {
      final oldKeys = item.speakerKeys.toSet();
      item.speakerKeys = newSpeakers.toList();
      if (item.ownerKey != null && oldKeys.contains(item.ownerKey)) {
        // El responsable se derivó del hablante: se actualiza y se pide revisión.
        final nk = newSpeakers.first;
        item.ownerKey = nk;
        item.ownerLabel = speakers[nk]?.label ?? unassigned;
        reasons.add('Cambió la atribución del hablante; se actualizó el responsable');
      } else {
        reasons.add('Cambió la atribución del hablante');
      }
    }
    if (item.ownerKey != null && speakers.containsKey(item.ownerKey)) {
      item.ownerLabel = speakers[item.ownerKey]!.label;
    }
    if (reasons.isNotEmpty) {
      item.needsReview = true;
      item.reviewReason = reasons.toSet().join('; ');
      changed++;
    }
  }
  final summary = doc.section('summary');
  if (summary != null && !summary.userEdited && !summary.locked) {
    final rebuilt = buildSections(doc).firstWhere((s) => s.key == 'summary');
    summary.body = rebuilt.body;
  }
  return changed;
}

bool _sameSet(Set<String> a, Set<String> b) => a.length == b.length && a.containsAll(b);
