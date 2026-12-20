import 'dart:async';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:uuid/uuid.dart';

import '../../app/demo_data.dart';
import '../../app/full_demo.dart';
import '../../app/processing.dart';
import '../../core/engines/contracts.dart';
import '../../core/model/entities.dart';
import '../../core/transfer/data_package.dart';
import '../../engines/model_catalog.dart';
import '../../engines/model_manager.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import 'meeting_screen.dart';
import 'templates_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Configuración')),
      body: ListView(children: [
        _nav(context, Icons.memory, 'Modelos locales', 'Transcripción, voces y modelo de lenguaje para redactar minutas', const ModelsScreen()),
        _nav(context, Icons.description_outlined, 'Plantillas Word', 'Plantillas DOCX para exportar las minutas', const TemplatesScreen()),
        _nav(context, Icons.storage, 'Almacenamiento y retención', 'Espacio, memoria y eliminación automática de audio', const StorageScreen()),
        _nav(context, Icons.menu_book, 'Glosario', 'Términos, nombres y siglas para corregir la transcripción', const GlossaryScreen()),
        _nav(context, Icons.backup, 'Copias de seguridad y transferencia', 'Paquetes cifrados para respaldar o trasladar reuniones', const BackupScreen()),
        ListTile(
          leading: const Icon(Icons.auto_awesome),
          title: const Text('Crear demostración completa (con audio y voces)'),
          subtitle: const Text('Proyecto ficticio: 3 personas con perfil de voz, 3 reuniones con audio sintético, notas, fotos, tareas y búsqueda. Se procesa con los modelos instalados.'),
          onTap: () => _fullDemo(context),
        ),
        ListTile(
          leading: const Icon(Icons.science),
          title: const Text('Crear reunión de demostración rápida (sólo texto)'),
          subtitle: const Text('Reunión ficticia sin audio, claramente marcada, para explorar las funciones sin modelos'),
          onTap: () {
            final app = AppScope.read(context);
            final id = createDemoMeeting(app.s);
            app.changed();
            Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: id)));
          },
        ),
        _nav(context, Icons.info_outline, 'Acerca de, privacidad y limitaciones', 'Qué hace la aplicación y qué no', const AboutScreen()),
      ]),
    );
  }

  Future<void> _fullDemo(BuildContext context) async {
    final app = AppScope.read(context);
    final missing = await missingForFullDemo(app.s);
    if (!context.mounted) return;
    if (missing.isNotEmpty) {
      showMessage(context, 'Para la demostración completa instale primero: ${missing.join(', ')} (Configuración > Modelos locales).', error: true);
      return;
    }
    final llm = await app.s.llm.installedSelected() != null;
    if (!context.mounted) return;
    final ok = await confirm(
        context,
        'Demostración completa',
        'Se crearán datos FICTICIOS, todos marcados como demostración:\n'
            '• 3 personas inventadas con perfil de voz (voz sintética, generada por computadora).\n'
            '• 3 reuniones encadenadas de un proyecto inventado, con audio sintético de 4 voces (una sin perfil, para ver un "desconocido"), notas propias y fotos de pizarra.\n\n'
            'Las reuniones se procesan con los modelos reales de este equipo${llm ? ' y la minuta se redacta con la IA local' : ''}: '
            'tardará ${llm ? 'unos 10 a 20 minutos' : 'unos 2 a 5 minutos'}. Puede seguir usando la app; el avance se ve en cada reunión.\n\n'
            'Puede borrar las reuniones y personas de demostración cuando quiera.',
        ok: 'Crear demostración');
    if (!ok || !context.mounted) return;
    final ids = await runWithProgress(context, 'Preparando la demostración (registrando voces)…', () => createFullDemo(app.s));
    if (ids == null || !context.mounted) return;
    app.changed();
    showMessage(context, 'Demostración creada: se están procesando 3 reuniones. Al terminar, pruebe Preguntar y Tareas.');
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: ids.first)));
  }

  Widget _nav(BuildContext context, IconData icon, String title, String subtitle, Widget page) => ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => page)),
      );
}

