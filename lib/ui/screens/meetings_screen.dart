import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/i18n/strings.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import 'meeting_screen.dart';

class MeetingsScreen extends StatefulWidget {
  const MeetingsScreen({super.key});
  @override
  State<MeetingsScreen> createState() => _MeetingsScreenState();
}

class _MeetingsScreenState extends State<MeetingsScreen> {
  final _search = TextEditingController();

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final meetings = app.s.repo.meetings(search: _search.text.trim());
    return Scaffold(
      appBar: AppBar(title: Text(tr('nav.meetings'))),
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'new_meeting',
        onPressed: () async {
          final id = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const MeetingFormScreen()));
          if (id != null && context.mounted) Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: id)));
        },
        icon: const Icon(Icons.add),
        label: Text(tr('meeting.new')),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: tr('meeting.search'), border: const OutlineInputBorder(), isDense: true),
          ),
        ),
        Expanded(
          child: meetings.isEmpty
              ? EmptyState(icon: Icons.event_note, text: _search.text.isEmpty ? tr('meeting.empty') : 'Sin resultados para "${_search.text}".')
              : ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: meetings.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final m = meetings[i];
                    final jobs = app.s.jobs.list(meetingId: m.id).where((j) => j.state == JobState.running || j.state == JobState.pending).toList();
                    return ListTile(
                      leading: CircleAvatar(child: Icon(_statusIcon(m.status))),
                      title: Row(children: [Flexible(child: Text(m.title, overflow: TextOverflow.ellipsis)), if (m.isDemo) ...[const SizedBox(width: 8), const DemoBadge()]]),
                      subtitle: Text([fmtDate(m.scheduledAt), if (m.location.isNotEmpty) m.location, meetingStatusLabels[m.status]!, if (jobs.isNotEmpty) '${jobs.first.stage} ${jobs.first.progress != null ? '${(jobs.first.progress! * 100).round()} %' : ''}'].join(' · ')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: m.id))),
                    );
                  },
                ),
        ),
      ]),
    );
  }

  IconData _statusIcon(MeetingStatus s) => switch (s) {
        MeetingStatus.draft => Icons.edit_calendar,
        MeetingStatus.recording => Icons.fiber_manual_record,
        MeetingStatus.recorded => Icons.graphic_eq,
        MeetingStatus.processing => Icons.hourglass_top,
        MeetingStatus.processed => Icons.article,
        MeetingStatus.approved => Icons.verified,
      };
}

/// Alta y edición de reuniones: datos básicos, participantes previstos y contexto manual.
class MeetingFormScreen extends StatefulWidget {
  const MeetingFormScreen({super.key, this.meeting});
  final Meeting? meeting;
  @override
  State<MeetingFormScreen> createState() => _MeetingFormScreenState();
}

class _MeetingFormScreenState extends State<MeetingFormScreen> {
  final _form = GlobalKey<FormState>();
  late final _title = TextEditingController(text: widget.meeting?.title ?? '');
  late final _location = TextEditingController(text: widget.meeting?.location ?? '');
  late final _objective = TextEditingController(text: widget.meeting?.objective ?? '');
  late final _agenda = TextEditingController(text: widget.meeting?.agenda ?? '');
  late final _context = TextEditingController(text: widget.meeting?.manualContext ?? '');
  late DateTime _when = widget.meeting != null ? DateTime.fromMillisecondsSinceEpoch(widget.meeting!.scheduledAt) : DateTime.now();
  Set<String> _participants = {};
  bool _loaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded && widget.meeting != null) {
      _participants = AppScope.read(context).s.repo.participants(widget.meeting!.id).map((p) => p.id).toSet();
    }
    _loaded = true;
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final persons = app.s.repo.persons();
    return Scaffold(
      appBar: AppBar(title: Text(widget.meeting == null ? tr('meeting.new') : 'Editar reunión'), actions: [
        Padding(padding: const EdgeInsets.only(right: 8), child: FilledButton.icon(onPressed: _save, icon: const Icon(Icons.save), label: Text(tr('common.save')))),
      ]),
      body: Form(
        key: _form,
        child: ListView(padding: const EdgeInsets.all(16), children: [
          TextFormField(controller: _title, decoration: const InputDecoration(labelText: 'Título *', border: OutlineInputBorder()), validator: (v) => (v ?? '').trim().isEmpty ? 'Ingrese un título' : null),
          const SizedBox(height: 12),
          Row(children: [
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.calendar_today),
                label: Text('Fecha: ${_when.day}/${_when.month}/${_when.year}'),
                onPressed: () async {
                  final d = await showDatePicker(context: context, initialDate: _when, firstDate: DateTime(2000), lastDate: DateTime(2100));
                  if (d != null) setState(() => _when = DateTime(d.year, d.month, d.day, _when.hour, _when.minute));
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                icon: const Icon(Icons.schedule),
                label: Text('Hora: ${_when.hour.toString().padLeft(2, '0')}:${_when.minute.toString().padLeft(2, '0')}'),
                onPressed: () async {
                  final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_when));
                  if (t != null) setState(() => _when = DateTime(_when.year, _when.month, _when.day, t.hour, t.minute));
                },
              ),
            ),
          ]),
          const SizedBox(height: 12),
          TextFormField(controller: _location, decoration: const InputDecoration(labelText: 'Lugar', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextFormField(controller: _objective, maxLines: 2, decoration: const InputDecoration(labelText: 'Objetivo', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextFormField(controller: _agenda, maxLines: 5, decoration: const InputDecoration(labelText: 'Orden del día (un tema por línea)', helperText: 'Si se completa, la minuta organiza los temas según este orden.', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextFormField(
              controller: _context,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'Contexto manual (opcional)', helperText: 'Se muestra separado de lo dicho en la reunión; nunca se mezcla con la transcripción.', border: OutlineInputBorder())),
          SectionTitle('Participantes previstos (${_participants.length})'),
          if (persons.isEmpty) const InfoNote('No hay personas registradas. Puede agregarlas en "Personas"; las no registradas aparecerán como participantes desconocidos.'),
          Wrap(spacing: 8, runSpacing: 4, children: [
            for (final p in persons)
              FilterChip(
                label: Text(p.displayName),
                selected: _participants.contains(p.id),
                onSelected: (v) => setState(() => v ? _participants.add(p.id) : _participants.remove(p.id)),
              ),
          ]),
        ]),
      ),
    );
  }

  void _save() {
    if (!_form.currentState!.validate()) return;
    final app = AppScope.read(context);
    final m = widget.meeting ?? Meeting(id: const Uuid().v4(), title: '', scheduledAt: 0);
    m
      ..title = _title.text.trim()
      ..scheduledAt = _when.millisecondsSinceEpoch
      ..location = _location.text.trim()
      ..objective = _objective.text.trim()
      ..agenda = _agenda.text.trim()
      ..manualContext = _context.text.trim()
      ..updatedAt = nowMs();
    app.s.repo.saveMeeting(m);
    app.s.repo.setParticipants(m.id, _participants.toList());
    app.changed();
    Navigator.pop(context, m.id);
  }
}
