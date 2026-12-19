import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:permission_handler/permission_handler.dart';

import '../../app/processing.dart';
import '../../core/audio/segment_recorder.dart';
import '../../core/i18n/strings.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import 'notes_photos_tab.dart';
import 'tasks_screen.dart';

/// Pantalla de grabación: controles grandes, nivel de entrada, tiempo, espacio
/// libre, marcadores. El aviso de consentimiento es obligatorio antes de empezar.
class RecordingScreen extends StatefulWidget {
  const RecordingScreen({super.key, required this.meetingId});
  final String meetingId;
  @override
  State<RecordingScreen> createState() => _RecordingScreenState();
}

class _RecordingScreenState extends State<RecordingScreen> {
  bool _busy = false;
  final _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final app = AppScope.read(context);
      unawaited(app.recorder.loadDevices());
      unawaited(app.s.system.refresh().then((_) => mounted ? setState(() {}) : null));
    });
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final rec = app.recorder;
    final meeting = app.s.repo.meeting(widget.meetingId);
    final otherActive = rec.meetingId != null && rec.meetingId != widget.meetingId;
    final state = rec.meetingId == widget.meetingId ? rec.state : RecorderState.idle;
    final free = app.s.system.cachedFreeBytes;
    final cs = Theme.of(context).colorScheme;
    // 16 kHz mono PCM16 = 1,92 MB por minuto.
    final minutesLeft = free == null ? null : free ~/ (32000 * 60);
    return Scaffold(
      appBar: AppBar(title: Text('Grabar: ${meeting?.title ?? ''}')),
      body: ListView(padding: const EdgeInsets.all(20), children: [
        if (otherActive) const InfoNote('Hay otra reunión grabándose. Deténgala antes de iniciar una nueva.', warning: true),
        if (rec.lastError != null) InfoNote(rec.lastError!, icon: Icons.error_outline, warning: true),
        if (rec.interruption != null) InfoNote(rec.interruption!, icon: Icons.phone_paused, warning: true),
        if (state == RecorderState.idle && rec.devices.isNotEmpty)
          DropdownButtonFormField<String>(
            initialValue: rec.device?.id,
            decoration: const InputDecoration(labelText: 'Micrófono', border: OutlineInputBorder()),
            items: [
              const DropdownMenuItem(value: null, child: Text('Predeterminado del sistema')),
              for (final d in rec.devices) DropdownMenuItem(value: d.id, child: Text(d.label, overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (id) => setState(() => rec.device = id == null ? null : rec.devices.firstWhere((d) => d.id == id)),
          ),
        if (state == RecorderState.idle) ...[const SizedBox(height: 12), PendingFromPreviousCard(meetingId: widget.meetingId)],
        const SizedBox(height: 28),
        Center(
          child: Text(fmtDuration(state == RecorderState.idle ? 0 : rec.elapsedMs),
              style: Theme.of(context).textTheme.displayMedium?.copyWith(fontFeatures: const [FontFeature.tabularFigures()]), semanticsLabel: 'Tiempo grabado ${fmtDuration(rec.elapsedMs)}'),
        ),
        const SizedBox(height: 8),
        Center(
          child: Text(
            switch (state) {
              RecorderState.idle => 'Listo para grabar',
              RecorderState.recording => 'Grabando',
              RecorderState.paused => 'En pausa',
              RecorderState.stopped => 'Detenido',
            },
            style: TextStyle(color: state == RecorderState.recording ? Colors.red : cs.onSurfaceVariant, fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(height: 16),
        Semantics(
          label: 'Nivel de entrada',
          value: '${(rec.level * 100).round()} %',
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(value: state == RecorderState.recording ? rec.level : 0, minHeight: 14, color: rec.level > 0.9 ? Colors.red : Colors.green),
          ),
        ),
        if (state == RecorderState.recording && rec.level < 0.02 && rec.elapsedMs > 5000)
          const Padding(padding: EdgeInsets.only(top: 6), child: Text('No se detecta sonido. Revise el micrófono seleccionado.', textAlign: TextAlign.center)),
        const SizedBox(height: 8),
        Text('Espacio libre: ${fmtBytes(free)}${minutesLeft != null ? ' (≈ ${minutesLeft ~/ 60} h ${minutesLeft % 60} min de grabación)' : ''}', textAlign: TextAlign.center),
        const SizedBox(height: 28),
        Wrap(alignment: WrapAlignment.center, spacing: 16, runSpacing: 16, children: [
          if (state == RecorderState.idle)
            _bigButton(Icons.fiber_manual_record, 'Iniciar', Colors.red, otherActive || _busy ? null : () => _start(app)),
          if (state == RecorderState.recording) _bigButton(Icons.pause, 'Pausar', cs.primary, () => rec.pause()),
          if (state == RecorderState.paused) _bigButton(Icons.play_arrow, 'Reanudar', cs.primary, () => rec.resume()),
          if (state == RecorderState.recording || state == RecorderState.paused) ...[
            _bigButton(Icons.bookmark_add, 'Marcador', cs.tertiary, () => _marker(app)),
            _bigButton(Icons.stop, 'Detener', cs.error, _busy ? null : () => _stop(app)),
          ],
        ]),
        if (app.recorder.meetingId == widget.meetingId) ...[
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
              child: Row(children: [
                Expanded(
                  child: TextField(
                    controller: _note,
                    minLines: 1,
                    maxLines: 3,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => _saveNote(app),
                    decoration: const InputDecoration(border: InputBorder.none, hintText: 'Escribir una nota (queda anclada a este minuto)…'),
                  ),
                ),
                IconButton(tooltip: 'Guardar nota', icon: const Icon(Icons.send), onPressed: () => _saveNote(app)),
                PhotoAddButton(meetingId: widget.meetingId, atMs: () => _baseOffsetMs(app) + app.recorder.elapsedMs, compact: true),
              ]),
            ),
          ),
        ],
        const SizedBox(height: 24),
        if (Platform.isAndroid)
          const InfoNote('En Android la grabación continúa con la pantalla bloqueada o en segundo plano mediante un servicio con notificación permanente. '
              'Ante una llamada, la grabación se pausa automáticamente y lo grabado se conserva.'),
        const InfoNote('El audio se guarda en segmentos de 60 segundos. Si la aplicación se cierra inesperadamente, la grabación se recupera al volver a abrirla.'),
      ]),
    );
  }

  Widget _bigButton(IconData icon, String label, Color color, VoidCallback? onPressed) => Column(mainAxisSize: MainAxisSize.min, children: [
        SizedBox(
          width: 84,
          height: 84,
          child: FilledButton(
            onPressed: onPressed,
            style: FilledButton.styleFrom(backgroundColor: color, shape: const CircleBorder(), padding: EdgeInsets.zero),
            child: Icon(icon, size: 40, semanticLabel: label),
          ),
        ),
        const SizedBox(height: 6),
        Text(label),
      ]);

  Future<void> _start(AppState app) async {
    final ok = await confirm(context, tr('rec.consent.title'), tr('rec.consent.body'), ok: tr('rec.consent.ok'));
    if (!ok || !mounted) return;
    setState(() => _busy = true);
    try {
      if (Platform.isAndroid) {
        final mic = await Permission.microphone.request();
        if (!mic.isGranted) throw StateError('Sin permiso de micrófono no es posible grabar. Puede habilitarlo en Ajustes > Aplicaciones > Minutas > Permisos.');
        await Permission.notification.request(); // para la notificación de grabación; no es bloqueante
      }
      final snap = await app.s.system.refresh();
      if (snap.freeBytes != null && snap.freeBytes! < 100 * 1024 * 1024) throw StateError('Hay menos de 100 MB libres. Libere espacio antes de grabar.');
      final m = app.s.repo.meeting(widget.meetingId)!;
      await app.recorder.start(app.s.recordingDirFor(widget.meetingId), widget.meetingId);
      m.status = MeetingStatus.recording;
      app.s.repo.saveMeeting(m);
      app.changed();
    } catch (e) {
      if (mounted) showMessage(context, '$e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _marker(AppState app) async {
    final at = app.recorder.elapsedMs;
    final label = await promptText(context, 'Marcador en ${fmtDuration(at)}', label: 'Etiqueta (p. ej. "Decisión importante")');
    if (label == null) return;
    app.recorder.addMarker(label.trim().isEmpty ? 'Marcador' : label.trim(), '');
    if (mounted) showMessage(context, 'Marcador agregado en ${fmtDuration(at)}');
  }

  int _baseOffsetMs(AppState app) => app.s.repo
      .meetingAssets(widget.meetingId)
      .where((a) => a.kind == 'meeting_segment' || a.kind == 'meeting_import')
      .fold<int>(0, (a, x) => a + x.durationMs);

  void _saveNote(AppState app) {
    final t = _note.text.trim();
    if (t.isEmpty) return;
    final at = app.recorder.elapsedMs;
    app.recorder.addMarker('Nota', t);
    _note.clear();
    showMessage(context, 'Nota guardada en ${fmtDuration(at)}');
  }

  Future<void> _stop(AppState app) async {
    if (!await confirm(context, 'Detener grabación', '¿Finalizar la grabación? Podrá continuar grabando más tarde en la misma reunión.', ok: 'Detener')) return;
    setState(() => _busy = true);
    try {
      final manifest = await app.recorder.stop();
      if (manifest != null) {
        await app.s.ingestRecording(app.s.recordingDirFor(widget.meetingId), manifest);
      }
      final m = app.s.repo.meeting(widget.meetingId)!;
      m.status = MeetingStatus.recorded;
      app.s.repo.saveMeeting(m);
      app.changed();
      if (!mounted) return;
      final process = await confirm(context, 'Grabación guardada', 'El audio quedó guardado y cifrado en este dispositivo. ¿Procesarlo ahora (transcripción, hablantes y minuta)?', ok: 'Procesar');
      if (process && mounted) await startProcessing(context, app, widget.meetingId);
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) showMessage(context, 'Error al detener: $e', error: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

/// Verifica requisitos y encola el procesamiento local.
Future<void> startProcessing(BuildContext context, AppState app, String meetingId) async {
  final problems = await preflight(app.s);
  if (!context.mounted) return;
  if (problems.isNotEmpty) {
    await showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('No se puede procesar todavía'),
        content: Text(problems.join('\n\n')),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Entendido'))],
      ),
    );
    return;
  }
  final active = app.s.jobs.list(meetingId: meetingId).any((j) => j.kind == 'process_meeting' && (j.state == JobState.pending || j.state == JobState.running));
  if (active) {
    showMessage(context, 'Ya hay un procesamiento en curso para esta reunión.');
    return;
  }
  app.s.jobs.enqueue('process_meeting', meetingId: meetingId);
  app.changed();
  showMessage(context, 'Procesamiento encolado. Puede seguir usando la aplicación.');
}
