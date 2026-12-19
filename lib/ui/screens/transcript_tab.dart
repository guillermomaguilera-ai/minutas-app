import 'package:material_ui/material_ui.dart';

import '../../core/minutes/minutes_engine.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/meeting_audio.dart';

/// Transcripción navegable: búsqueda, filtro por hablante, reproducción desde un
/// fragmento, edición (conserva el original), anotaciones y corrección del hablante.
class TranscriptTab extends StatefulWidget {
  const TranscriptTab({super.key, required this.meetingId, required this.audio});
  final String meetingId;
  final MeetingAudio audio;
  @override
  State<TranscriptTab> createState() => _TranscriptTabState();
}

class _TranscriptTabState extends State<TranscriptTab> {
  final _search = TextEditingController();
  String? _speaker;
  bool _onlyFlagged = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final repo = app.s.repo;
    final resolved = repo.resolvedSegments(widget.meetingId);
    if (resolved.isEmpty) {
      return const EmptyState(icon: Icons.subject, text: 'Todavía no hay transcripción. Procese el audio de la reunión desde la pestaña Resumen.');
    }
    final raw = {for (final s in repo.segments(widget.meetingId)) s.id: s};
    final speakers = <String, String>{for (final s in resolved) s.speakerKey: s.speakerLabel};
    final q = _search.text.trim().toLowerCase();
    final shown = resolved.where((s) {
      if (_speaker != null && s.speakerKey != _speaker) return false;
      if (_onlyFlagged && s.flags.isEmpty) return false;
      if (q.isNotEmpty && !s.text.toLowerCase().contains(q)) return false;
      return true;
    }).toList();
    final version = repo.latestTranscriptVersion(widget.meetingId);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SizedBox(
            width: 280,
            child: TextField(controller: _search, onChanged: (_) => setState(() {}), decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Buscar en la transcripción', isDense: true, border: OutlineInputBorder())),
          ),
          DropdownButton<String?>(
            value: _speaker,
            hint: const Text('Todos los hablantes'),
            items: [const DropdownMenuItem<String?>(value: null, child: Text('Todos los hablantes')), for (final e in speakers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => _speaker = v),
          ),
          FilterChip(label: const Text('Sólo con advertencias'), selected: _onlyFlagged, onSelected: (v) => setState(() => _onlyFlagged = v)),
          Text('${shown.length} de ${resolved.length} fragmentos · versión $version', style: Theme.of(context).textTheme.bodySmall),
        ]),
      ),
      Expanded(
        child: ListView.builder(
          padding: const EdgeInsets.all(8),
          itemCount: shown.length,
          itemBuilder: (_, i) => _SegmentTile(seg: shown[i], raw: raw[shown[i].id], audio: widget.audio, highlight: q, onChanged: () => app.changed()),
        ),
      ),
    ]);
  }
}

