import 'package:material_ui/material_ui.dart';

import '../../core/minutes/minute_document.dart';
import '../../core/minutes/minute_editing.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/diagrams.dart';
import '../widgets/meeting_audio.dart';
import 'minute_tab.dart';

enum _View { cards, map, timeline, board, decisions, participation }

const _viewLabels = {
  _View.cards: ('Tarjetas', Icons.view_module),
  _View.map: ('Mapa conceptual', Icons.hub),
  _View.timeline: ('Línea de tiempo', Icons.timeline),
  _View.board: ('Tablero de tareas', Icons.view_kanban),
  _View.decisions: ('Diagrama de decisiones', Icons.account_tree),
  _View.participation: ('Participación', Icons.bar_chart),
};

/// Todas las vistas derivan de la versión vigente de la minuta y de la
/// transcripción: no hay datos propios de cada vista.
class VisualTab extends StatefulWidget {
  const VisualTab({super.key, required this.meetingId, required this.audio});
  final String meetingId;
  final MeetingAudio audio;
  @override
  State<VisualTab> createState() => _VisualTabState();
}

class _VisualTabState extends State<VisualTab> {
  _View _view = _View.cards;
  String? _speaker;
  final Set<ItemType> _types = {};
  bool _asText = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final cur = app.s.repo.latestMinute(widget.meetingId);
    if (cur == null) return const EmptyState(icon: Icons.insights, text: 'Las visualizaciones se generan a partir de la minuta. Genere la minuta primero.');
    final doc = cur.document;
    final items = doc.items.where((i) {
      if (_speaker != null && !i.speakerKeys.contains(_speaker) && i.ownerKey != _speaker) return false;
      if (_types.isNotEmpty && !_types.contains(i.type)) return false;
      return true;
    }).toList();
    final presentTypes = doc.items.map((i) => i.type).toSet();
    return Column(children: [
      SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
        child: Row(children: [
          for (final v in _View.values)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: ChoiceChip(avatar: Icon(_viewLabels[v]!.$2, size: 18), label: Text(_viewLabels[v]!.$1), selected: _view == v, onSelected: (_) => setState(() => _view = v)),
            ),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        child: Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
          DropdownButton<String?>(
            value: _speaker,
            items: [const DropdownMenuItem<String?>(value: null, child: Text('Todos los participantes')), for (final s in doc.speakers) DropdownMenuItem(value: s.key, child: Text(s.label))],
            onChanged: (v) => setState(() => _speaker = v),
          ),
          PopupMenuButton<ItemType>(
            tooltip: 'Filtrar por tipo',
            child: Chip(avatar: const Icon(Icons.filter_list, size: 18), label: Text(_types.isEmpty ? 'Todos los tipos' : '${_types.length} tipo(s)')),
            itemBuilder: (_) => [
              for (final t in ItemType.values.where(presentTypes.contains))
                CheckedPopupMenuItem(value: t, checked: _types.contains(t), child: Text(itemTypeLabels[t]!)),
            ],
            onSelected: (t) => setState(() => _types.contains(t) ? _types.remove(t) : _types.add(t)),
          ),
          if (_types.isNotEmpty || _speaker != null) TextButton(onPressed: () => setState(() { _types.clear(); _speaker = null; }), child: const Text('Quitar filtros')),
          FilterChip(avatar: const Icon(Icons.text_snippet, size: 18), label: const Text('Alternativa en texto'), selected: _asText, onSelected: (v) => setState(() => _asText = v)),
        ]),
      ),
      const Divider(height: 1),
      Expanded(child: _asText ? _textView(app, doc, items) : _body(app, cur.id, doc, items)),
    ]);
  }

  Widget _body(AppState app, String versionId, MinuteDocument doc, List<MinuteItem> items) {
    final cs = Theme.of(context).colorScheme;
    switch (_view) {
      case _View.cards:
        final cards = items.where((i) => i.type != ItemType.contribution).toList();
        if (cards.isEmpty) return const EmptyState(icon: Icons.filter_alt_off, text: 'Ningún elemento coincide con los filtros.');
        return GridView.extent(
          maxCrossAxisExtent: 340,
          childAspectRatio: 1.55,
          padding: const EdgeInsets.all(8),
          children: [
            for (final i in cards)
              Card(
                shape: RoundedRectangleBorder(side: BorderSide(color: itemColor(i.type), width: 1.5), borderRadius: BorderRadius.circular(12)),
                child: InkWell(
                  onTap: i.evidence.isEmpty ? null : () => widget.audio.playFrom(i.evidence.first.startMs, untilMs: i.evidence.first.endMs),
                  child: Padding(
                    padding: const EdgeInsets.all(10),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(itemTypeLabels[i.type]!.toUpperCase(), style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: itemColor(i.type))),
                      const SizedBox(height: 4),
                      Expanded(child: Text(i.text, overflow: TextOverflow.fade)),
                      if (i.type == ItemType.actionItem) Text('${i.ownerLabel} · ${i.due?.originalExpression ?? noDate}', style: Theme.of(context).textTheme.bodySmall),
                      if (i.speakerKeys.isNotEmpty && i.type != ItemType.topic) Text(i.speakerKeys.map(doc.speakerLabel).toSet().join(', '), style: TextStyle(fontSize: 11, color: cs.outline)),
                      if (i.needsReview) Text('Requiere revisión', style: TextStyle(fontSize: 11, color: cs.error)),
                    ]),
                  ),
                ),
              ),
          ],
        );
      case _View.map:
        return InteractiveViewer(
          constrained: false,
          minScale: 0.3,
          maxScale: 3,
          boundaryMargin: const EdgeInsets.all(200),
          child: Semantics(
            label: 'Mapa conceptual. Use la alternativa en texto para una lectura accesible.',
            child: CustomPaint(size: ConceptMapPainter.canvasSize, painter: ConceptMapPainter(doc, items, cs.onSurface)),
          ),
        );
      case _View.timeline:
        final timed = items.where((i) => i.evidence.isNotEmpty && i.type != ItemType.contribution && i.type != ItemType.topic).toList()..sort((a, b) => a.evidence.first.startMs.compareTo(b.evidence.first.startMs));
        final segs = app.s.repo.resolvedSegments(widget.meetingId);
        final total = segs.isEmpty ? 1 : segs.last.endMs;
        final lanes = <String, List<(int, int)>>{};
        final labels = <String, String>{};
        for (final s in segs) {
          lanes.putIfAbsent(s.speakerKey, () => []).add((s.startMs, s.endMs));
          labels[s.speakerKey] = s.speakerLabel;
        }
        return ListView(padding: const EdgeInsets.all(12), children: [
          const SectionTitle('Intervenciones por participante'),
          for (final e in lanes.entries)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(children: [
                SizedBox(width: 140, child: Text(labels[e.key]!, overflow: TextOverflow.ellipsis)),
                Expanded(
                  child: LayoutBuilder(
                    builder: (_, c) => GestureDetector(
                      onTapDown: (d) => widget.audio.playFrom((d.localPosition.dx / c.maxWidth * total).round()),
                      child: CustomPaint(size: Size(c.maxWidth, 18), painter: _LanePainter(e.value, total, Colors.primaries[e.key.hashCode.abs() % Colors.primaries.length], cs.surfaceContainerHighest)),
                    ),
                  ),
                ),
              ]),
            ),
          const SectionTitle('Momentos clave'),
          if (timed.isEmpty) const Text('No hay elementos con evidencia temporal para los filtros elegidos.'),
          for (final i in timed)
            ListTile(
              leading: CircleAvatar(radius: 14, backgroundColor: itemColor(i.type), child: const Icon(Icons.circle, size: 8, color: Colors.white)),
              title: Text(i.text),
              subtitle: Text('${itemTypeLabels[i.type]} · ${i.speakerKeys.map(doc.speakerLabel).toSet().join(', ')}'),
              trailing: Text(fmtDuration(i.evidence.first.startMs)),
              onTap: () => widget.audio.playFrom(i.evidence.first.startMs, untilMs: i.evidence.first.endMs),
            ),
        ]);
      case _View.board:
        final tasks = items.where((i) => i.type == ItemType.actionItem).toList();
        if (tasks.isEmpty) return const EmptyState(icon: Icons.task_alt, text: 'No se registraron tareas.');
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.all(8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (final st in TaskStatus.values)
              Container(
                width: 300,
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('${taskStatusLabels[st]} (${tasks.where((t) => t.taskStatus == st).length})', style: const TextStyle(fontWeight: FontWeight.bold)),
                  for (final t in tasks.where((t) => t.taskStatus == st))
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(8),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Text(t.text),
                          const SizedBox(height: 4),
                          Text('Responsable: ${t.ownerLabel}', style: Theme.of(context).textTheme.bodySmall),
                          Text('Plazo: ${t.due?.originalExpression ?? noDate}${t.due?.proposedIso != null ? ' (${t.due!.proposedIso})' : ''}', style: Theme.of(context).textTheme.bodySmall),
                          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                            if (st.index > 0) IconButton(tooltip: 'Mover a ${taskStatusLabels[TaskStatus.values[st.index - 1]]}', icon: const Icon(Icons.arrow_back, size: 18), onPressed: () => _move(app, doc, versionId, t, TaskStatus.values[st.index - 1])),
                            if (st.index < 2) IconButton(tooltip: 'Mover a ${taskStatusLabels[TaskStatus.values[st.index + 1]]}', icon: const Icon(Icons.arrow_forward, size: 18), onPressed: () => _move(app, doc, versionId, t, TaskStatus.values[st.index + 1])),
                          ]),
                        ]),
                      ),
                    ),
                ]),
              ),
          ]),
        );
      case _View.decisions:
        final filtered = MinuteDocument.fromJson(doc.toJson())..items.retainWhere((i) => i.type == ItemType.topic || items.any((x) => x.id == i.id));
        final rows = decisionRows(filtered);
        if (rows.isEmpty) return const EmptyState(icon: Icons.account_tree, text: 'No hay propuestas, decisiones ni tareas para diagramar.');
        final size = DecisionDiagramPainter.measure(rows);
        return InteractiveViewer(
          constrained: false,
          minScale: 0.3,
          maxScale: 3,
          boundaryMargin: const EdgeInsets.all(100),
          child: Semantics(label: 'Diagrama de decisiones. Use la alternativa en texto para una lectura accesible.', child: CustomPaint(size: size, painter: DecisionDiagramPainter(rows, textColor: cs.onSurface, lineColor: cs.onSurfaceVariant))),
        );
      case _View.participation:
        final segs = app.s.repo.resolvedSegments(widget.meetingId);
        final time = <String, int>{}, turns = <String, int>{}, labels = <String, String>{};
        for (final s in segs) {
          time[s.speakerKey] = (time[s.speakerKey] ?? 0) + s.endMs - s.startMs;
          turns[s.speakerKey] = (turns[s.speakerKey] ?? 0) + 1;
          labels[s.speakerKey] = s.speakerLabel;
        }
        final totalT = time.values.fold<int>(0, (a, b) => a + b);
        final contrib = <String, int>{};
        for (final i in doc.items.where((i) => i.type != ItemType.topic)) {
          for (final k in i.speakerKeys.toSet()) {
            contrib[k] = (contrib[k] ?? 0) + 1;
          }
        }
        final keys = time.keys.toList()..sort((a, b) => time[b]!.compareTo(time[a]!));
        return ListView(padding: const EdgeInsets.all(12), children: [
          const InfoNote('La participación se mide por tiempo de habla detectado. No evalúa calidad ni relevancia de las intervenciones.'),
          for (final k in keys)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${labels[k]} · ${fmtDuration(time[k]!)} (${(100 * time[k]! / (totalT == 0 ? 1 : totalT)).toStringAsFixed(0)} %) · ${turns[k]} intervenciones · ${contrib[k] ?? 0} elementos de minuta'),
                const SizedBox(height: 4),
                LinearProgressIndicator(value: totalT == 0 ? 0 : time[k]! / totalT, minHeight: 12, color: Colors.primaries[k.hashCode.abs() % Colors.primaries.length]),
              ]),
            ),
        ]);
    }
  }

  void _move(AppState app, MinuteDocument doc, String versionId, MinuteItem t, TaskStatus to) {
    final d = doc.copy();
    d.item(t.id)!.taskStatus = to;
    app.s.repo.saveMinuteVersion(widget.meetingId, d, reason: 'Tarea movida a "${taskStatusLabels[to]}"', parentId: versionId);
    app.changed();
  }

  /// Alternativa textual accesible de la vista actual.
  Widget _textView(AppState app, MinuteDocument doc, List<MinuteItem> items) {
    final b = StringBuffer();
    switch (_view) {
      case _View.decisions:
        for (final r in decisionRows(doc)) {
          b.writeln('Tema: ${r.topic}');
          for (final (label, list) in [('Propuestas', r.proposals), ('Desacuerdos', r.disagreements), ('Decisiones', r.decisions), ('Tareas', r.tasks), ('Pendientes', r.pending)]) {
            for (final i in list.where(items.contains)) {
              b.writeln('  $label: ${i.text}${i.type == ItemType.actionItem ? ' (responsable: ${i.ownerLabel}; plazo: ${i.due?.originalExpression ?? noDate})' : ''}');
            }
          }
          b.writeln();
        }
      case _View.board:
        for (final st in TaskStatus.values) {
          b.writeln('${taskStatusLabels[st]}:');
          for (final t in items.where((i) => i.type == ItemType.actionItem && i.taskStatus == st)) {
            b.writeln('  - ${t.text} (responsable: ${t.ownerLabel}; plazo: ${t.due?.originalExpression ?? noDate})');
          }
        }
      case _View.timeline:
        final timed = items.where((i) => i.evidence.isNotEmpty).toList()..sort((a, b) => a.evidence.first.startMs.compareTo(b.evidence.first.startMs));
        for (final i in timed) {
          b.writeln('${fmtDuration(i.evidence.first.startMs)} · ${itemTypeLabels[i.type]}: ${i.text}');
        }
      case _View.participation:
        final time = <String, int>{}, labels = <String, String>{};
        for (final s in app.s.repo.resolvedSegments(widget.meetingId)) {
          time[s.speakerKey] = (time[s.speakerKey] ?? 0) + s.endMs - s.startMs;
          labels[s.speakerKey] = s.speakerLabel;
        }
        final total = time.values.fold<int>(0, (a, b) => a + b);
        for (final e in time.entries.toList()..sort((a, b) => b.value.compareTo(a.value))) {
          b.writeln('${labels[e.key]}: ${fmtDuration(e.value)} de habla (${(100 * e.value / (total == 0 ? 1 : total)).toStringAsFixed(0)} %)');
        }
      case _View.map:
        for (final t in doc.ofType(ItemType.topic)) {
          b.writeln('Tema: ${t.text}');
          for (final i in items.where((i) => i.topicId == t.id && i.type != ItemType.contribution && i.type != ItemType.topic)) {
            b.writeln('  ${itemTypeLabels[i.type]}: ${i.text}');
          }
        }
      case _View.cards:
        for (final s in doc.sections) {
          b.writeln(s.title.toUpperCase());
          final filtered = MinuteDocument.fromJson(doc.toJson())..items.retainWhere(items.contains);
          final text = sectionText(filtered, s);
          if (text.isNotEmpty) b.writeln(text);
          b.writeln();
        }
    }
    return SingleChildScrollView(padding: const EdgeInsets.all(16), child: SelectableText(b.toString().trim().isEmpty ? 'Sin contenido para los filtros elegidos.' : b.toString()));
  }
}

class _LanePainter extends CustomPainter {
  _LanePainter(this.spans, this.total, this.color, this.bg);
  final List<(int, int)> spans;
  final int total;
  final Color color, bg;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(4)), Paint()..color = bg);
    final p = Paint()..color = color;
    for (final (a, b) in spans) {
      final x0 = a / total * size.width, x1 = b / total * size.width;
      canvas.drawRect(Rect.fromLTRB(x0, 2, x1 < x0 + 1 ? x0 + 1 : x1, size.height - 2), p);
    }
  }

  @override
  bool shouldRepaint(covariant _LanePainter old) => old.spans != spans;
}
