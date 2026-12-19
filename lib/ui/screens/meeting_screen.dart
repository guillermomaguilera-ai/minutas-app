import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/processing.dart';
import '../../core/audio/wav.dart';
import '../../core/model/entities.dart';
import '../../core/transfer/data_package.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/meeting_audio.dart';
import 'export_tab.dart';
import 'meetings_screen.dart';
import 'minute_tab.dart';
import 'notes_photos_tab.dart';
import 'tasks_screen.dart';
import 'recording_screen.dart';
import 'speakers_tab.dart';
import 'transcript_tab.dart';
import 'visual_tab.dart';

class MeetingScreen extends StatefulWidget {
  const MeetingScreen({super.key, required this.meetingId, this.initialTab = 0, this.playAtMs});
  final String meetingId;

  /// Pestaña inicial (0 Resumen, 1 Transcripción, ...).
  final int initialTab;

  /// Si se indica, reproduce el audio desde ese momento al abrir (citas de búsqueda).
  final int? playAtMs;
  @override
  State<MeetingScreen> createState() => _MeetingScreenState();
}

class _MeetingScreenState extends State<MeetingScreen> {
  MeetingAudio? _audio;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_audio == null) {
      _audio = MeetingAudio(AppScope.read(context).s, widget.meetingId);
      final at = widget.playAtMs;
      if (at != null && _audio!.hasAudio) {
        WidgetsBinding.instance.addPostFrameCallback((_) => _audio?.playFrom((at - 1500).clamp(0, 1 << 31), untilMs: at + 20000));
      }
    }
  }

  @override
  void dispose() {
    _audio?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final m = app.s.repo.meeting(widget.meetingId);
    if (m == null) return Scaffold(appBar: AppBar(), body: const EmptyState(icon: Icons.delete_outline, text: 'La reunión ya no existe.'));
    final audio = _audio!;
    return DefaultTabController(
      length: 7,
      initialIndex: widget.initialTab,
      child: Scaffold(
        appBar: AppBar(
          title: Row(children: [Flexible(child: Text(m.title, overflow: TextOverflow.ellipsis)), if (m.isDemo) ...[const SizedBox(width: 8), const DemoBadge()]]),
          actions: [
            IconButton(
              tooltip: 'Grabar',
              icon: const Icon(Icons.mic),
              onPressed: m.isDemo ? null : () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => RecordingScreen(meetingId: m.id))),
            ),
            IconButton(tooltip: 'Procesar audio', icon: const Icon(Icons.auto_awesome), onPressed: audio.hasAudio ? () => startProcessing(context, app, m.id) : null),
            PopupMenuButton<String>(
              onSelected: (v) => _menu(v, app, m),
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit), title: Text('Editar datos'))),
                if (!m.isDemo) const PopupMenuItem(value: 'import', child: ListTile(leading: Icon(Icons.audio_file), title: Text('Importar audio WAV'))),
                const PopupMenuItem(value: 'package', child: ListTile(leading: Icon(Icons.lock), title: Text('Exportar paquete protegido'))),
                const PopupMenuItem(value: 'delete', child: ListTile(leading: Icon(Icons.delete_outline), title: Text('Eliminar reunión'))),
              ],
            ),
          ],
          bottom: const TabBar(isScrollable: true, tabAlignment: TabAlignment.start, tabs: [
            Tab(text: 'Resumen'),
            Tab(text: 'Transcripción'),
            Tab(text: 'Hablantes'),
            Tab(text: 'Notas y fotos'),
            Tab(text: 'Minuta'),
            Tab(text: 'Visualizaciones'),
            Tab(text: 'Exportar'),
          ]),
        ),
        body: Column(children: [
          Expanded(
            child: TabBarView(children: [
              _Overview(meeting: m, audio: audio),
              TranscriptTab(meetingId: m.id, audio: audio),
              SpeakersTab(meetingId: m.id, audio: audio),
              NotesPhotosTab(meetingId: m.id, audio: audio),
              MinuteTab(meetingId: m.id, audio: audio),
              VisualTab(meetingId: m.id, audio: audio),
              ExportTab(meetingId: m.id),
            ]),
          ),
          AudioBar(audio: audio),
        ]),
      ),
    );
  }

  Future<void> _menu(String v, AppState app, Meeting m) async {
    switch (v) {
      case 'edit':
        await Navigator.push(context, MaterialPageRoute<String>(builder: (_) => MeetingFormScreen(meeting: m)));
      case 'import':
        final files = await FilePicker.pickFiles(dialogTitle: 'Audio WAV (PCM 16 bits)', type: FileType.custom, allowedExtensions: ['wav']);
        if (files.isEmpty || !mounted) return;
        await runWithProgress(context, 'Importando y cifrando audio…', () async {
          final f = files.single;
          File src;
          if (f.path != null) {
            src = File(f.path!);
          } else {
            src = File('${app.s.tempDir.path}/import_${DateTime.now().millisecondsSinceEpoch}.wav')..writeAsBytesSync(await f.readAsBytes());
          }
          try {
            await importAudioFile(app.s, m.id, src);
          } on UnsupportedAudioFormat {
            rethrow;
          } finally {
            if (f.path == null && src.existsSync()) src.deleteSync();
          }
        });
        app.changed();
      case 'package':
        await exportPackageDialog(context, app, meetingIds: [m.id]);
      case 'delete':
        if (await confirm(context, 'Eliminar reunión', 'Se eliminarán el audio, la transcripción, las minutas y las correcciones de "${m.title}". Esta acción no se puede deshacer.', ok: 'Eliminar', destructive: true)) {
          app.s.deleteMeeting(m.id);
          app.changed();
          if (mounted) Navigator.pop(context);
        }
    }
  }
}