// ---------------------------------------------------------------- Modelos
class ModelsScreen extends StatefulWidget {
  const ModelsScreen({super.key});
  @override
  State<ModelsScreen> createState() => _ModelsScreenState();
}

class _ModelsScreenState extends State<ModelsScreen> {
  final Map<String, ModelState> _states = {};
  final Map<String, (int, int)> _progress = {};
  final Map<String, String> _stage = {};
  final Set<String> _cancel = {};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _refresh());
  }

  Future<void> _refresh() async {
    final app = AppScope.read(context);
    for (final m in modelCatalog) {
      _states[m.id] = await app.s.models.state(m);
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final asr = selectedAsrModel(app.s);
    final snap = app.s.system.last;
    return Scaffold(
      appBar: AppBar(title: const Text('Modelos locales')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        const InfoNote('Toda la transcripción e identificación de voz se ejecuta en este dispositivo. Los modelos se descargan sólo cuando usted lo indica, desde el origen oficial mostrado, '
            'y se verifica su huella SHA-256. Después funcionan sin conexión. También puede importarlos desde un archivo o carpeta.'),
        const SectionTitle('Perfil de calidad de transcripción'),
        Text('Memoria del equipo: ${snap.totalRamMb != null ? '${snap.totalRamMb} MB' : 'desconocida'} (disponible ${snap.availRamMb ?? '?'} MB)', style: Theme.of(context).textTheme.bodySmall),
        for (final e in qualityProfiles.entries)
          RadioListTile<String>(
            value: e.value.last,
            groupValue: asr,
            onChanged: (v) {
              app.s.repo.setSetting('asr.model', v!);
              app.changed();
            },
            title: Text('${e.key[0].toUpperCase()}${e.key.substring(1)} · ${catalogById(e.value.last)!.name}'),
            subtitle: Text('${catalogById(e.value.last)!.qualityNote} · requiere ≈ ${e.value.map((id) => catalogById(id)!.minRamMb).reduce((a, b) => a + b)} MB de memoria'),
          ),
        const SectionTitle('Modelo de lenguaje para redactar minutas (opcional)'),
        const InfoNote('Con un modelo de lenguaje local, la minuta se redacta en prosa (resumen, decisiones, tareas), sus notas se amplían con lo dicho y puede hacer preguntas sobre sus reuniones. '
            'Todo se ejecuta en este dispositivo. Cada elemento se verifica contra la transcripción: sin cita no entra, y una decisión sin expresión explícita queda marcada para revisión. '
            'Sin modelo, la app usa el motor por reglas.'),
        for (final m in [null, ...languageModels])
          RadioListTile<String>(
            value: m?.id ?? 'none',
            groupValue: app.s.llm.selected?.id ?? 'none',
            onChanged: (v) {
              app.s.repo.setSetting('llm.model', v!);
              unawaited(app.s.llm.release());
              app.changed();
            },
            title: Text(m == null ? 'No usar modelo de lenguaje (sólo reglas)' : m.name),
            subtitle: Text(m == null
                ? 'Más rápido y liviano; la minuta usa frases literales de la transcripción.'
                : '${m.qualityNote} · descarga ${fmtBytes(m.downloadBytes)} · requiere ≈ ${m.minRamMb} MB de memoria libre${m.recommendedFor.contains(Platform.isAndroid ? 'android' : 'windows') ? ' · recomendado para este equipo' : ''}'
                    '${_states[m.id]?.status == ModelStatus.installed ? ' · instalado' : ' · no instalado'}'),
          ),
        const SectionTitle('Catálogo'),
        for (final m in modelCatalog) _card(app, m),
      ]),
    );
  }

  Widget _card(AppState app, ModelDescriptor m) {
    final st = _states[m.id];
    final prog = _progress[m.id];
    final statusText = switch (st?.status) {
      ModelStatus.installed => 'Instalado',
      ModelStatus.missing => 'No instalado',
      ModelStatus.partial => 'Instalación incompleta',
      ModelStatus.corrupt => 'Dañado: reinstale',
      null => 'Comprobando…',
    };
    final needed = m.id == 'pyannote-seg-3.0' || m.id == 'wespeaker-resnet34' || m.id == selectedAsrModel(app.s);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(m.name, style: Theme.of(context).textTheme.titleMedium)),
            Chip(label: Text(statusText), backgroundColor: st?.status == ModelStatus.installed ? Colors.green.withValues(alpha: 0.2) : null),
          ]),
          Text(m.description),
          const SizedBox(height: 4),
          Text('Versión ${m.version} · descarga ${fmtBytes(m.downloadBytes)} · instalado ${fmtBytes(m.installedBytes)} · memoria mínima ${m.minRamMb} MB${needed ? ' · NECESARIO con el perfil actual' : ''}',
              style: Theme.of(context).textTheme.bodySmall),
          Text('Licencia: ${m.license} (${m.licenseUrl})', style: Theme.of(context).textTheme.bodySmall),
          Text('Origen: ${m.url}', style: Theme.of(context).textTheme.bodySmall),
          if (st != null && st.problems.isNotEmpty && st.status != ModelStatus.missing) Text(st.problems.join('; '), style: TextStyle(color: Theme.of(context).colorScheme.error)),
          if (prog != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: _stage[m.id] != null ? null : (prog.$2 > 0 ? prog.$1 / prog.$2 : null)),
            Text(_stage[m.id] ?? '${fmtBytes(prog.$1)} de ${fmtBytes(prog.$2)}', style: Theme.of(context).textTheme.bodySmall),
          ],
          const SizedBox(height: 6),
          Wrap(spacing: 8, runSpacing: 6, children: [
            if (prog == null && st?.status != ModelStatus.installed) FilledButton.icon(onPressed: () => _download(app, m), icon: const Icon(Icons.download), label: const Text('Descargar')),
            if (prog != null && _stage[m.id] == null) OutlinedButton.icon(onPressed: () => setState(() => _cancel.add(m.id)), icon: const Icon(Icons.cancel), label: const Text('Cancelar')),
            if (prog == null) OutlinedButton.icon(onPressed: () => _importFile(app, m), icon: const Icon(Icons.file_open), label: const Text('Importar archivo')),
            if (prog == null && !Platform.isAndroid) OutlinedButton.icon(onPressed: () => _importDir(app, m), icon: const Icon(Icons.folder_open), label: const Text('Importar carpeta')),
            if (st?.status == ModelStatus.installed) ...[
              OutlinedButton.icon(onPressed: () => _verify(app, m), icon: const Icon(Icons.verified), label: const Text('Verificar integridad')),
              TextButton.icon(
                onPressed: () async {
                  if (!await confirm(context, 'Desinstalar modelo', 'Se liberarán ${fmtBytes(m.installedBytes)}. Podrá reinstalarlo luego.', ok: 'Desinstalar')) return;
                  app.s.models.uninstall(m);
                  await _refresh();
                },
                icon: const Icon(Icons.delete_outline),
                label: const Text('Desinstalar'),
              ),
            ],
          ]),
        ]),
      ),
    );
  }

  Future<void> _download(AppState app, ModelDescriptor m) async {
    final ok = await confirm(context, 'Descargar modelo',
        'Se descargarán ${fmtBytes(m.downloadBytes)} desde:\n${m.url}\n\nLicencia: ${m.license}\nEspacio necesario: ${fmtBytes(m.installedBytes + m.downloadBytes)} (temporalmente).\n\nNo se envía ningún dato de sus reuniones.',
        ok: 'Descargar');
    if (!ok) return;
    setState(() {
      _progress[m.id] = (0, m.downloadBytes);
      _cancel.remove(m.id);
    });
    try {
      await app.s.models.download(m, onProgress: (r, t) {
        if (mounted) setState(() => _progress[m.id] = (r, t));
      }, isCancelled: () => _cancel.contains(m.id), onStage: (st) {
        if (mounted) setState(() => _stage[m.id] = st);
      });
      if (mounted) showMessage(context, '"${m.name}" instalado y verificado.');
    } catch (e) {
      if (mounted) showMessage(context, _cancel.contains(m.id) ? 'Descarga cancelada.' : 'No se pudo descargar: $e', error: !_cancel.contains(m.id));
    } finally {
      _progress.remove(m.id);
      _stage.remove(m.id);
      await _refresh();
    }
  }

  Future<void> _importFile(AppState app, ModelDescriptor m) async {
    final files = await FilePicker.pickFiles(dialogTitle: 'Archivo del modelo (.onnx, .gguf o .tar.bz2)');
    if (files.isEmpty || !mounted) return;
    final f = files.single;
    await runWithProgress(context, 'Verificando e instalando…', () async {
      File src;
      var temp = false;
      if (f.path != null) {
        src = File(f.path!);
      } else {
        src = File(p.join(app.s.tempDir.path, f.name));
        temp = true;
        final sink = src.openWrite();
        await sink.addStream(f.xFile.openRead());
        await sink.close();
      }
      try {
        await app.s.models.installFrom(m, src);
      } finally {
        if (temp && src.existsSync()) src.deleteSync();
      }
    });
    await _refresh();
  }

  Future<void> _importDir(AppState app, ModelDescriptor m) async {
    final dir = await FilePicker.getDirectoryPath(dialogTitle: 'Carpeta con los archivos del modelo');
    if (dir == null || !mounted) return;
    await runWithProgress(context, 'Verificando e instalando…', () => app.s.models.installFrom(m, Directory(dir)));
    await _refresh();
  }

  Future<void> _verify(AppState app, ModelDescriptor m) async {
    final st = await runWithProgress(context, 'Calculando huellas SHA-256…', () => app.s.models.state(m, deep: true));
    if (st == null || !mounted) return;
    _states[m.id] = st;
    setState(() {});
    showMessage(context, st.status == ModelStatus.installed ? 'Integridad verificada: coincide con el catálogo.' : 'Problemas: ${st.problems.join('; ')}', error: st.status != ModelStatus.installed);
  }
}

