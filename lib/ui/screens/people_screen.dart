import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:uuid/uuid.dart';

import '../../app/processing.dart';
import '../../core/audio/wav.dart';
import '../../core/engines/speaker_matching.dart';
import '../../core/model/entities.dart';
import '../../engines/model_catalog.dart';
import '../app_state.dart';
import '../widgets/common.dart';

const _uuid = Uuid();
const consentStatement =
    'Autorizo que se registre una representación numérica de mi voz (perfil de voz) en este dispositivo, con el único fin de identificar mis intervenciones '
    'en las minutas de reuniones. Sé que puedo revocar esta autorización en cualquier momento, lo que elimina mi perfil. El perfil no se usa para autenticación.';

class PeopleScreen extends StatelessWidget {
  const PeopleScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final persons = app.s.repo.persons();
    return Scaffold(
      appBar: AppBar(title: const Text('Personas')),
      floatingActionButton: FloatingActionButton.extended(heroTag: 'new_person', onPressed: () => editPerson(context, app, null), icon: const Icon(Icons.person_add), label: const Text('Nueva persona')),
      body: persons.isEmpty
          ? const EmptyState(icon: Icons.people_outline, text: 'Registre a las personas que participan habitualmente. Con su autorización, puede crear un perfil de voz para identificarlas automáticamente.')
          : FutureBuilder(
              future: app.s.repo.voiceProfiles(),
              builder: (context, snap) {
                final withProfile = (snap.data ?? const <VoiceProfile>[]).map((v) => v.personId).toSet();
                return ListView.separated(
                  padding: const EdgeInsets.only(bottom: 88),
                  itemCount: persons.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final pr = persons[i];
                    return ListTile(
                      leading: CircleAvatar(child: Text(pr.displayName.isEmpty ? '?' : pr.displayName[0].toUpperCase())),
                      title: Text(pr.displayName),
                      subtitle: Text([if (pr.organization.isNotEmpty) pr.organization, if (pr.role.isNotEmpty) pr.role, withProfile.contains(pr.id) ? 'Con perfil de voz' : 'Sin perfil de voz'].join(' · ')),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => PersonScreen(personId: pr.id))),
                    );
                  },
                );
              },
            ),
    );
  }
}

Future<void> editPerson(BuildContext context, AppState app, Person? existing) async {
  final name = TextEditingController(text: existing?.displayName ?? '');
  final org = TextEditingController(text: existing?.organization ?? '');
  final role = TextEditingController(text: existing?.role ?? '');
  final notes = TextEditingController(text: existing?.notes ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(existing == null ? 'Nueva persona' : 'Editar persona'),
      content: SizedBox(
        width: 460,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Nombre visible *')),
          TextField(controller: org, decoration: const InputDecoration(labelText: 'Organización')),
          TextField(controller: role, decoration: const InputDecoration(labelText: 'Cargo o rol')),
          TextField(controller: notes, maxLines: 2, decoration: const InputDecoration(labelText: 'Notas')),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, name.text.trim().isNotEmpty), child: const Text('Guardar'))],
    ),
  );
  if (ok != true) return;
  final pr = existing ?? Person(id: _uuid.v4(), displayName: '');
  pr
    ..displayName = name.text.trim()
    ..organization = org.text.trim()
    ..role = role.text.trim()
    ..notes = notes.text.trim()
    ..updatedAt = nowMs();
  app.s.repo.savePerson(pr);
  app.changed();
}

class PersonScreen extends StatefulWidget {
  const PersonScreen({super.key, required this.personId});
  final String personId;
  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  final _rec = AudioRecorder();
  bool _recording = false;
  DateTime? _recStart;