/// Diálogo de exportación de paquete protegido (reuniones o copia completa).
Future<void> exportPackageDialog(BuildContext context, AppState app, {List<String> meetingIds = const [], bool fullBackup = false}) async {
  var includeVoices = fullBackup;
  final pass = TextEditingController(), pass2 = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(fullBackup ? 'Copia de seguridad completa' : 'Exportar paquete protegido'),
        content: SizedBox(
          width: 480,
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('El paquete se cifra con la contraseña indicada (AES-256-GCM). Sin ella no puede abrirse: guárdela en un lugar seguro.'),
            const SizedBox(height: 12),
            TextField(controller: pass, obscureText: true, decoration: const InputDecoration(labelText: 'Contraseña (mín. 8 caracteres)', border: OutlineInputBorder())),
            const SizedBox(height: 8),
            TextField(controller: pass2, obscureText: true, decoration: const InputDecoration(labelText: 'Repetir contraseña', border: OutlineInputBorder())),
            if (!fullBackup)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: includeVoices,
                onChanged: (v) => setS(() => includeVoices = v ?? false),
                title: const Text('Incluir perfiles de voz de los participantes'),
                subtitle: const Text('Son datos biométricos: inclúyalos sólo si el otro dispositivo debe reconocer a esas personas.'),
              ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Exportar')),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted) return;
  if (pass.text != pass2.text) {
    showMessage(context, 'Las contraseñas no coinciden.', error: true);
    return;
  }
  final name = fullBackup ? 'copia_minutas_${DateTime.now().toIso8601String().substring(0, 10)}.minuta' : 'reunion_${DateTime.now().millisecondsSinceEpoch}.minuta';
  final tmp = File('${app.s.tempDir.path}/$name');
  final done = await runWithProgress(context, 'Cifrando paquete…', () async {
    await app.s.packager.export(tmp, pass.text, scope: fullBackup ? PackageScope.fullBackup : PackageScope.meetings, meetingIds: meetingIds, includeVoiceProfiles: includeVoices);
    final problems = await app.s.packager.verify(tmp, pass.text);
    if (problems.isNotEmpty) throw StateError('La verificación del paquete falló:\n${problems.join('\n')}');
    return true;
  });
  if (done != true || !context.mounted) return;
  try {
    final uri = await FilePicker.saveFile(fileName: name, bytes: tmp.readAsBytesSync(), mimeType: 'application/octet-stream');
    if (uri != null && context.mounted) {
      if (fullBackup) app.s.repo.setSetting('backup.last', DateTime.now().toIso8601String());
      showMessage(context, 'Paquete guardado y verificado.');
    }
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
}

class _Overview extends StatelessWidget {
  const _Overview({required this.meeting, required this.audio});
  final Meeting meeting;
  final MeetingAudio audio;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.s;
    final m = meeting;
    final assets = s.repo.meetingAssets(m.id).where((a) => a.kind == 'meeting_segment' || a.kind == 'meeting_import').toList();
    final totalMs = assets.fold<int>(0, (a, x) => a + x.durationMs);
    final participants = s.repo.participants(m.id);
    final jobs = s.jobs.list(meetingId: m.id);
    final markers = s.repo.markers(m.id);
    final minute = s.repo.latestMinute(m.id);
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (m.isDemo) const InfoNote('Esta reunión contiene DATOS DE DEMOSTRACIÓN generados para mostrar las funciones. No proviene de una grabación real.', icon: Icons.science),
      Wrap(spacing: 8, runSpacing: 8, children: [
        Chip(avatar: const Icon(Icons.event, size: 18), label: Text(fmtDate(m.scheduledAt))),
        if (m.location.isNotEmpty) Chip(avatar: const Icon(Icons.place, size: 18), label: Text(m.location)),
        Chip(avatar: const Icon(Icons.flag, size: 18), label: Text(meetingStatusLabels[m.status]!)),
        Chip(avatar: const Icon(Icons.graphic_eq, size: 18), label: Text(assets.isEmpty ? 'Sin audio' : 'Audio: ${fmtDuration(totalMs)} (${assets.length} archivo${assets.length == 1 ? '' : 's'}, cifrado)')),
        if (minute != null) Chip(avatar: Icon(minute.isApproved ? Icons.verified : Icons.edit_note, size: 18), label: Text('Minuta v${minute.number}${minute.isApproved ? ' aprobada' : ' borrador'}')),
      ]),
      if (m.objective.isNotEmpty) ...[const SectionTitle('Objetivo'), Text(m.objective)],
      if (m.agenda.isNotEmpty) ...[const SectionTitle('Orden del día'), for (final l in m.agenda.split('\n').where((l) => l.trim().isNotEmpty)) Text('• ${l.trim()}')],
      const SectionTitle('Participantes previstos'),
      Text(participants.isEmpty ? 'No se indicaron participantes.' : participants.map((p) => p.displayName).join(', ')),
      const SizedBox(height: 8),
      PendingFromPreviousCard(meetingId: m.id),
      if (m.manualContext.isNotEmpty) ...[const SectionTitle('Contexto manual (no forma parte de lo dicho)'), Text(m.manualContext, style: const TextStyle(fontStyle: FontStyle.italic))],
      SectionTitle('Procesamiento', trailing: audio.hasAudio ? FilledButton.tonalIcon(onPressed: () => startProcessing(context, app, m.id), icon: const Icon(Icons.auto_awesome), label: const Text('Procesar')) : null),
      if (!audio.hasAudio && !m.isDemo) const InfoNote('Grabe la reunión (botón de micrófono) o importe un archivo WAV desde el menú para poder procesarla.'),
      if (jobs.isEmpty) const Text('Sin trabajos de procesamiento.'),
      for (final j in jobs.take(8)) _JobTile(job: j),
      if (markers.isNotEmpty) ...[
        const SectionTitle('Marcadores'),
        for (final mk in markers)
          ListTile(
            dense: true,
            leading: const Icon(Icons.bookmark),
            title: Text(mk.label),
            subtitle: mk.note.isEmpty ? null : Text(mk.note),
            trailing: Text(fmtDuration(mk.atMs)),
            onTap: () => audio.playFrom(mk.atMs),
          ),
      ],
    ]);
  }
}