// ---------------------------------------------------------------- Almacenamiento
class StorageScreen extends StatefulWidget {
  const StorageScreen({super.key});
  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final s = app.s;
    final snap = s.system.last;
    final days = int.tryParse(s.repo.setting('retention.audio_days') ?? '') ?? 0;
    final audioBytes = s.repo.allAssets().where((a) => a.kind == 'meeting_segment' || a.kind == 'meeting_import').fold<int>(0, (a, x) => a + x.sizeBytes);
    return Scaffold(
      appBar: AppBar(title: const Text('Almacenamiento y retención')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        ListTile(leading: const Icon(Icons.folder), title: const Text('Carpeta de datos'), subtitle: SelectableText(s.dataDir.path)),
        ListTile(leading: const Icon(Icons.sd_storage), title: const Text('Espacio libre'), subtitle: Text(fmtBytes(snap.freeBytes))),
        ListTile(leading: const Icon(Icons.graphic_eq), title: const Text('Audio de reuniones guardado'), subtitle: Text(fmtBytes(audioBytes))),
        ListTile(leading: const Icon(Icons.memory), title: const Text('Memoria'), subtitle: Text('${snap.availRamMb ?? '?'} MB disponibles de ${snap.totalRamMb ?? '?'} MB')),
        if (snap.batteryPercent != null)
          ListTile(leading: const Icon(Icons.battery_std), title: const Text('Batería'), subtitle: Text('${snap.batteryPercent} %${snap.charging == true ? ' (cargando)' : ''}${snap.isHot ? ' · dispositivo caliente: el procesamiento usa menos recursos' : ''}')),
        const SectionTitle('Retención del audio'),
        const Text('Elimina automáticamente el audio de reuniones anteriores a la cantidad de días indicada. Las transcripciones, correcciones y minutas se conservan.'),
        DropdownButton<int>(
          value: [0, 30, 90, 180, 365].contains(days) ? days : 0,
          items: const [
            DropdownMenuItem(value: 0, child: Text('Conservar siempre')),
            DropdownMenuItem(value: 30, child: Text('30 días')),
            DropdownMenuItem(value: 90, child: Text('90 días')),
            DropdownMenuItem(value: 180, child: Text('180 días')),
            DropdownMenuItem(value: 365, child: Text('1 año')),
          ],
          onChanged: (v) {
            s.repo.setSetting('retention.audio_days', '$v');
            app.changed();
          },
        ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            onPressed: days == 0
                ? null
                : () async {
                    if (!await confirm(context, 'Aplicar retención', 'Se eliminará el audio de las reuniones de hace más de $days días. No se puede deshacer.', ok: 'Eliminar audio', destructive: true)) return;
                    final n = s.applyAudioRetention();
                    app.changed();
                    if (context.mounted) showMessage(context, 'Se eliminaron $n archivo(s) de audio.');
                  },
            icon: const Icon(Icons.auto_delete),
            label: const Text('Aplicar ahora'),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------- Glosario
class GlossaryScreen extends StatelessWidget {
  const GlossaryScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final terms = app.s.repo.glossary();
    return Scaffold(
      appBar: AppBar(title: const Text('Glosario')),
      floatingActionButton: FloatingActionButton(heroTag: 'add_term', onPressed: () => _edit(context, app, null), tooltip: 'Agregar término', child: const Icon(Icons.add)),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        const InfoNote('Al procesar, las variantes reconocidas por el motor se reemplazan por la forma correcta (p. ej. "a certis" → "ACERTIS"). El texto original del motor se conserva.'),
        if (terms.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Sin términos.')),
        for (final t in terms)
          ListTile(
            title: Text(t.term),
            subtitle: Text('${t.category} · variantes: ${t.variants.isEmpty ? '—' : t.variants.join(', ')}'),
            onTap: () => _edit(context, app, t),
            trailing: IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Eliminar',
                onPressed: () {
                  app.s.repo.deleteGlossaryTerm(t.id);
                  app.changed();
                }),
          ),
      ]),
    );
  }

  Future<void> _edit(BuildContext context, AppState app, GlossaryTerm? t) async {
    final term = TextEditingController(text: t?.term ?? '');
    final cat = TextEditingController(text: t?.category ?? 'término');
    final vars = TextEditingController(text: t?.variants.join(', ') ?? '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(t == null ? 'Nuevo término' : 'Editar término'),
        content: SizedBox(
          width: 440,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: term, autofocus: true, decoration: const InputDecoration(labelText: 'Forma correcta *')),
            TextField(controller: cat, decoration: const InputDecoration(labelText: 'Categoría (nombre, empresa, sigla, producto…)')),
            TextField(controller: vars, decoration: const InputDecoration(labelText: 'Variantes a corregir, separadas por coma')),
          ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, term.text.trim().isNotEmpty), child: const Text('Guardar'))],
      ),
    );
    if (ok != true) return;
    app.s.repo.saveGlossaryTerm(GlossaryTerm(
      id: t?.id ?? const Uuid().v4(),
      term: term.text.trim(),
      category: cat.text.trim().isEmpty ? 'término' : cat.text.trim(),
      variants: vars.text.split(',').map((v) => v.trim()).where((v) => v.isNotEmpty).toList(),
    ));
    app.changed();
  }
}