class _SegmentTile extends StatelessWidget {
  const _SegmentTile({required this.seg, required this.raw, required this.audio, required this.highlight, required this.onChanged});
  final ResolvedSegment seg;
  final TranscriptSegment? raw;
  final MeetingAudio audio;
  final String highlight;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final edited = raw?.parentId != null;
    final color = Colors.primaries[seg.speakerKey.hashCode.abs() % Colors.primaries.length];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 3),
      child: InkWell(
        onTap: () => audio.playFrom(seg.startMs, untilMs: seg.endMs),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 4, height: 40, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Flexible(child: Text(seg.speakerLabel, style: TextStyle(fontWeight: FontWeight.w600, color: seg.isKnownSpeaker ? null : cs.outline))),
                  const SizedBox(width: 8),
                  Text('${fmtDuration(seg.startMs)} – ${fmtDuration(seg.endMs)}', style: Theme.of(context).textTheme.bodySmall),
                  if (edited) ...[const SizedBox(width: 8), const Tooltip(message: 'Texto editado manualmente (se conserva el original)', child: Icon(Icons.edit, size: 14))],
                ]),
                const SizedBox(height: 4),
                _highlighted(context, seg.text, highlight),
                if (raw != null && raw!.note.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Nota: ${raw!.note}', style: const TextStyle(fontStyle: FontStyle.italic))),
                if (seg.flags.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Wrap(spacing: 4, runSpacing: 4, children: [
                      for (final f in seg.flags)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(4)),
                          child: Text(segmentFlagLabels[f] ?? f, style: TextStyle(fontSize: 11, color: cs.onTertiaryContainer)),
                        ),
                    ]),
                  ),
              ]),
            ),
            PopupMenuButton<String>(
              tooltip: 'Acciones del fragmento',
              onSelected: (v) => _action(context, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'play', child: Text('Reproducir fragmento')),
                const PopupMenuItem(value: 'edit', child: Text('Editar texto')),
                const PopupMenuItem(value: 'note', child: Text('Agregar nota')),
                const PopupMenuItem(value: 'speaker', child: Text('Corregir hablante de este fragmento')),
                if (edited) const PopupMenuItem(value: 'history', child: Text('Ver original e historial')),
              ],
            ),
          ]),
        ),
      ),
    );
  }

  Widget _highlighted(BuildContext context, String text, String q) {
    if (q.isEmpty) return SelectableText(text);
    final lower = text.toLowerCase();
    final spans = <TextSpan>[];
    var i = 0;
    while (true) {
      final j = lower.indexOf(q, i);
      if (j < 0) {
        spans.add(TextSpan(text: text.substring(i)));
        break;
      }
      spans.add(TextSpan(text: text.substring(i, j)));
      spans.add(TextSpan(text: text.substring(j, j + q.length), style: const TextStyle(backgroundColor: Colors.yellow, color: Colors.black)));
      i = j + q.length;
    }
    return Text.rich(TextSpan(children: spans, style: DefaultTextStyle.of(context).style));
  }

  Future<void> _action(BuildContext context, String v) async {
    final app = AppScope.read(context);
    final repo = app.s.repo;
    final r = raw;
    if (r == null) return;
    switch (v) {
      case 'play':
        await audio.playFrom(seg.startMs, untilMs: seg.endMs);
      case 'edit':
        final t = await promptText(context, 'Editar fragmento ${fmtDuration(seg.startMs)}', initial: r.text, maxLines: 6, label: 'Texto');
        if (t != null && t.trim().isNotEmpty && t.trim() != r.text) {
          repo.editSegmentText(r, t.trim());
          onChanged();
          if (context.mounted) showMessage(context, 'Texto actualizado. La minuta marcará para revisión los elementos basados en este fragmento al actualizarla.');
        }
      case 'note':
        final t = await promptText(context, 'Nota del fragmento', initial: r.note, maxLines: 3);
        if (t != null) {
          repo.annotateSegment(r.id, t.trim());
          onChanged();
        }
      case 'speaker':
        final persons = repo.persons();
        final sel = await showDialog<(bool, String?)>(
          context: context,
          builder: (c) => SimpleDialog(title: const Text('¿Quién habla en este fragmento?'), children: [
            SimpleDialogOption(onPressed: () => Navigator.pop(c, (true, null)), child: const Text('Quitar corrección (usar el hablante detectado)')),
            for (final p in persons) SimpleDialogOption(onPressed: () => Navigator.pop(c, (true, p.id)), child: Text(p.displayName)),
          ]),
        );
        if (sel != null) {
          repo.assignSegment(r, sel.$2);
          onChanged();
        }
      case 'history':
        final hist = repo.segmentHistory(r.id);
        if (!context.mounted) return;
        await showDialog<void>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Historial del fragmento'),
            content: SizedBox(
              width: 520,
              child: ListView(shrinkWrap: true, children: [
                ListTile(title: const Text('Transcripción original del motor'), subtitle: Text(hist.last.originalText ?? hist.last.text)),
                for (final h in hist.reversed) ListTile(title: Text(h.parentId == null ? 'Versión inicial' : 'Edición manual'), subtitle: Text(h.text)),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cerrar'))],
          ),
        );
    }
  }
}
