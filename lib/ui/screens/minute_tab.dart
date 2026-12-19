import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../app/processing.dart';
import '../../core/db/repository.dart';
import '../../core/minutes/minute_document.dart';
import '../../core/minutes/minute_editing.dart';
import '../../core/minutes/minutes_engine.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/meeting_audio.dart';
import '../widgets/photo_view.dart';

const structureLabels = {
  MinuteStructure.byTopic: 'Por temas',
  MinuteStructure.byParticipant: 'Por participante',
  MinuteStructure.mixed: 'Mixta (temas + participantes)',
  MinuteStructure.executiveSummary: 'Resumen ejecutivo',
  MinuteStructure.formalRecord: 'Acta formal',
};
const detailLabels = {
  DetailLevel.veryBrief: 'Muy breve',
  DetailLevel.brief: 'Breve',
  DetailLevel.standard: 'Estándar',
  DetailLevel.detailed: 'Detallada',
  DetailLevel.exhaustive: 'Exhaustiva',
};
const toneLabels = {MinuteTone.formal: 'Formal', MinuteTone.executive: 'Ejecutivo', MinuteTone.working: 'De trabajo'};

/// Segmentos vigentes más alias de sus versiones anteriores (para que la evidencia
/// apuntada a un fragmento luego editado se detecte como "texto editado").
List<ResolvedSegment> segmentsWithAliases(AppState app, String meetingId) {
  final repo = app.s.repo;
  final resolved = repo.resolvedSegments(meetingId);
  final raw = {for (final s in repo.segments(meetingId)) s.id: s};
  final out = [...resolved];
  for (final r in resolved) {
    if (raw[r.id]?.parentId == null) continue;
    for (final anc in repo.segmentHistory(r.id).skip(1)) {
      out.add(ResolvedSegment(id: anc.id, startMs: r.startMs, endMs: r.endMs, text: r.text, speakerKey: r.speakerKey, speakerLabel: r.speakerLabel, isKnownSpeaker: r.isKnownSpeaker, flags: r.flags));
    }
  }
  return out;
}

/// Aplica correcciones de hablantes y ediciones de texto a la minuta vigente, como nueva versión.
Future<void> refreshMinuteFromSources(BuildContext context, AppState app, String meetingId) async {
  final cur = app.s.repo.latestMinute(meetingId);
  if (cur == null) return;
  final doc = cur.document.copy();
  final n = refreshAgainstSources(doc, segmentsWithAliases(app, meetingId));
  app.s.repo.saveMinuteVersion(meetingId, doc, reason: 'Actualizada con correcciones de la transcripción ($n elemento(s) para revisar)', parentId: cur.id);
  app.changed();
  showMessage(context, n == 0 ? 'Minuta actualizada. Ningún elemento quedó afectado.' : 'Minuta actualizada: $n elemento(s) marcados para revisión.');
}

