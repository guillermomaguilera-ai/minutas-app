import 'package:material_ui/material_ui.dart';

import '../../core/i18n/strings.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/meeting_audio.dart';
import 'minute_tab.dart';

/// Hablantes detectados y su vínculo con personas registradas. Cada corrección
/// queda registrada; las puntuaciones son indicadores técnicos, no probabilidades.
class SpeakersTab extends StatelessWidget {
  const SpeakersTab({super.key, required this.meetingId, required this.audio});
  final String meetingId;
  final MeetingAudio audio;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final repo = app.s.repo;
    final clusters = repo.clusters(meetingId);
    if (clusters.isEmpty) return const EmptyState(icon: Icons.record_voice_over, text: 'Los hablantes aparecerán después de procesar el audio.');
    final segs = repo.segments(meetingId);
    final persons = {for (final p in repo.persons()) p.id: p};
    final corrections = repo.corrections(meetingId);
    final hasMinute = repo.latestMinute(meetingId) != null;
    return ListView(padding: const EdgeInsets.all(12), children: [
      InfoNote(tr('score.note')),
      const InfoNote('Cuando la evidencia es débil o hay dos candidatos parecidos, el hablante queda como desconocido o ambiguo para que usted lo confirme. '
          'Los fragmentos de esta reunión nunca se agregan automáticamente a los perfiles de voz.'),
      for (final c in clusters) _clusterCard(context, app, c, segs.where((s) => s.clusterId == c.id).toList(), persons, clusters),
      if (hasMinute)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: FilledButton.tonalIcon(
            onPressed: () => refreshMinuteFromSources(context, app, meetingId),
            icon: const Icon(Icons.sync),
            label: const Text('Aplicar correcciones a la minuta (nueva versión)'),
          ),
        ),
      if (corrections.isNotEmpty) ...[
        SectionTitle('Registro de correcciones (${corrections.length})'),
        for (final c in corrections.reversed.take(30))
          Text('${fmtDate(c['created_at'] as int)} · ${_corrLabel(c['kind'] as String)}', style: Theme.of(context).textTheme.bodySmall),
      ],
    ]);
  }

  String _corrLabel(String k) => switch (k) {
        'assign_cluster' => 'Hablante asignado en toda la reunión',
        'assign_segment' => 'Hablante corregido en un fragmento',
        'merge_clusters' => 'Hablantes fusionados',
        'split_cluster' => 'Hablante separado',
        'edit_text' => 'Texto editado',
        'rename_cluster' => 'Hablante renombrado',
        _ => k,
      };

  Widget _clusterCard(BuildContext context, AppState app, SpeakerCluster c, List<TranscriptSegment> segs, Map<String, Person> persons, List<SpeakerCluster> all) {
    final speech = segs.fold<int>(0, (a, s) => a + (s.endMs - s.startMs));
    final person = c.personId != null ? persons[c.personId] : null;
    final status = switch (c.assignment) {
      'auto' => c.review == ReviewState.reviewed ? 'Identificado (confirmado)' : 'Identificado automáticamente: revise',
      'manual' => 'Asignado manualmente',
      'ambiguous' => 'Ambiguo: dos o más perfiles parecidos',
      _ => 'Desconocido',
    };
    final cs = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(child: Icon(person != null ? Icons.person : Icons.help_outline)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(person?.displayName ?? c.label, style: Theme.of(context).textTheme.titleMedium),
                Text('$status · ${segs.length} fragmentos · ${fmtDuration(speech)} de habla', style: Theme.of(context).textTheme.bodySmall),
                if (c.matchScore != null)
                  Text('Indicador de similitud: ${c.matchScore!.toStringAsFixed(2)}${c.secondScore != null ? ' (siguiente candidato: ${c.secondScore!.toStringAsFixed(2)})' : ''} · modelo ${c.matchModelId ?? '-'}',
                      style: TextStyle(fontSize: 12, color: cs.outline)),
              ]),
            ),
          ]),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 4, children: [
            if (segs.isNotEmpty) OutlinedButton.icon(onPressed: () => audio.playFrom(segs.first.startMs, untilMs: segs.first.endMs), icon: const Icon(Icons.play_arrow), label: const Text('Escuchar')),
            if (c.assignment == 'auto' && c.review != ReviewState.reviewed && c.personId != null)
              FilledButton.tonalIcon(
                  onPressed: () {
                    app.s.repo.assignCluster(c.id, c.personId);
                    app.changed();
                  },
                  icon: const Icon(Icons.check),
                  label: const Text('Confirmar')),
            OutlinedButton.icon(onPressed: () => _assign(context, app, c, persons.values.toList()), icon: const Icon(Icons.person_search), label: const Text('Asignar persona')),
            if (c.personId != null)
              OutlinedButton.icon(
                  onPressed: () {
                    app.s.repo.assignCluster(c.id, null);
                    app.changed();
                  },
                  icon: const Icon(Icons.person_off),
                  label: const Text('Marcar desconocido')),
            OutlinedButton.icon(onPressed: () => _rename(context, app, c), icon: const Icon(Icons.label), label: const Text('Renombrar')),
            if (all.length > 1) OutlinedButton.icon(onPressed: () => _merge(context, app, c, all, persons), icon: const Icon(Icons.merge), label: const Text('Fusionar con…')),
            if (segs.length > 1) OutlinedButton.icon(onPressed: () => _split(context, app, c, segs), icon: const Icon(Icons.call_split), label: const Text('Separar fragmentos')),
          ]),
        ]),
      ),
    );
  }

  Future<void> _assign(BuildContext context, AppState app, SpeakerCluster c, List<Person> persons) async {
    if (persons.isEmpty) {
      showMessage(context, 'No hay personas registradas. Agréguelas en la sección Personas.');
      return;
    }
    final id = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text('¿Quién es "${c.label}"?'), children: [
        for (final p in persons) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, p.id), child: Text(p.displayName)),
      ]),
    );
    if (id == null) return;
    app.s.repo.assignCluster(c.id, id);
    app.changed();
  }

  Future<void> _rename(BuildContext context, AppState app, SpeakerCluster c) async {
    final t = await promptText(context, 'Nombre del hablante', initial: c.label, label: 'Etiqueta visible si no se vincula a una persona');
    if (t == null || t.trim().isEmpty) return;
    c.label = t.trim();
    app.s.repo.saveCluster(c);
    app.changed();
  }

  Future<void> _merge(BuildContext context, AppState app, SpeakerCluster c, List<SpeakerCluster> all, Map<String, Person> persons) async {
    final target = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(title: Text('Fusionar "${c.label}" dentro de…'), children: [
        for (final o in all.where((o) => o.id != c.id)) SimpleDialogOption(onPressed: () => Navigator.pop(ctx, o.id), child: Text(o.personId != null ? persons[o.personId]?.displayName ?? o.label : o.label)),
      ]),
    );
    if (target == null || !context.mounted) return;
    if (!await confirm(context, 'Fusionar hablantes', 'Todos los fragmentos de "${c.label}" pasarán al hablante elegido. La operación queda registrada.')) return;
    app.s.repo.mergeClusters(target, c.id);
    app.changed();
  }

  Future<void> _split(BuildContext context, AppState app, SpeakerCluster c, List<TranscriptSegment> segs) async {
    final selected = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          title: const Text('Separar en un nuevo hablante'),
          content: SizedBox(
            width: 560,
            height: 420,
            child: ListView(children: [
              for (final s in segs)
                CheckboxListTile(
                  value: selected.contains(s.id),
                  onChanged: (v) => setS(() => v! ? selected.add(s.id) : selected.remove(s.id)),
                  title: Text(s.text, maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text(fmtDuration(s.startMs)),
                  secondary: IconButton(icon: const Icon(Icons.play_arrow), onPressed: () => audio.playFrom(s.startMs, untilMs: s.endMs)),
                ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancelar')),
            FilledButton(onPressed: () => Navigator.pop(ctx, selected.isNotEmpty), child: const Text('Separar')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    app.s.repo.splitCluster(c.id, selected.toList());
    app.changed();
  }
}