// ---------------------------------------------------------------- Copias y transferencia
class BackupScreen extends StatelessWidget {
  const BackupScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final last = app.s.repo.setting('backup.last');
    return Scaffold(
      appBar: AppBar(title: const Text('Copias y transferencia')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        const InfoNote('Los datos viven sólo en este dispositivo y no se sincronizan solos. Para respaldarlos o llevarlos a otro equipo, use paquetes .minuta cifrados con contraseña. '
            'Al importar nunca se sobrescribe nada: si una reunión ya existe y difiere, puede omitirla o importarla como copia.'),
        ListTile(
          leading: const Icon(Icons.backup),
          title: const Text('Crear copia de seguridad completa'),
          subtitle: Text(last == null ? 'Nunca se creó una copia' : 'Última: ${last.substring(0, 16).replaceFirst('T', ' ')}'),
          onTap: () => exportPackageDialog(context, app, fullBackup: true),
        ),
        ListTile(
          leading: const Icon(Icons.outbox),
          title: const Text('Exportar reuniones seleccionadas'),
          subtitle: const Text('Paquete para trasladar a otro dispositivo'),
          onTap: () => _exportSelected(context, app),
        ),
        ListTile(leading: const Icon(Icons.fact_check), title: const Text('Verificar un paquete'), subtitle: const Text('Comprueba contraseña e integridad de cada archivo'), onTap: () => _verify(context, app)),
        ListTile(leading: const Icon(Icons.move_to_inbox), title: const Text('Importar paquete o restaurar copia'), subtitle: const Text('Con vista previa y detección de conflictos'), onTap: () => _import(context, app)),
      ]),
    );
  }

  Future<(File, String, bool)?> _pickPackage(BuildContext context, AppState app) async {
    final files = await FilePicker.pickFiles(dialogTitle: 'Paquete .minuta');
    if (files.isEmpty || !context.mounted) return null;
    final f = files.single;
    File src;
    var temp = false;
    if (f.path != null) {
      src = File(f.path!);
    } else {
      src = File(p.join(app.s.tempDir.path, 'pkg_${DateTime.now().millisecondsSinceEpoch}.minuta'));
      temp = true;
      final sink = src.openWrite();
      await sink.addStream(f.xFile.openRead());
      await sink.close();
    }
    if (!context.mounted) return null;
    final pass = await promptText(context, 'Contraseña del paquete', obscure: true);
    if (pass == null) {
      if (temp) src.deleteSync();
      return null;
    }
    return (src, pass, temp);
  }

  Future<void> _exportSelected(BuildContext context, AppState app) async {
    final meetings = app.s.repo.meetings();
    final sel = <String>{};
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setS) => AlertDialog(
          title: const Text('Reuniones a exportar'),
          content: SizedBox(
            width: 480,
            height: 400,
            child: ListView(children: [
              for (final m in meetings) CheckboxListTile(value: sel.contains(m.id), onChanged: (v) => setS(() => v! ? sel.add(m.id) : sel.remove(m.id)), title: Text(m.title), subtitle: Text(fmtDate(m.scheduledAt))),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, sel.isNotEmpty), child: const Text('Continuar'))],
        ),
      ),
    );
    if (ok == true && context.mounted) await exportPackageDialog(context, app, meetingIds: sel.toList());
  }

  Future<void> _verify(BuildContext context, AppState app) async {
    final picked = await _pickPackage(context, app);
    if (picked == null || !context.mounted) return;
    final (src, pass, temp) = picked;
    final problems = await runWithProgress(context, 'Verificando paquete…', () => app.s.packager.verify(src, pass));
    if (temp && src.existsSync()) src.deleteSync();
    if (problems == null || !context.mounted) return;
    showMessage(context, problems.isEmpty ? 'Paquete íntegro: todos los archivos coinciden con sus huellas.' : 'Problemas: ${problems.join('; ')}', error: problems.isNotEmpty);
  }

  Future<void> _import(BuildContext context, AppState app) async {
    final picked = await _pickPackage(context, app);
    if (picked == null || !context.mounted) return;
    final (src, pass, temp) = picked;
    try {
      final preview = await runWithProgress(context, 'Abriendo paquete…', () => app.s.packager.preview(src, pass));
      if (preview == null || !context.mounted) return;
      final res = <String, ConflictResolution>{for (final m in preview.meetings.where((m) => m.conflict == ConflictKind.different)) m.id: ConflictResolution.skip};
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => StatefulBuilder(
          builder: (c, setS) => AlertDialog(
            title: Text(preview.scope == PackageScope.fullBackup ? 'Restaurar copia de seguridad' : 'Importar paquete'),
            content: SizedBox(
              width: 560,
              height: 440,
              child: ListView(children: [
                Text('Exportado: ${preview.exportedAt}\nReuniones: ${preview.meetings.length} · personas: ${preview.personCount} · perfiles de voz: ${preview.voiceProfileCount} · archivos: ${preview.fileCount}'),
                const SizedBox(height: 8),
                for (final m in preview.meetings)
                  ListTile(
                    title: Text(m.title),
                    subtitle: Text(switch (m.conflict) {
                      ConflictKind.none => 'Nueva: se importará',
                      ConflictKind.identical => 'Ya existe idéntica: se omitirá',
                      ConflictKind.different => 'Ya existe con cambios: elija qué hacer',
                    }),
                    trailing: m.conflict != ConflictKind.different
                        ? null
                        : DropdownButton<ConflictResolution>(
                            value: res[m.id],
                            items: const [DropdownMenuItem(value: ConflictResolution.skip, child: Text('Omitir')), DropdownMenuItem(value: ConflictResolution.importAsCopy, child: Text('Importar como copia'))],
                            onChanged: (v) => setS(() => res[m.id] = v!),
                          ),
                  ),
                const InfoNote('Las personas que ya existen en este dispositivo se conservan tal como están.'),
              ]),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Importar'))],
          ),
        ),
      );
      if (ok != true || !context.mounted) return;
      final report = await runWithProgress(context, 'Importando y verificando…', () => app.s.packager.import(src, pass, resolutions: res));
      app.changed();
      if (report == null || !context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Resultado de la importación'),
          content: Text([
            'Importadas: ${report.imported.length}',
            'Importadas como copia: ${report.importedAsCopy.length}',
            'Omitidas (idénticas): ${report.skippedIdentical.length}',
            'Omitidas (con conflicto): ${report.skippedConflicts.length}',
            'Personas agregadas: ${report.personsAdded.length} · conservadas locales: ${report.personsKeptLocal.length}',
            if (report.problems.isNotEmpty) 'Problemas: ${report.problems.join('; ')}',
          ].join('\n')),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cerrar'))],
        ),
      );
    } finally {
      if (temp && src.existsSync()) src.deleteSync();
    }
  }
}

