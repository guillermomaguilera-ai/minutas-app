// Convierte una minuta estructurada en datos de plantilla y en una vista previa
// de texto. La vista previa NO reproduce la paginación de Microsoft Word.

import '../minutes/minute_document.dart';
import 'docx_template.dart';

String formatMs(int ms) {
  final s = ms ~/ 1000;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}' : '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
}

String _minuto(MinuteItem i) => i.evidence.isEmpty ? '—' : formatMs(i.evidence.first.startMs);

String _fecha(String iso) {
  final d = DateTime.tryParse(iso);
  if (d == null) return iso;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

String _plazo(MinuteItem i) {
  if (i.due == null) return noDate;
  final prop = i.due!.proposedIso == null ? '' : _fecha(i.due!.proposedIso!);
  return i.due!.confirmed ? prop : '$prop (propuesta, revisar)';
}

TemplateData minuteToTemplateData(MinuteDocument doc, {required int versionNumber, required bool approved, List<Map<String, String>> participants = const [], Map<String, ImageData> images = const {}, List<ImageData> photos = const []}) {
  final topics = doc.ofType(ItemType.topic).toList();
  String who(MinuteItem i) => i.speakerKeys.map(doc.speakerLabel).join(', ');
  List<Map<String, String>> simple(Iterable<MinuteItem> xs) => [
        for (final i in xs)
          {
            'texto': i.text,
            'minuto': _minuto(i),
            'participante': who(i),
            'origen': switch (i.origin) {
              'manual_context' => 'Contexto manual',
              'manual' => 'Agregado manualmente',
              'llm' => 'Reunión (redactado por IA local)',
              'user_note' => 'Nota propia',
              _ => 'Reunión',
            },
            'tipo': itemTypeLabels[i.type]!,
            'revision': i.needsReview ? 'Requiere revisión' : '',
          }
      ];
  final date = DateTime.tryParse(doc.meetingDateIso);
  return TemplateData(
    fields: {
      'titulo': doc.meetingTitle,
      'fecha': _fecha(doc.meetingDateIso),
      'hora': date == null ? '' : '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}',
      'lugar': doc.location.isEmpty ? 'No informado' : doc.location,
      'objetivo': doc.objective.isEmpty ? 'No informado' : doc.objective,
      'asistentes': doc.attendees.isNotEmpty ? doc.attendees.join(', ') : doc.speakers.map((s) => s.label).join(', '),
      'resumen': doc.section('summary')?.body ?? '',
      'contexto_manual': doc.manualContext,
      'version_minuta': 'v$versionNumber',
      'estado_minuta': approved ? 'Aprobada' : 'Borrador',
      'generado_por': doc.generator,
    },
    blocks: {
      'participantes': participants.isNotEmpty ? participants : [for (final s in doc.speakers) {'nombre': s.label, 'organizacion': '', 'cargo': ''}],
      'temas': [
        for (final t in topics)
          {
            'titulo': t.text,
            'inicio': _minuto(t),
            'aportes': doc.items.where((i) => i.topicId == t.id && i.type == ItemType.contribution).map((i) => '• ${doc.speakerLabel(i.speakerKeys.first)}: ${i.text}').join('\n'),
            'conclusiones': doc.items.where((i) => i.topicId == t.id && (i.type == ItemType.conclusion || i.type == ItemType.decision)).map((i) => '• ${i.text}').join('\n'),
          }
      ],
      'aportes': [
        for (final i in doc.ofType(ItemType.contribution)) {'participante': who(i), 'texto': i.text, 'tema': doc.item(i.topicId ?? '')?.text ?? '', 'minuto': _minuto(i)}
      ],
      'conclusiones': simple(doc.ofType(ItemType.conclusion)),
      'decisiones': simple(doc.ofType(ItemType.decision)),
      'tareas': [
        for (final i in doc.ofType(ItemType.actionItem))
          {
            'descripcion': i.text,
            'responsable': i.ownerLabel,
            'plazo': _plazo(i),
            'plazo_original': i.due?.originalExpression ?? '',
            'estado': taskStatusLabels[i.taskStatus]!,
            'minuto': _minuto(i),
          }
      ],
      'pendientes': simple([...doc.ofType(ItemType.pending), ...doc.ofType(ItemType.openQuestion)]),
      'riesgos': simple([...doc.ofType(ItemType.risk), ...doc.ofType(ItemType.dependency)]),
      'propuestas': simple(doc.ofType(ItemType.proposal)),
      'desacuerdos': simple(doc.ofType(ItemType.disagreement)),
      'notas': [
        for (final i in doc.ofType(ItemType.note))
          {'texto': i.text, 'ampliacion': i.detail ?? '', 'minuto': i.atMs == null ? '—' : formatMs(i.atMs!)}
      ],
    },
    images: images,
    imageLists: {'fotos': photos},
  );
}