class _JobTile extends StatelessWidget {
  const _JobTile({required this.job});
  final ProcessingJob job;
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final j = job;
    final name = j.kind == 'process_meeting' ? 'Transcripción e identificación de hablantes' : j.kind == 'generate_minutes' ? 'Generación de minuta' : j.kind;
    final active = j.state == JobState.running || j.state == JobState.pending;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w600))),
            Text(jobStateLabels[j.state]!),
          ]),
          const SizedBox(height: 6),
          if (j.state == JobState.running) ...[
            LinearProgressIndicator(value: j.progress),
            const SizedBox(height: 4),
            Text('${j.stage}${j.progress != null ? ' · ${(j.progress! * 100).toStringAsFixed(0)} %' : ''}', style: Theme.of(context).textTheme.bodySmall),
          ],
          if (j.error != null && j.state != JobState.completed) Text(j.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          Text('Intentos: ${j.attempts}/${j.maxAttempts} · ${fmtDate(j.updatedAt)}', style: Theme.of(context).textTheme.bodySmall),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            if (active)
              TextButton.icon(
                  onPressed: j.cancelRequested
                      ? null
                      : () {
                          app.s.jobs.cancel(j.id);
                          app.changed();
                        },
                  icon: const Icon(Icons.cancel),
                  label: Text(j.cancelRequested ? 'Cancelando…' : 'Cancelar')),
            if (j.state == JobState.failed || j.state == JobState.interrupted || j.state == JobState.cancelled)
              TextButton.icon(
                  onPressed: () {
                    app.s.jobs.retry(j.id);
                    app.changed();
                  },
                  icon: const Icon(Icons.refresh),
                  label: const Text('Reintentar')),
          ]),
        ]),
      ),
    );
  }
}