// ---------------------------------------------------------------- Acerca de
class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});
  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Acerca de')),
        body: ListView(padding: const EdgeInsets.all(16), children: const [
          Text('Minutas 1.0.0', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
          SizedBox(height: 8),
          Text('Graba reuniones presenciales y genera transcripción, identificación de hablantes y minutas, con todo el procesamiento en este dispositivo.'),
          SectionTitle('Privacidad'),
          Text('• El audio, las transcripciones y los perfiles de voz no salen del dispositivo, salvo en los paquetes cifrados que usted exporte.\n'
              '• La base de datos y los archivos se cifran con AES-256; la clave se guarda en el almacén seguro del sistema operativo.\n'
              '• La única conexión a Internet es la descarga de modelos que usted inicia.\n'
              '• No hay telemetría ni cuentas.'),
          SectionTitle('Limitaciones conocidas'),
          Text('• La minuta se genera con reglas locales en español: detecta decisiones, tareas, propuestas y desacuerdos por expresiones explícitas. No "entiende" la reunión como un modelo de lenguaje grande; revise siempre el resultado.\n'
              '• La identificación de hablantes puede fallar con voces superpuestas, micrófono lejano o perfiles de baja calidad; por eso deja casos como desconocidos o ambiguos.\n'
              '• Sólo se importan archivos WAV PCM de 16 bits.\n'
              '• La puntuación de similitud de voz es un indicador técnico, no una probabilidad; los perfiles de voz no deben usarse para autenticación.\n'
              '• La paginación del documento Word depende del programa con que se abra.'),
          SectionTitle('Componentes de terceros'),
          Text('sherpa-onnx (Apache-2.0), modelos Whisper (MIT), pyannote segmentation 3.0 (MIT), WeSpeaker (Apache-2.0), SQLite3 Multiple Ciphers (MIT), Flutter (BSD-3). Ver docs/MODELOS.md.'),
        ]),
      );
}