class MinuteTab extends StatelessWidget {
  const MinuteTab({super.key, required this.meetingId, required this.audio});
  final String meetingId;
  final MeetingAudio audio;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final repo = app.s.repo;
    final cur = repo.latestMinute(meetingId);
    final hasTranscript = repo.latestTranscriptVersion(meetingId) > 0;
    if (cur == null) {
      if (!hasTranscript) return const EmptyState(icon: Icons.article_outlined, text: 'La minuta se genera a partir de la transcripción. Procese primero el audio.');
      return EmptyState(
        icon: Icons.article_outlined,
        text: 'Hay transcripción pero todavía no hay minuta.',
        action: FilledButton.icon(onPressed: () => _configureAndGenerate(context, app, null), icon: const Icon(Icons.auto_awesome), label: const Text('Configurar y generar minuta')),
      );
    }
    final doc = cur.document;
    final reviewCount = doc.items.where((i) => i.needsReview).length;
    return ListView(padding: const EdgeInsets.all(12), children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(cur.isApproved ? Icons.verified : Icons.edit_note, color: cur.isApproved ? Colors.green : null),
              const SizedBox(width: 8),
              Expanded(child: Text('Versión ${cur.number} · ${cur.isApproved ? 'APROBADA' : 'Borrador'}', style: Theme.of(context).textTheme.titleMedium)),
            ]),
            Text('${cur.reason} · ${fmtDate(cur.createdAt)}', style: Theme.of(context).textTheme.bodySmall),
            Text('Estructura: ${structureLabels[doc.config.structure]} · Detalle: ${detailLabels[doc.config.detail]} · Tono: ${toneLabels[doc.config.tone]} · Motor: ${doc.generator}',
                style: Theme.of(context).textTheme.bodySmall),
            if (reviewCount > 0) InfoNote('$reviewCount elemento(s) necesitan revisión porque cambió su fuente.', icon: Icons.rate_review, warning: true),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 6, children: [
              FilledButton.tonalIcon(onPressed: () => _configureAndGenerate(context, app, cur), icon: const Icon(Icons.tune), label: const Text('Configurar y regenerar')),
              _LlmButton(meetingId: meetingId, config: doc.config),
              OutlinedButton.icon(onPressed: () => _versions(context, app), icon: const Icon(Icons.history), label: const Text('Versiones')),
              OutlinedButton.icon(onPressed: () => _addItem(context, app, cur), icon: const Icon(Icons.add), label: const Text('Agregar elemento')),
              OutlinedButton.icon(onPressed: () => refreshMinuteFromSources(context, app, meetingId), icon: const Icon(Icons.sync), label: const Text('Actualizar con correcciones')),
              if (!cur.isApproved)
                FilledButton.icon(
                  onPressed: () async {
                    if (reviewCount > 0 && !await confirm(context, 'Aprobar con elementos sin revisar', 'Hay $reviewCount elemento(s) marcados para revisión. ¿Aprobar de todos modos?')) return;
                    repo.approveMinute(cur.id);
                    app.changed();
                  },
                  icon: const Icon(Icons.verified),
                  label: const Text('Aprobar'),
                ),
            ]),
          ]),
        ),
      ),
      const InfoNote('Fidelidad: la minuta sólo registra decisiones, responsables y fechas expresados en la reunión. Si no se dijeron, figura "Sin asignar" o "Sin fecha definida". '
          'Cada elemento enlaza al fragmento de audio de donde surge.'),
      for (final s in doc.sections) _SectionCard(meetingId: meetingId, version: cur, section: s, audio: audio),
    ]);
  }

  Future<void> _configureAndGenerate(BuildContext context, AppState app, MinuteVersionRow? cur) async {
    final cfg = MinuteConfig.fromJson(cur?.document.config.toJson() ?? const {});
    final ok = await showDialog<bool>(context: context, builder: (c) => _ConfigDialog(config: cfg));
    if (ok != true || !context.mounted) return;
    await regenerate(context, app, meetingId, cfg, reason: cur == null ? 'Generada' : 'Regenerada con nueva configuración');
  }

  Future<void> _versions(BuildContext context, AppState app) async {
    final versions = app.s.repo.minuteVersions(meetingId);
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Versiones de la minuta'),
        content: SizedBox(
          width: 560,
          child: ListView(shrinkWrap: true, children: [
            for (final v in versions)
              ListTile(
                leading: Icon(v.isApproved ? Icons.verified : Icons.description_outlined),
                title: Text('Versión ${v.number}${v.isApproved ? ' (aprobada)' : ''}'),
                subtitle: Text('${v.reason}\n${fmtDate(v.createdAt)}'),
                isThreeLine: true,
                trailing: v.number == versions.first.number
                    ? const Text('Vigente')
                    : TextButton(
                        onPressed: () {
                          app.s.repo.restoreMinute(v.id);
                          app.changed();
                          Navigator.pop(c);
                          showMessage(context, 'Se restauró la versión ${v.number} como una nueva versión.');
                        },
                        child: const Text('Restaurar')),
              ),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cerrar'))],
      ),
    );
  }

  Future<void> _addItem(BuildContext context, AppState app, MinuteVersionRow cur) async {
    final doc = cur.document.copy();
    var type = ItemType.actionItem;
    var sectionKey = doc.sections.first.key;
    final text = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('Agregar elemento manual'),
          content: SizedBox(
            width: 480,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              DropdownButtonFormField<ItemType>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Tipo'),
                  items: [for (final t in ItemType.values.where((t) => t != ItemType.topic)) DropdownMenuItem(value: t, child: Text(itemTypeLabels[t]!))],
                  onChanged: (v) => setS(() => type = v!)),
              DropdownButtonFormField<String>(
                  initialValue: sectionKey,
                  decoration: const InputDecoration(labelText: 'Sección'),
                  items: [for (final s in doc.sections) DropdownMenuItem(value: s.key, child: Text(s.title, overflow: TextOverflow.ellipsis))],
                  onChanged: (v) => setS(() => sectionKey = v!)),
              TextField(controller: text, maxLines: 3, decoration: const InputDecoration(labelText: 'Texto')),
              const SizedBox(height: 8),
              const Text('Los elementos manuales se identifican como tales y no tienen evidencia en la transcripción.', style: TextStyle(fontSize: 12)),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Agregar'))],
        ),
      ),
    );
    if (ok != true || text.text.trim().isEmpty) return;
    final item = MinuteItem(id: const Uuid().v4(), type: type, text: text.text.trim(), origin: 'manual');
    doc.items.add(item);
    final s = doc.section(sectionKey)!;
    s.itemIds = [...s.itemIds, item.id];
    s.userEdited = true;
    app.s.repo.saveMinuteVersion(meetingId, doc, reason: 'Elemento agregado manualmente', parentId: cur.id);
    app.changed();
  }
}

