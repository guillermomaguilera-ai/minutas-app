// Reunión de DEMOSTRACIÓN. Todo lo creado aquí queda marcado con isDemo = true y
// se muestra con la etiqueta "DATOS DE DEMOSTRACIÓN". No hay audio: sirve para
// explorar transcripción, minuta, visualizaciones y exportación sin modelos.

import 'package:uuid/uuid.dart';

import '../core/minutes/minute_document.dart';
import '../core/model/entities.dart';
import 'processing.dart';
import 'services.dart';

const _uuid = Uuid();

const _script = <(int, String)>[
  (0, 'Buenos días a todos. El objetivo de hoy es definir el plan de instalación de los sitios del norte y revisar el presupuesto.'),
  (1, 'Propongo que empecemos por los tres sitios de Salta, porque ya tenemos los permisos municipales.'),
  (2, 'No estoy de acuerdo con empezar por Salta, el proveedor de torres todavía no confirmó la entrega.'),
  (0, '¿Tenemos alguna fecha estimada del proveedor?'),
  (2, 'Dijeron que quizás a fin de mes, pero no hay nada firmado.'),
  (1, 'Entonces sugiero empezar por Jujuy, donde los materiales ya están en depósito.'),
  (0, 'Bien, decidimos comenzar la instalación por los sitios de Jujuy.'),
  (1, 'Yo me encargo de coordinar las cuadrillas para Jujuy antes del viernes.'),
  (2, 'Hay un riesgo con el clima en esa zona durante marzo, puede demorar las obras civiles.'),
  (0, 'Pasemos al presupuesto. El costo de energía solar subió un doce por ciento respecto de lo previsto.'),
  (2, 'Creo que deberíamos renegociar con el proveedor de paneles antes de aprobar el presupuesto.'),
  (0, 'De acuerdo, queda aprobado renegociar con el proveedor de paneles antes de cerrar el presupuesto.'),
  (2, 'Me comprometo a enviar la propuesta de renegociación la semana próxima.'),
  (1, '¿Quién va a actualizar la planilla de costos con los nuevos valores?'),
  (0, 'Queda pendiente definir quién actualiza la planilla de costos.'),
];

/// Crea la reunión de demostración y devuelve su id.
String createDemoMeeting(AppServices s) {
  final m = Meeting(
    id: _uuid.v4(),
    title: 'Planificación de instalaciones (demostración)',
    scheduledAt: DateTime.now().millisecondsSinceEpoch,
    location: 'Sala de reuniones (ficticia)',
    objective: 'Definir el plan de instalación de sitios y revisar el presupuesto.',
    agenda: 'Plan de instalación\nPresupuesto',
    isDemo: true,
    status: MeetingStatus.processed,
  );
  s.repo.saveMeeting(m);
  final names = ['Coordinadora (demo)', 'Ingeniero de campo (demo)', 'Compras (demo)'];
  final clusters = [
    for (var i = 0; i < names.length; i++) SpeakerCluster(id: _uuid.v4(), meetingId: m.id, label: names[i], assignment: 'unknown'),
  ];
  var t = 0;
  final segments = <TranscriptSegment>[];
  for (final (who, text) in _script) {
    final dur = 1500 + text.length * 55;
    segments.add(TranscriptSegment(id: _uuid.v4(), meetingId: m.id, transcriptVersion: 0, startMs: t, endMs: t + dur, clusterId: clusters[who].id, text: text, originalText: text, origin: ContentOrigin.demo));
    t += dur + 400;
  }
  s.repo.saveTranscript(m.id, clusters, segments, source: 'demo', modelInfo: {'demo': true});
  final doc = buildMinute(s, m.id, MinuteConfig());
  s.repo.saveMinuteVersion(m.id, doc, reason: 'Generada a partir de la transcripción de demostración');
  return m.id;
}
