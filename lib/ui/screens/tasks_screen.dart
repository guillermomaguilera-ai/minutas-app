import 'package:material_ui/material_ui.dart';

import '../../core/minutes/date_interpreter.dart';
import '../../core/minutes/minute_document.dart';
import '../../core/tasks/task_board.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import 'meeting_screen.dart';

/// Tablero de tareas de todas las reuniones: estado, responsable y plazo.
class TasksScreen extends StatefulWidget {
  const TasksScreen({super.key});
  @override
  State<TasksScreen> createState() => _TasksScreenState();
}

enum _Filter { open, overdue, all, done }

class _TasksScreenState extends State<TasksScreen> {
  _Filter _filter = _Filter.open;
  String? _person; // id de persona o null (todas)
  bool _board = false;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final board = TaskBoard(app.s.repo);
    var tasks = board.all();
    final people = app.s.repo.persons();
    if (_person != null) tasks = tasks.where((t) => t.ownerPersonId == _person).toList();
    tasks = switch (_filter) {
      _Filter.open => tasks.where((t) => t.item.taskStatus != TaskStatus.done).toList(),
      _Filter.overdue => tasks.where((t) => t.isOverdue).toList(),
      _Filter.done => tasks.where((t) => t.item.taskStatus == TaskStatus.done).toList(),
      _Filter.all => tasks,
    };
    final overdue = board.all().where((t) => t.isOverdue).length;
    return Scaffold(
      appBar: AppBar(title: const Text('Tareas de todas las reuniones'), actions: [
        IconButton(
          tooltip: _board ? 'Ver como lista' : 'Ver como tablero',
          icon: Icon(_board ? Icons.view_list : Icons.view_kanban_outlined),
          onPressed: () => setState(() => _board = !_board),
        ),
      ]),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            for (final f in _Filter.values)
              ChoiceChip(
                label: Text(switch (f) {
                  _Filter.open => 'Abiertas',
                  _Filter.overdue => 'Vencidas${overdue > 0 ? ' ($overdue)' : ''}',
                  _Filter.all => 'Todas',
                  _Filter.done => 'Completadas',
                }),
                selected: _filter == f,
                onSelected: (_) => setState(() => _filter = f),
              ),
            DropdownButton<String?>(
              value: _person,
              hint: const Text('Responsable'),
              items: [
                const DropdownMenuItem(value: null, child: Text('Todos los responsables')),
                for (final p in people) DropdownMenuItem(value: p.id, child: Text(p.displayName)),
              ],
              onChanged: (v) => setState(() => _person = v),
            ),
          ]),
        ),
        Expanded(
          child: tasks.isEmpty
              ? const EmptyState(icon: Icons.task_alt, text: 'No hay tareas con este filtro. Las tareas surgen de las minutas de sus reuniones.')
              : _board
                  ? _kanban(context, tasks)
                  : ListView(padding: const EdgeInsets.all(12), children: [for (final t in tasks) TaskCard(task: t)]),
        ),
      ]),
    );
  }

  Widget _kanban(BuildContext context, List<BoardTask> tasks) {
    return LayoutBuilder(builder: (context, c) {
      final narrow = c.maxWidth < 700;
      final cols = [
        for (final st in TaskStatus.values)
          SizedBox(
            width: narrow ? 300 : c.maxWidth / 3,
            child: DragTarget<BoardTask>(
              onAcceptWithDetails: (d) {
                final app = AppScope.read(context);
                TaskBoard(app.s.repo).update(d.data, status: st);
                app.changed();
              },
              builder: (context, cand, _) => Card(
                color: cand.isNotEmpty ? Theme.of(context).colorScheme.primaryContainer : null,
                child: Column(children: [
                  Padding(padding: const EdgeInsets.all(8), child: Text('${taskStatusLabels[st]} (${tasks.where((t) => t.item.taskStatus == st).length})', style: Theme.of(context).textTheme.titleSmall)),
                  Expanded(
                    child: ListView(padding: const EdgeInsets.all(6), children: [
                      for (final t in tasks.where((t) => t.item.taskStatus == st))
                        LongPressDraggable<BoardTask>(
                          data: t,
                          feedback: SizedBox(width: 260, child: Material(elevation: 6, child: Padding(padding: const EdgeInsets.all(8), child: Text(t.item.text)))),
                          child: TaskCard(task: t, compact: true),
                        ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
      ];
      return narrow ? ListView(scrollDirection: Axis.horizontal, children: cols) : Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: cols);
    });
  }
}

String fmtIsoDate(String? iso) {
  final d = iso == null ? null : DateTime.tryParse(iso);
  if (d == null) return noDate;
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';
}

class TaskCard extends StatelessWidget {
  const TaskCard({super.key, required this.task, this.compact = false});
  final BoardTask task;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final t = task;
    final cs = Theme.of(context).colorScheme;
    final d = t.meetingDate;
    return Card(
      child: InkWell(
        onTap: () => editTaskDialog(context, t),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(
                t.item.taskStatus == TaskStatus.done ? Icons.check_circle : (t.isOverdue ? Icons.error_outline : Icons.radio_button_unchecked),
                size: 18,
                color: t.item.taskStatus == TaskStatus.done ? Colors.green : (t.isOverdue ? cs.error : null),
              ),
              const SizedBox(width: 6),
              Expanded(child: Text(t.item.text, style: t.item.taskStatus == TaskStatus.done ? const TextStyle(decoration: TextDecoration.lineThrough) : null)),
              if (t.isDemo) const DemoBadge(),
            ]),
            const SizedBox(height: 4),
            Text('Responsable: ${t.item.ownerLabel} · Plazo: ${t.item.due?.proposedIso != null ? fmtIsoDate(t.item.due!.proposedIso) + (t.item.due!.confirmed ? '' : ' (propuesto)') : (t.item.due?.originalExpression ?? noDate)}'
                '${t.isOverdue ? ' · VENCIDA' : ''}',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: t.isOverdue ? cs.error : null)),
            if (!compact)
              Row(children: [
                Expanded(child: Text('De: ${t.meetingTitle} (${d.day}/${d.month}/${d.year})', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.outline), overflow: TextOverflow.ellipsis)),
                TextButton(
                  onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: t.meetingId, initialTab: 4))),
                  child: const Text('Ver minuta'),
                ),
              ]),
            if (t.item.needsReview) Text('Revisar: ${t.item.reviewReason ?? ''}', style: TextStyle(fontSize: 12, color: cs.error)),
          ]),
        ),
      ),
    );
  }
}