/// Regenera (toda la minuta o una sección) respetando secciones bloqueadas y
/// mostrando diferencias antes de reemplazar texto editado por el usuario.
Future<void> regenerate(BuildContext context, AppState app, String meetingId, MinuteConfig cfg, {String? onlySection, required String reason}) async {
  final cur = app.s.repo.latestMinute(meetingId);
  final fresh = buildMinute(app.s, meetingId, cfg);
  if (cur == null) {
    app.s.repo.saveMinuteVersion(meetingId, fresh, reason: reason);
    app.changed();
    return;
  }
  final merged = mergeRegeneration(cur.document, fresh, onlySection: onlySection);
  for (final p in merged.pending) {
    if (!context.mounted) return;
    final accept = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Reemplazar "${p.current.title}"'),
        content: SizedBox(
          width: 640,
          height: 420,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('Usted editó esta sección. Revise las diferencias antes de reemplazarla:'),
            const SizedBox(height: 8),
            Expanded(
              child: ListView(children: [
                for (final d in p.diff)
                  Container(
                    color: d.op == DiffOp.insert ? Colors.green.withValues(alpha: 0.15) : d.op == DiffOp.delete ? Colors.red.withValues(alpha: 0.15) : null,
                    padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                    child: Text('${d.op == DiffOp.insert ? '+ ' : d.op == DiffOp.delete ? '− ' : '  '}${d.text}', style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                  ),
              ]),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Conservar mi versión')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Reemplazar')),
        ],
      ),
    );
    if (accept == true) acceptReplacement(merged.document, fresh, p);
  }
  app.s.repo.saveMinuteVersion(meetingId, merged.document, reason: reason, parentId: cur.id);
  app.changed();
}

/// Redacta la minuta con la IA local en segundo plano (respeta secciones bloqueadas y editadas).
class _LlmButton extends StatelessWidget {
  const _LlmButton({required this.meetingId, required this.config});
  final String meetingId;
  final MinuteConfig config;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final running = app.s.jobs.list(meetingId: meetingId).any((j) => j.kind == 'generate_minutes' && (j.state == JobState.pending || j.state == JobState.running));
    return FutureBuilder(
      future: app.s.llm.installedSelected(),
      builder: (context, snap) {
        final installed = snap.data != null;
        return Tooltip(
          message: installed ? 'Redacta resumen, decisiones y tareas con el modelo de lenguaje de este dispositivo.' : 'Instale el modelo de lenguaje local en Configuración > Modelos.',
          child: OutlinedButton.icon(
            onPressed: !installed || running
                ? null
                : () {
                    app.s.jobs.enqueue('generate_minutes', meetingId: meetingId, payload: {'config': config.toJson(), 'reason': 'Redactada con la IA local', 'engine': 'llm', 'merge': true});
                    app.changed();
                    showMessage(context, 'La IA local está redactando la minuta en segundo plano. Puede seguir usando la app; el avance se ve en la pestaña Resumen.');
                  },
            icon: running ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.auto_awesome),
            label: Text(running ? 'Redactando…' : 'Redactar con IA local'),
          ),
        );
      },
    );
  }
}

