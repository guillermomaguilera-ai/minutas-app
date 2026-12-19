import 'package:material_ui/material_ui.dart';

import '../core/i18n/strings.dart';
import '../core/model/entities.dart';
import 'app_state.dart';
import 'screens/ask_screen.dart';
import 'screens/meeting_screen.dart';
import 'screens/meetings_screen.dart';
import 'screens/people_screen.dart';
import 'screens/recording_screen.dart';
import 'screens/settings_screen.dart';
import 'screens/tasks_screen.dart';
import 'screens/templates_screen.dart';

/// Navegación principal: riel lateral en pantallas anchas (Windows, tabletas) y
/// barra inferior en teléfonos.
class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _index = 0;

  // Reuniones, Preguntar, Tareas, Personas, Plantillas (sólo en pantallas anchas; en teléfonos está en Configuración), Configuración.
  static const _pages = <Widget>[MeetingsScreen(), AskScreen(), TasksScreen(), PeopleScreen(), TemplatesScreen(), SettingsScreen()];

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 760;
    final all = [
      (Icons.event_note_outlined, Icons.event_note, tr('nav.meetings')),
      (Icons.question_answer_outlined, Icons.question_answer, 'Preguntar'),
      (Icons.task_alt_outlined, Icons.task_alt, 'Tareas'),
      (Icons.people_outline, Icons.people, tr('nav.people')),
      (Icons.description_outlined, Icons.description, tr('nav.templates')),
      (Icons.settings_outlined, Icons.settings, tr('nav.settings')),
    ];
    // En teléfonos la barra inferior muestra 5 destinos; Plantillas se abre desde Configuración.
    final visible = wide ? [0, 1, 2, 3, 4, 5] : [0, 1, 2, 3, 5];
    final destinations = [for (final i in visible) all[i]];
    if (!visible.contains(_index)) _index = 5;
    final selected = visible.indexOf(_index);
    final body = Column(children: [
      const _Banners(),
      Expanded(child: IndexedStack(index: _index, children: _pages)),
    ]);
    if (wide) {
      return Scaffold(
        body: SafeArea(
          child: Row(children: [
            NavigationRail(
              selectedIndex: selected,
              onDestinationSelected: (i) => setState(() => _index = visible[i]),
              labelType: NavigationRailLabelType.all,
              leading: Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Icon(Icons.record_voice_over, color: Theme.of(context).colorScheme.primary, size: 32, semanticLabel: tr('app.title'))),
              destinations: [for (final d in destinations) NavigationRailDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: Text(d.$3))],
            ),
            const VerticalDivider(width: 1),
            Expanded(child: body),
          ]),
        ),
        floatingActionButton: _recordingFab(app),
      );
    }
    return Scaffold(
      body: SafeArea(child: body),
      floatingActionButton: _recordingFab(app),
      bottomNavigationBar: NavigationBar(
        selectedIndex: selected,
        onDestinationSelected: (i) => setState(() => _index = visible[i]),
        destinations: [for (final d in destinations) NavigationDestination(icon: Icon(d.$1), selectedIcon: Icon(d.$2), label: d.$3)],
      ),
    );
  }

  Widget? _recordingFab(AppState app) {
    final mid = app.recorder.meetingId;
    if (mid == null) return null;
    return FloatingActionButton.extended(
      backgroundColor: Theme.of(context).colorScheme.errorContainer,
      onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RecordingScreen(meetingId: mid))),
      icon: const Icon(Icons.fiber_manual_record, color: Colors.red),
      label: Text('Grabación en curso · ${fmtDuration(app.recorder.elapsedMs)}'),
    );
  }
}

/// Avisos persistentes: recuperaciones, trabajos interrumpidos, cifrado no disponible.
class _Banners extends StatelessWidget {
  const _Banners();
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.s;
    final items = <Widget>[];
    if (s.encryptionWarning != null) {
      items.add(_banner(context, Icons.lock_open, s.encryptionWarning!, null, null, error: true));
    }
    for (final n in [...s.recoveryNotices]) {
      final mid = n.meetingId;
      items.add(_banner(context, Icons.restore, mid == null ? '${n.title}. ${n.message}' : 'Se recuperó la grabación de "${n.title}". ${n.message}', mid == null ? null : 'Abrir', mid == null ? null : () {
        s.recoveryNotices.remove(n);
        app.changed();
        Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: mid)));
      }, onClose: () {
        s.recoveryNotices.remove(n);
        app.changed();
      }));
    }
    for (final j in [...s.interruptedJobs]) {
      final cur = s.jobs.get(j.id);
      if (cur == null || cur.state == JobState.completed || cur.state == JobState.running) continue;
      final title = j.meetingId != null ? s.repo.meeting(j.meetingId!)?.title ?? '' : '';
      items.add(_banner(
          context,
          Icons.warning_amber,
          'Un procesamiento de "$title" se interrumpió al cerrarse la aplicación (${jobStateLabels[cur.state]}). ${cur.state == JobState.interrupted ? 'Se reanudará automáticamente.' : ''}',
          'Ver',
          j.meetingId == null ? null : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: j.meetingId!))), onClose: () {
        s.interruptedJobs.remove(j);
        app.changed();
      }));
    }
    if (items.isEmpty) return const SizedBox.shrink();
    return Column(children: items);
  }

  Widget _banner(BuildContext context, IconData icon, String text, String? action, VoidCallback? onAction, {VoidCallback? onClose, bool error = false}) {
    final cs = Theme.of(context).colorScheme;
    return Material(
      color: error ? cs.errorContainer : cs.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        child: Row(children: [
          Icon(icon, size: 20),
          const SizedBox(width: 8),
          Expanded(child: Text(text, maxLines: 3, overflow: TextOverflow.ellipsis)),
          if (action != null && onAction != null) TextButton(onPressed: onAction, child: Text(action)),
          if (onClose != null) IconButton(onPressed: onClose, icon: const Icon(Icons.close, size: 18), tooltip: 'Descartar aviso'),
        ]),
      ),
    );
  }
}
