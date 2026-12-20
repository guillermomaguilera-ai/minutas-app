// DEMOSTRACIÓN COMPLETA. Todo es ficticio y queda marcado como demostración:
// - 3 personas inventadas ("(demo)") con autorización de demostración y perfil de voz
//   calculado en este equipo a partir de muestras de VOZ SINTÉTICA (generada por computadora);
// - 3 reuniones encadenadas de un proyecto inventado, con audio sintético de 4 voces
//   (una sin perfil, para mostrar al "desconocido"), notas propias y fotos de pizarra dibujadas;
// - las reuniones se procesan con el pipeline REAL (diarización, identificación, Whisper y
//   minuta, con la IA local si está instalada). Los resultados no son inventados: son lo que
//   los modelos producen sobre ese audio sintético.

import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:uuid/uuid.dart';

import '../core/audio/wav.dart';
import '../core/model/entities.dart';
import '../engines/model_catalog.dart';
import 'processing.dart';
import 'services.dart';

const _uuid = Uuid();

const demoConsentStatement = 'DATOS DE DEMOSTRACIÓN: persona ficticia. La voz es sintética (generada por computadora); '
    'esta autorización simulada existe sólo para mostrar el registro de perfiles de voz.';

class _DemoPerson {
  const _DemoPerson(this.key, this.name, this.role);
  final String key, name, role;
}

const _people = [
  _DemoPerson('ana', 'Ana Ruiz (demo)', 'Gerencia comercial'),
  _DemoPerson('carlos', 'Carlos Méndez (demo)', 'Ingeniería'),
  _DemoPerson('lucia', 'Lucía Torres (demo)', 'Finanzas'),
];

class _DemoMeeting {
  const _DemoMeeting(this.asset, this.title, this.daysAgo, this.objective, this.agenda, this.notes, this.photos);
  final String asset, title, objective, agenda;
  final int daysAgo;
  final List<(int, String)> notes; // (ms, texto)
  final List<(int, String, List<String>)> photos; // (ms, epígrafe, líneas de la pizarra)
}

const _meetings = [
  _DemoMeeting(
    'reunion1',
    'DEMO · Parque solar Cafayate: lanzamiento',
    14,
    'Definir cronograma y presupuesto inicial del parque solar (proyecto ficticio).',
    'Cronograma\nPresupuesto\nLogística',
    [(22000, 'ojo: demora en el puerto puede correr la obra'), (40000, 'pedir cotizaciones a dos proveedores')],
    [(15000, 'Pizarra: cronograma preliminar (demo)', ['CRONOGRAMA (DEMO)', 'Feb: obras civiles', 'Mar: montaje paneles', 'Abr: inversores', 'May: puesta en marcha'])],
  ),
  _DemoMeeting(
    'reunion2',
    'DEMO · Parque solar Cafayate: seguimiento',
    7,
    'Revisar cotizaciones de inversores y avance del permiso de suelo (proyecto ficticio).',
    'Cotizaciones\nPermiso de suelo',
    [(16000, 'comparar garantía y servicio técnico, no sólo precio')],
    [(8000, 'Pantalla: comparación de cotizaciones (demo)', ['COTIZACIONES (DEMO)', 'Europeo: +15% / 60 dias', 'Chino: base / sin servicio AR', 'Pedir contraoferta'])],
  ),
  _DemoMeeting(
    'reunion3',
    'DEMO · Parque solar Cafayate: decisión',
    0,
    'Decidir proveedor de inversores y consultora ambiental (proyecto ficticio).',
    'Proveedor de inversores\nEstudio ambiental\nSeguridad e higiene',
    [(20000, 'orden de compra el lunes sin falta'), (38000, 'si el estudio se demora, avisar al cliente')],
    [],
  ),
];

/// Modelos necesarios para procesar la demostración completa (los mismos que una reunión real).
Future<List<String>> missingForFullDemo(AppServices s) async {
  final out = <String>[];
  for (final id in ['pyannote-seg-3.0', 'wespeaker-resnet34', selectedAsrModel(s)]) {
    final m = catalogById(id)!;
    if ((await s.models.state(m)).status.name != 'installed') out.add(m.name);
  }
  return out;
}