class _ConfigDialog extends StatefulWidget {
  const _ConfigDialog({required this.config});
  final MinuteConfig config;
  @override
  State<_ConfigDialog> createState() => _ConfigDialogState();
}

class _ConfigDialogState extends State<_ConfigDialog> {
  @override
  Widget build(BuildContext context) {
    final c = widget.config;
    return AlertDialog(
      title: const Text('Configuración de la minuta'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            DropdownButtonFormField<MinuteStructure>(
                initialValue: c.structure,
                decoration: const InputDecoration(labelText: 'Estructura'),
                items: [for (final e in structureLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                onChanged: (v) => setState(() => c.structure = v!)),
            const SizedBox(height: 12),
            Text('Nivel de detalle: ${detailLabels[c.detail]}'),
            Slider(value: c.detail.index.toDouble(), min: 0, max: 4, divisions: 4, label: detailLabels[c.detail], onChanged: (v) => setState(() => c.detail = DetailLevel.values[v.round()])),
            SegmentedButton<MinuteTone>(
              segments: [for (final e in toneLabels.entries) ButtonSegment(value: e.key, label: Text(e.value))],
              selected: {c.tone},
              onSelectionChanged: (s) => setState(() => c.tone = s.first),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: c.includeContext, onChanged: (v) => setState(() => c.includeContext = v!), title: const Text('Incluir contexto manual (separado)')),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: c.includeArguments, onChanged: (v) => setState(() => c.includeArguments = v!), title: const Text('Incluir argumentos y aportes')),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: c.includeAlternatives, onChanged: (v) => setState(() => c.includeAlternatives = v!), title: const Text('Incluir propuestas y alternativas')),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: c.includeDisagreements, onChanged: (v) => setState(() => c.includeDisagreements = v!), title: const Text('Incluir desacuerdos')),
            CheckboxListTile(contentPadding: EdgeInsets.zero, value: c.includePending, onChanged: (v) => setState(() => c.includePending = v!), title: const Text('Incluir pendientes y preguntas abiertas')),
            const InfoNote('Las secciones bloqueadas se conservan. Si editó una sección, verá las diferencias antes de reemplazarla.'),
          ]),
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Generar'))],
    );
  }
}

class _SectionCard extends StatelessWidget {
  const _SectionCard({required this.meetingId, required this.version, required this.section, required this.audio});
  final String meetingId;
  final MinuteVersionRow version;
  final MinuteSection section;
  final MeetingAudio audio;