  @override
  void dispose() {
    _rec.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final repo = app.s.repo;
    final pr = repo.person(widget.personId);
    if (pr == null) return Scaffold(appBar: AppBar(), body: const EmptyState(icon: Icons.person_off, text: 'La persona fue eliminada.'));
    final consents = repo.consents(pr.id);
    final hasConsent = repo.hasActiveVoiceConsent(pr.id);
    final samples = repo.voiceSamples(pr.id);
    return Scaffold(
      appBar: AppBar(title: Text(pr.displayName), actions: [
        IconButton(tooltip: 'Editar', onPressed: () => editPerson(context, app, pr), icon: const Icon(Icons.edit)),
        IconButton(
          tooltip: 'Eliminar persona',
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (!await confirm(context, 'Eliminar persona', 'Se eliminarán sus datos, autorizaciones, muestras y perfil de voz. En reuniones ya procesadas aparecerá como participante desconocido.', ok: 'Eliminar', destructive: true)) return;
            app.s.deletePerson(pr.id);
            app.changed();
            if (context.mounted) Navigator.pop(context);
          },
        ),
      ]),
      body: FutureBuilder(
        future: repo.voiceProfiles(),
        builder: (context, snap) {
          final profiles = (snap.data ?? const <VoiceProfile>[]).where((v) => v.personId == pr.id).toList();
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text([if (pr.organization.isNotEmpty) pr.organization, if (pr.role.isNotEmpty) pr.role].join(' · ')),
            if (pr.notes.isNotEmpty) Text(pr.notes),
            const SectionTitle('Autorización para perfil de voz'),
            if (!hasConsent) ...[
              const InfoNote('Sin autorización vigente no se pueden grabar muestras ni crear perfiles de voz.'),
              FilledButton.icon(onPressed: () => _grantConsent(app, pr), icon: const Icon(Icons.how_to_reg), label: const Text('Registrar autorización')),
            ] else
              Row(children: [
                const Icon(Icons.verified_user, color: Colors.green),
                const SizedBox(width: 8),
                const Expanded(child: Text('Autorización vigente')),
                TextButton(
                  onPressed: () async {
                    if (!await confirm(context, 'Revocar autorización', 'Se eliminará el perfil de voz de ${pr.displayName}. Las muestras de audio se conservan hasta que las elimine.', ok: 'Revocar', destructive: true)) return;
                    repo.revokeVoiceConsent(pr.id);
                    app.changed();
                    setState(() {});
                  },
                  child: const Text('Revocar'),
                ),
              ]),
            for (final c in consents)
              Text('${c.isActive ? 'Vigente' : 'Revocada ${fmtDate(c.revokedAt!)}'} · otorgada ${fmtDate(c.grantedAt)} · registrada por ${c.grantedBy}', style: Theme.of(context).textTheme.bodySmall),
            const SectionTitle('Perfil de voz'),
            if (profiles.isEmpty) const Text('No hay perfil de voz.'),
            for (final v in profiles)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(Icons.fingerprint),
                title: Text('Modelo ${v.modelId} (${v.modelVersion})'),
                subtitle: Text('Creado ${fmtDate(v.createdAt)} a partir de ${v.sampleIds.length} muestra(s). Se usa sólo para identificar intervenciones en reuniones; nunca para autenticación.'),
              ),
            SectionTitle('Muestras de voz (${samples.length})', trailing: hasConsent ? null : const Text('Requiere autorización')),
            const InfoNote('Pida a la persona que lea un texto en voz natural durante 15 a 30 segundos, en un lugar silencioso. Se recomiendan 2 o 3 muestras en distintos momentos.'),
            if (hasConsent)
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(
                  onPressed: () => _recording ? _stopSample(app, pr) : _startSample(app),
                  icon: Icon(_recording ? Icons.stop : Icons.mic),
                  label: Text(_recording ? 'Detener muestra (${DateTime.now().difference(_recStart ?? DateTime.now()).inSeconds} s)' : 'Grabar muestra'),
                ),
                OutlinedButton.icon(onPressed: _recording ? null : () => _importSample(app, pr), icon: const Icon(Icons.audio_file), label: const Text('Importar WAV')),
                if (samples.isNotEmpty) OutlinedButton.icon(onPressed: _recording ? null : () => _buildProfile(app, pr), icon: const Icon(Icons.fingerprint), label: const Text('Crear o actualizar perfil')),
              ]),
            if (_recording) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
            for (final s in samples) _sampleTile(app, s),
          ]);
        },
      ),
    );
  }

  Widget _sampleTile(AppState app, VoiceSample s) {
    final q = (jsonDecode(s.qualityJson) as Map).cast<String, Object?>();
    final problems = (q['problems'] as List?)?.cast<String>() ?? const [];
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(s.audioAssetId != null ? Icons.graphic_eq : Icons.do_not_disturb_on_outlined),
      title: Text('${fmtDuration(s.durationMs)} · ${fmtDate(s.createdAt)}'),
      subtitle: Text([
        'Voz: ${((q['speechMs'] as int? ?? 0) / 1000).toStringAsFixed(1)} s, señal/ruido ${((q['rmsDb'] as num? ?? 0) - (q['noiseDb'] as num? ?? 0)).toStringAsFixed(0)} dB',
        if (problems.isNotEmpty) problems.join(' '),
        s.audioAssetId == null ? 'Audio original eliminado (el perfil se conserva).' : 'Audio original guardado y cifrado.',
      ].join('\n')),
      isThreeLine: true,
      trailing: s.audioAssetId == null
          ? null
          : IconButton(
              tooltip: 'Eliminar audio original',
              icon: const Icon(Icons.delete_sweep),
              onPressed: () async {
                if (!await confirm(context, 'Eliminar audio original', 'Se borra el audio de la muestra. El perfil de voz ya creado se conserva, pero esta muestra no podrá volver a usarse para recalcularlo.', ok: 'Eliminar')) return;
                final a = app.s.repo.deleteSampleAudio(s.id);
                if (a != null) app.s.store.delete(a);
                app.changed();
                setState(() {});
              },
            ),
    );
  }

  Future<void> _grantConsent(AppState app, Person pr) async {
    final by = TextEditingController();
    var read = false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('Autorización de perfil de voz'),
          content: SizedBox(
            width: 520,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${pr.displayName} declara:\n\n"$consentStatement"'),
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: read, onChanged: (v) => setS(() => read = v!), title: Text('${pr.displayName} leyó y aceptó esta declaración')),
              TextField(controller: by, decoration: const InputDecoration(labelText: 'Registrado por (su nombre)')),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: read && by.text.trim().isNotEmpty ? () => Navigator.pop(c, true) : null, child: const Text('Registrar'))],
        ),
      ),
    );
    if (ok != true) return;
    app.s.repo.addConsent(ConsentRecord(id: _uuid.v4(), personId: pr.id, scope: 'voice_profile', statement: consentStatement, grantedBy: by.text.trim()));
    app.changed();
    setState(() {});
  }

  Future<void> _startSample(AppState app) async {
    if (app.recorder.meetingId != null) {
      showMessage(context, 'Hay una reunión grabándose. Deténgala antes de grabar muestras.', error: true);
      return;
    }
    if (Platform.isAndroid && !(await Permission.microphone.request()).isGranted) {
      if (mounted) showMessage(context, 'Sin permiso de micrófono.', error: true);
      return;
    }
    if (!await _rec.hasPermission()) return;
    final path = p.join(app.s.tempDir.path, 'muestra_${DateTime.now().millisecondsSinceEpoch}.wav');
    await _rec.start(const RecordConfig(encoder: AudioEncoder.wav, sampleRate: 16000, numChannels: 1), path: path);
    setState(() {
      _recording = true;
      _recStart = DateTime.now();
    });
    _tick();
  }

  void _tick() {
    Future<void>.delayed(const Duration(seconds: 1), () {
      if (mounted && _recording) {
        setState(() {});
        _tick();
      }
    });
  }

  Future<void> _stopSample(AppState app, Person pr) async {
    final path = await _rec.stop();
    setState(() => _recording = false);
    if (path == null) return;
    final f = File(path);
    try {
      await _evaluateAndSave(app, pr, f);
    } finally {
      if (f.existsSync()) f.deleteSync();
    }
  }

  Future<void> _importSample(AppState app, Person pr) async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['wav']);
    if (files.isEmpty) return;
    final f = File(p.join(app.s.tempDir.path, 'muestra_import_${DateTime.now().millisecondsSinceEpoch}.wav'))..writeAsBytesSync(await files.single.readAsBytes());
    try {
      await _evaluateAndSave(app, pr, f);
    } on UnsupportedAudioFormat catch (e) {
      if (mounted) showMessage(context, e.message, error: true);
    } finally {
      if (f.existsSync()) f.deleteSync();
    }
  }

  Future<void> _evaluateAndSave(AppState app, Person pr, File f) async {
    var (audio, sr) = readWavMono(f);
    if (sr != 16000) audio = resampleLinear(audio, sr, 16000);
    final q = assessSample(audio, 16000);
    if (!mounted) return;
    final save = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(q.acceptable ? 'Muestra aceptable' : 'Muestra insuficiente'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Duración: ${fmtDuration(q.durationMs)} · voz estimada: ${(q.speechMs / 1000).toStringAsFixed(1)} s'),
          Text('Nivel: ${q.rmsDb.toStringAsFixed(0)} dB · señal/ruido: ${q.snrDb.toStringAsFixed(0)} dB · saturación: ${(q.clippingRatio * 100).toStringAsFixed(1)} %'),
          const SizedBox(height: 8),
          if (q.problems.isEmpty) const Text('Sin problemas detectados.') else ...q.problems.map((e) => Text('• $e')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Descartar')),
          if (q.acceptable) FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Guardar muestra')),
        ],
      ),
    );
    if (save != true) return;
    final bytes = Uint8List.fromList([...wavHeader(sampleRate: 16000, channels: 1, dataBytes: audio.length * 2), ...floatToPcm16(audio)]);
    final sid = _uuid.v4();
    final asset = await app.s.store.putBytes(bytes, relativePath: 'voices/${pr.id}/$sid.wav', kind: 'voice_sample', durationMs: q.durationMs, sampleRate: 16000);
    app.s.repo.addVoiceSample(VoiceSample(id: sid, personId: pr.id, durationMs: q.durationMs, qualityJson: jsonEncode(q.toJson()), audioAssetId: asset.id), asset);
    app.changed();
    if (mounted) {
      setState(() {});
      showMessage(context, 'Muestra guardada (cifrada). Pulse "Crear o actualizar perfil" para calcular el perfil de voz.');
    }
  }

  /// Promedia las representaciones de las muestras con audio. Si había un perfil
  /// previo con muestras cuyo audio ya se borró, ese perfil participa con su peso.
  Future<void> _buildProfile(AppState app, Person pr) async {
    final emb = catalogById('wespeaker-resnet34')!;
    await runWithProgress(context, 'Calculando perfil de voz en este dispositivo…', () async {
      final samples = app.s.repo.voiceSamples(pr.id);
      final existing = (await app.s.repo.voiceProfiles(modelId: emb.id)).where((v) => v.personId == pr.id).firstOrNull;
      final vectors = <List<double>>[];
      final used = <String>[];
      for (final s in samples.where((s) => s.audioAssetId != null)) {
        final a = app.s.repo.asset(s.audioAssetId!)!;
        final f = await app.s.store.materialize(a, app.s.tempDir);
        try {
          final (x, _) = readWavMono(f);
          vectors.add(await embedVoiceSample(app.s, x));
          used.add(s.id);
        } finally {
          f.deleteSync();
        }
      }
      if (existing != null) {
        final kept = existing.sampleIds.where((id) => samples.any((s) => s.id == id && s.audioAssetId == null)).toList();
        for (var i = 0; i < kept.length; i++) {
          vectors.add(existing.embedding);
        }
        used.addAll(kept);
      }
      if (vectors.isEmpty) throw StateError('No hay muestras con audio para calcular el perfil.');
      await app.s.repo.saveVoiceProfile(VoiceProfile(id: _uuid.v4(), personId: pr.id, modelId: emb.id, modelVersion: emb.version, embedding: meanEmbedding(vectors), sampleIds: used));
    });
    app.changed();
    if (mounted) setState(() {});
  }
}