Future<void> editTaskDialog(BuildContext context, BoardTask t) async {
  final app = AppScope.read(context);
  final people = app.s.repo.persons();
  var status = t.item.taskStatus;
  String? owner = t.ownerPersonId;
  final ownerChanged = <bool>[false];
  DateTime? due = t.dueDate;
  var dueChanged = false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: const Text('Tarea'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(t.item.text),
            const SizedBox(height: 12),
            SegmentedButton<TaskStatus>(
              segments: [for (final s in TaskStatus.values) ButtonSegment(value: s, label: Text(taskStatusLabels[s]!))],
              selected: {status},
              onSelectionChanged: (v) => setS(() => status = v.first),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: owner,
              decoration: const InputDecoration(labelText: 'Responsable'),
              items: [
                DropdownMenuItem(value: null, child: Text(owner == null ? t.item.ownerLabel : unassigned)),
                for (final p in people) DropdownMenuItem(value: p.id, child: Text(p.displayName)),
              ],
              onChanged: (v) => setS(() {
                owner = v;
                ownerChanged[0] = true;
              }),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: Text('Plazo: ${due == null ? noDate : fmtIsoDate(due!.toIso8601String())}${t.item.due != null && !dueChanged ? ' ("${t.item.due!.originalExpression}")' : ''}')),
              TextButton(
                onPressed: () async {
                  final picked = await showDatePicker(context: c, initialDate: due ?? DateTime.now(), firstDate: DateTime(2020), lastDate: DateTime(2100));
                  if (picked != null) {
                    setS(() {
                      due = picked;
                      dueChanged = true;
                    });
                  }
                },
                child: const Text('Elegir fecha'),
              ),
              if (due != null)
                IconButton(
                  tooltip: 'Quitar plazo',
                  icon: const Icon(Icons.clear),
                  onPressed: () => setS(() {
                    due = null;
                    dueChanged = true;
                  }),
                ),
            ]),
            const SizedBox(height: 8),
            Text('Los cambios se guardan como una nueva versión de la minuta de "${t.meetingTitle}".', style: Theme.of(c).textTheme.bodySmall),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Guardar'))],
      ),
    ),
  );
  if (ok != true) return;
  final person = owner == null ? null : people.where((p) => p.id == owner).firstOrNull;
  TaskBoard(app.s.repo).update(
    t,
    status: status,
    ownerKey: ownerChanged[0] && person != null ? 'person:${person.id}' : null,
    ownerLabel: person?.displayName,
    clearOwner: ownerChanged[0] && person == null,
    due: dueChanged && due != null ? DueDate(originalExpression: '(fijada en el tablero)', proposedIso: isoDate(due!), confirmed: true) : null,
    clearDue: dueChanged && due == null,
  );
  app.changed();
}

/// Tareas abiertas de reuniones anteriores con las mismas personas.
class PendingFromPreviousCard extends StatelessWidget {
  const PendingFromPreviousCard({super.key, required this.meetingId});
  final String meetingId;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final ids = app.s.repo.participants(meetingId).map((p) => p.id).toSet();
    final tasks = TaskBoard(app.s.repo).pendingFor(ids, excludeMeetingId: meetingId);
    if (tasks.isEmpty) return const SizedBox.shrink();
    return Card(
      color: Theme.of(context).colorScheme.tertiaryContainer.withValues(alpha: 0.5),
      child: ExpansionTile(
        leading: const Icon(Icons.assignment_late_outlined),
        title: Text('Pendientes de reuniones anteriores con estos participantes (${tasks.length})'),
        initiallyExpanded: tasks.length <= 5,
        children: [for (final t in tasks.take(20)) Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: TaskCard(task: t))],
      ),
    );
  }
}