  void _save(AppState app, MinuteDocument doc, String reason) {
    app.s.repo.saveMinuteVersion(meetingId, doc, reason: reason, parentId: version.id);
    app.changed();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final doc = version.document;
    final s = section;
    final items = s.itemIds.map(doc.item).whereType<MinuteItem>().toList();
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 4, 12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(s.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
            if (s.userEdited) const Tooltip(message: 'Editada por usted', child: Icon(Icons.edit, size: 16)),
            IconButton(
              tooltip: s.locked ? 'Desbloquear sección' : 'Bloquear sección (no se modifica al regenerar)',
              icon: Icon(s.locked ? Icons.lock : Icons.lock_open, size: 20),
              onPressed: () {
                final d = doc.copy();
                d.section(s.key)!.locked = !s.locked;
                _save(app, d, s.locked ? 'Sección "${s.title}" desbloqueada' : 'Sección "${s.title}" bloqueada');
              },
            ),
            PopupMenuButton<String>(
              tooltip: 'Acciones de la sección',
              onSelected: (v) => _action(context, app, v),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: Text('Editar texto')),
                if (!s.locked) ...[
                  const PopupMenuItem(value: 'regen', child: Text('Regenerar sólo esta sección')),
                  const PopupMenuItem(value: 'expand', child: Text('Ampliar (más detalle)')),
                  const PopupMenuItem(value: 'shrink', child: Text('Resumir (menos detalle)')),
                ],
              ],
            ),
          ]),
          if (s.body.isNotEmpty) Padding(padding: const EdgeInsets.only(right: 8, bottom: 6), child: SelectableText(s.body)),
          for (final it in items) _ItemTile(item: it, doc: doc, audio: audio, onEdit: () => _editItem(context, app, it)),
          if (items.isEmpty && s.body.isEmpty) const Text('Sin elementos.'),
        ]),
      ),
    );
  }

  Future<void> _action(BuildContext context, AppState app, String v) async {
    final doc = version.document;
    switch (v) {
      case 'edit':
        final t = await promptText(context, 'Editar "${section.title}"', initial: section.body, maxLines: 10, label: 'Texto de la sección');
        if (t == null || t == section.body) return;
        final d = doc.copy();
        d.section(section.key)!
          ..body = t
          ..userEdited = true;
        _save(app, d, 'Sección "${section.title}" editada');
      case 'regen':
      case 'expand':
      case 'shrink':
        final cfg = MinuteConfig.fromJson(doc.config.toJson());
        if (v == 'expand') cfg.detail = DetailLevel.values[(cfg.detail.index + 1).clamp(0, 4)];
        if (v == 'shrink') cfg.detail = DetailLevel.values[(cfg.detail.index - 1).clamp(0, 4)];
        final label = v == 'regen' ? 'regenerada' : v == 'expand' ? 'ampliada' : 'resumida';
        await regenerate(context, app, meetingId, cfg, onlySection: section.key, reason: 'Sección "${section.title}" $label');
    }
  }

  Future<void> _editItem(BuildContext context, AppState app, MinuteItem it) async {
    final doc = version.document.copy();
    final item = doc.item(it.id)!;
    final text = TextEditingController(text: item.text);
    final dueExpr = TextEditingController(text: item.due?.originalExpression ?? '');
    var type = item.type;
    var owner = item.ownerKey;
    var status = item.taskStatus;
    String? iso = item.due?.proposedIso;
    var confirmed = item.due?.confirmed ?? false;
    final owners = <String, String>{for (final sp in doc.speakers) sp.key: sp.label, for (final p in app.s.repo.persons()) 'person:${p.id}': p.displayName};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: Text('Editar ${itemTypeLabels[item.type]!.toLowerCase()}'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                DropdownButtonFormField<ItemType>(
                    initialValue: type,
                    decoration: const InputDecoration(labelText: 'Tipo'),
                    items: [for (final t in ItemType.values) DropdownMenuItem(value: t, child: Text(itemTypeLabels[t]!))],
                    onChanged: (v) => setS(() => type = v!)),
                TextField(controller: text, maxLines: 4, decoration: const InputDecoration(labelText: 'Texto')),
                if (type == ItemType.actionItem) ...[
                  DropdownButtonFormField<String?>(
                      initialValue: owners.containsKey(owner) ? owner : null,
                      decoration: const InputDecoration(labelText: 'Responsable'),
                      items: [const DropdownMenuItem<String?>(value: null, child: Text(unassigned)), for (final e in owners.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                      onChanged: (v) => setS(() => owner = v)),
                  TextField(controller: dueExpr, decoration: const InputDecoration(labelText: 'Plazo tal como se expresó', helperText: 'Vacío = Sin fecha definida')),
                  Row(children: [
                    Expanded(child: Text(iso == null ? 'Fecha propuesta: ninguna' : 'Fecha propuesta: $iso')),
                    TextButton(
                        onPressed: () async {
                          final d = await showDatePicker(context: c, initialDate: DateTime.tryParse(iso ?? '') ?? DateTime.now(), firstDate: DateTime(2000), lastDate: DateTime(2100));
                          if (d != null) setS(() => iso = d.toIso8601String().substring(0, 10));
                        },
                        child: const Text('Elegir')),
                    if (iso != null) IconButton(onPressed: () => setS(() => iso = null), icon: const Icon(Icons.clear), tooltip: 'Quitar fecha'),
                  ]),
                  CheckboxListTile(contentPadding: EdgeInsets.zero, value: confirmed, onChanged: (v) => setS(() => confirmed = v!), title: const Text('Fecha confirmada por mí')),
                  DropdownButtonFormField<TaskStatus>(
                      initialValue: status,
                      decoration: const InputDecoration(labelText: 'Estado'),
                      items: [for (final e in taskStatusLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                      onChanged: (v) => setS(() => status = v!)),
                ],
              ]),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () {
                  doc.items.removeWhere((x) => x.id == item.id);
                  for (final s in doc.sections) {
                    s.itemIds = s.itemIds.where((x) => x != item.id).toList();
                  }
                  Navigator.pop(c, true);
                },
                child: const Text('Quitar de la minuta')),
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
            FilledButton(
                onPressed: () {
                  item
                    ..type = type
                    ..text = text.text.trim()
                    ..ownerKey = owner
                    ..ownerLabel = owner == null ? unassigned : owners[owner]!
                    ..taskStatus = status
                    ..due = dueExpr.text.trim().isEmpty && iso == null ? null : DueDate(originalExpression: dueExpr.text.trim().isEmpty ? '(fijada manualmente)' : dueExpr.text.trim(), proposedIso: iso, confirmed: confirmed)
                    ..origin = 'manual'
                    ..needsReview = false
                    ..reviewReason = null;
                  Navigator.pop(c, true);
                },
                child: const Text('Guardar')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    for (final s in doc.sections.where((s) => s.itemIds.contains(it.id) || s.key == section.key)) {
      s.userEdited = true;
    }
    _save(app, doc, 'Elemento editado manualmente');
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item, required this.doc, required this.audio, required this.onEdit});
  final MinuteItem item;
  final MinuteDocument doc;
  final MeetingAudio audio;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final i = item;
    final who = i.speakerKeys.map(doc.speakerLabel).toSet().join(', ');
    return InkWell(
      onTap: onEdit,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            margin: const EdgeInsets.only(top: 2, right: 8),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: itemColor(i.type).withValues(alpha: 0.18), borderRadius: BorderRadius.circular(4)),
            child: Text(itemTypeLabels[i.type]!, style: TextStyle(fontSize: 11, color: cs.onSurface)),
          ),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(i.text),
              if (i.detail != null && i.detail!.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 2), child: Text(i.detail!, style: Theme.of(context).textTheme.bodySmall)),
              if (i.type == ItemType.image && i.attachmentId != null) Padding(padding: const EdgeInsets.only(top: 4), child: PhotoThumb(photoId: i.attachmentId!, size: 140)),
              if (i.type == ItemType.actionItem)
                Text('Responsable: ${i.ownerLabel} · Plazo: ${i.due == null ? noDate : '"${i.due!.originalExpression}"${i.due!.proposedIso != null ? ' → ${i.due!.proposedIso}${i.due!.confirmed ? ' (confirmada)' : ' (propuesta, sin confirmar)'}' : ''}'} · ${taskStatusLabels[i.taskStatus]}',
                    style: Theme.of(context).textTheme.bodySmall),
              if (who.isNotEmpty && i.type != ItemType.topic) Text(who, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.outline)),
              if (i.origin == 'manual') Text('Agregado o editado manualmente', style: TextStyle(fontSize: 11, color: cs.outline, fontStyle: FontStyle.italic)),
              if (i.origin == 'llm' && i.type != ItemType.topic) Text('Redactado por la IA local a partir de lo citado (no es una cita textual)', style: TextStyle(fontSize: 11, color: cs.outline, fontStyle: FontStyle.italic)),
              if (i.needsReview) Text('Revisar: ${i.reviewReason ?? ''}', style: TextStyle(fontSize: 12, color: cs.error)),
            ]),
          ),
          for (final ev in i.evidence.take(3))
            IconButton(
              visualDensity: VisualDensity.compact,
              tooltip: 'Escuchar evidencia (${fmtDuration(ev.startMs)})${ev.isExactQuote ? ' · cita literal' : ''}',
              icon: const Icon(Icons.play_circle_outline, size: 20),
              onPressed: () => audio.playFrom(ev.startMs, untilMs: ev.endMs),
            ),
        ]),
      ),
    );
  }
}

Color itemColor(ItemType t) => switch (t) {
      ItemType.decision => Colors.green,
      ItemType.actionItem => Colors.blue,
      ItemType.disagreement => Colors.red,
      ItemType.proposal => Colors.orange,
      ItemType.risk => Colors.deepOrange,
      ItemType.openQuestion || ItemType.pending => Colors.purple,
      ItemType.conclusion => Colors.teal,
      ItemType.topic => Colors.indigo,
      _ => Colors.grey,
    };