/// Crea la demostración completa y encola el procesamiento de las 3 reuniones.
/// Devuelve los ids de las reuniones (en orden cronológico).
Future<List<String>> createFullDemo(AppServices s, {void Function(String step)? onProgress, Future<Uint8List> Function(String asset)? loadAsset}) async {
  final load = loadAsset ?? (String a) async => (await rootBundle.load('assets/demo/$a.wav')).buffer.asUint8List();
  final missing = await missingForFullDemo(s);
  if (missing.isNotEmpty) {
    throw StateError('Para la demostración completa instale primero: ${missing.join(', ')} (Configuración > Modelos locales).');
  }
  final emb = catalogById('wespeaker-resnet34')!;
  // Personas con perfil de voz real calculado sobre la muestra sintética.
  final personIds = <String>[];
  for (final dp in _people) {
    onProgress?.call('Registrando la voz de ${dp.name}…');
    final pr = Person(id: _uuid.v4(), displayName: dp.name, organization: 'DEMO · empresa ficticia', role: dp.role, notes: 'DATOS DE DEMOSTRACIÓN. Persona inventada con voz sintética.');
    s.repo.savePerson(pr);
    s.repo.addConsent(ConsentRecord(id: _uuid.v4(), personId: pr.id, scope: 'voice_profile', statement: demoConsentStatement, grantedBy: 'Demostración (ficticio)'));
    final bytes = await load('muestra_${dp.key}');
    final info = parseWav(bytes);
    final asset = await s.store.putBytes(bytes, relativePath: 'voices/${pr.id}/demo.wav', kind: 'voice_sample', durationMs: info.durationMs, sampleRate: info.sampleRate);
    final sid = _uuid.v4();
    s.repo.addVoiceSample(VoiceSample(id: sid, personId: pr.id, durationMs: info.durationMs, qualityJson: '{"demo":true}', audioAssetId: asset.id), asset);
    final bd = ByteData.sublistView(bytes, info.dataOffset, info.dataOffset + info.dataBytes);
    final audio = Float32List(info.dataBytes ~/ 2);
    for (var i = 0; i < audio.length; i++) {
      audio[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    final vector = await embedVoiceSample(s, audio);
    await s.repo.saveVoiceProfile(VoiceProfile(id: _uuid.v4(), personId: pr.id, modelId: emb.id, modelVersion: emb.version, embedding: vector, sampleIds: [sid]));
    personIds.add(pr.id);
  }
  final ids = <String>[];
  final now = DateTime.now();
  for (final dm in _meetings) {
    onProgress?.call('Creando "${dm.title}"…');
    final at = DateTime(now.year, now.month, now.day, 10).subtract(Duration(days: dm.daysAgo));
    final m = Meeting(id: _uuid.v4(), title: dm.title, scheduledAt: at.millisecondsSinceEpoch, location: 'Sala de reuniones (ficticia)', objective: dm.objective, agenda: dm.agenda, isDemo: true, status: MeetingStatus.draft);
    s.repo.saveMeeting(m);
    s.repo.setParticipants(m.id, personIds);
    final bytes = await load(dm.asset);
    final a = await s.store.putBytes(bytes, relativePath: 'meetings/${m.id}/import_0.wav', kind: 'meeting_import', meetingId: m.id, durationMs: parseWav(bytes).durationMs, sampleRate: 16000, segmentIndex: 0, offsetMs: 0);
    s.repo.addAsset(a);
    for (final (ms, text) in dm.notes) {
      s.repo.addMarker(Marker(id: _uuid.v4(), meetingId: m.id, atMs: ms, label: 'Nota', note: text));
    }
    for (final (ms, caption, lines) in dm.photos) {
      await s.addPhoto(m.id, demoWhiteboard(lines), atMs: ms, source: 'demo', caption: caption);
    }
    m.status = MeetingStatus.recorded;
    s.repo.saveMeeting(m);
    s.jobs.enqueue('process_meeting', meetingId: m.id);
    ids.add(m.id);
  }
  return ids;
}

/// Dibuja una "pizarra" ficticia (PNG) con un sello DEMO.
Uint8List demoWhiteboard(List<String> lines) {
  final im = img.Image(width: 1200, height: 800);
  img.fill(im, color: img.ColorRgb8(250, 250, 245));
  img.drawRect(im, x1: 20, y1: 20, x2: 1179, y2: 779, color: img.ColorRgb8(90, 90, 90), thickness: 8);
  var y = 70;
  for (var i = 0; i < lines.length; i++) {
    img.drawString(im, lines[i], font: img.arial48, x: 70, y: y, color: i == 0 ? img.ColorRgb8(200, 30, 30) : img.ColorRgb8(20, 50, 140));
    y += i == 0 ? 110 : 85;
  }
  img.drawString(im, 'DATOS DE DEMOSTRACION - IMAGEN FICTICIA', font: img.arial24, x: 70, y: 720, color: img.ColorRgb8(120, 120, 120));
  return Uint8List.fromList(img.encodePng(im));
}
