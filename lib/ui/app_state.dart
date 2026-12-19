import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../app/services.dart';
import '../core/model/entities.dart';
import '../platform/recorder_service.dart';

/// Estado observable compartido: servicios, grabador y notificación de cambios de datos.
class AppState extends ChangeNotifier {
  AppState(this.s) : recorder = RecorderService(freeBytes: () => s.system.cachedFreeBytes) {
    _jobSub = s.jobs.updates.listen((_) => notifyListeners());
    recorder.addListener(notifyListeners);
  }
  final AppServices s;
  final RecorderService recorder;
  late final StreamSubscription<ProcessingJob> _jobSub;

  /// Llamar tras modificar datos para refrescar vistas.
  void changed() => notifyListeners();

  @override
  void dispose() {
    _jobSub.cancel();
    recorder.removeListener(notifyListeners);
    super.dispose();
  }
}

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);
  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

void showMessage(BuildContext context, String msg, {bool error = false}) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: error ? Theme.of(context).colorScheme.error : null, duration: Duration(seconds: error ? 8 : 4)));
}

Future<bool> confirm(BuildContext context, String title, String body, {String ok = 'Aceptar', bool destructive = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Text(body)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')),
        FilledButton(style: destructive ? FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error) : null, onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

Future<String?> promptText(BuildContext context, String title, {String initial = '', String label = '', int maxLines = 1, bool obscure = false}) async {
  final ctrl = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 520,
        child: TextField(controller: ctrl, autofocus: true, maxLines: obscure ? 1 : maxLines, obscureText: obscure, decoration: InputDecoration(labelText: label, border: const OutlineInputBorder())),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancelar')),
        FilledButton(onPressed: () => Navigator.pop(c, ctrl.text), child: const Text('Aceptar')),
      ],
    ),
  );
}

String fmtDate(int ms) {
  final d = DateTime.fromMillisecondsSinceEpoch(ms);
  return '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String fmtDuration(int ms) {
  final s = ms ~/ 1000;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}' : '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
}

String fmtBytes(int? b) {
  if (b == null) return 'desconocido';
  if (b > 1 << 30) return '${(b / (1 << 30)).toStringAsFixed(1)} GB';
  return '${(b / (1 << 20)).toStringAsFixed(0)} MB';
}

const meetingStatusLabels = {
  MeetingStatus.draft: 'Sin audio',
  MeetingStatus.recording: 'Grabando',
  MeetingStatus.recorded: 'Audio listo',
  MeetingStatus.processing: 'Procesando',
  MeetingStatus.processed: 'Procesada',
  MeetingStatus.approved: 'Minuta aprobada',
};

const jobStateLabels = {
  JobState.pending: 'Pendiente',
  JobState.running: 'Ejecutándose',
  JobState.interrupted: 'Interrumpido',
  JobState.completed: 'Completado',
  JobState.failed: 'Fallido',
  JobState.cancelled: 'Cancelado',
};

const segmentFlagLabels = {
  'overlap': 'Voces superpuestas',
  'low_confidence': 'Poco fiable',
  'far_voice': 'Voz lejana',
  'uncertain_speaker': 'Hablante incierto',
  'truncated': 'Posiblemente incompleto',
  'possible_duplicate': 'Posible duplicado',
  'auto_identified': 'Identificación automática sin revisar',
};
