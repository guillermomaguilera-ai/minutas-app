import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/docx/docx_template.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';

/// Biblioteca de plantillas DOCX: carga, inspección, asistente de mapeo y versiones.
class TemplatesScreen extends StatelessWidget {
  const TemplatesScreen({super.key});
  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final templates = app.s.repo.templates();
    return Scaffold(
      appBar: AppBar(title: const Text('Plantillas')),
      floatingActionButton: FloatingActionButton.extended(heroTag: 'new_template', onPressed: () => uploadTemplate(context, app), icon: const Icon(Icons.upload_file), label: const Text('Cargar .docx')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 88), children: [
        const InfoNote('Use marcadores como {{titulo}}, {{fecha}} o bloques repetibles {{#tareas}}…{{/tareas}}. Si su documento no tiene marcadores, el asistente de mapeo le ayuda a ubicarlos. '
            'Se rechazan documentos con macros y formatos .doc antiguos. Consulte el manual para la sintaxis completa.'),
        for (final t in templates) _tile(context, app, t),
      ]),
    );
  }

  Widget _tile(BuildContext context, AppState app, TemplateRecord t) {
    final info = (jsonDecode(t.fieldsJson) as Map).cast<String, Object?>();
    final fields = (info['fields'] as List).cast<String>();
    final blocks = (info['blocks'] as List).cast<String>();
    final images = (info['images'] as List).cast<String>();
    final ccs = (info['contentControls'] as List?)?.cast<String>() ?? const [];
    return Card(
      child: ExpansionTile(
        leading: Icon(t.isBuiltIn ? Icons.star_outline : Icons.description_outlined),
        title: Text('${t.name}${t.version > 1 ? ' · v${t.version}' : ''}'),
        subtitle: Text(t.description),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Campos: ${fields.isEmpty ? 'ninguno' : fields.join(', ')}'),
          Text('Bloques repetibles: ${blocks.isEmpty ? 'ninguno' : blocks.join(', ')}'),
          if (images.isNotEmpty) Text('Imágenes: ${images.join(', ')}'),
          if (ccs.isNotEmpty) Text('Controles de contenido: ${ccs.join(', ')}'),
          for (final w in (info['warnings'] as List).cast<String>()) InfoNote(w, icon: Icons.warning_amber, warning: true),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 6, children: [
            OutlinedButton.icon(onPressed: () => _download(context, app, t), icon: const Icon(Icons.download), label: const Text('Descargar')),
            OutlinedButton.icon(onPressed: () => _remap(context, app, t), icon: const Icon(Icons.edit_location_alt), label: const Text('Asistente de mapeo')),
            if (!t.isBuiltIn) OutlinedButton.icon(onPressed: () => uploadTemplate(context, app, replacing: t), icon: const Icon(Icons.upload), label: const Text('Subir nueva versión')),
            if (!t.isBuiltIn)
              TextButton.icon(
                onPressed: () async {
                  if (!await confirm(context, 'Eliminar plantilla', '¿Eliminar "${t.name}"? Las minutas ya exportadas no se ven afectadas.', ok: 'Eliminar', destructive: true)) return;
                  final a = app.s.repo.asset(t.assetId);
                  app.s.db.db.execute('DELETE FROM templates WHERE id = ?', [t.id]);
                  if (a != null) {
                    app.s.store.delete(a);
                    app.s.db.db.execute('DELETE FROM audio_assets WHERE id = ?', [a.id]);
                  }
                  app.changed();
                },
                icon: const Icon(Icons.delete_outline),
                label: const Text('Eliminar'),
              ),
          ]),
        ],
      ),
    );
  }

  Future<void> _download(BuildContext context, AppState app, TemplateRecord t) async {
    final bytes = await app.s.store.read(app.s.repo.asset(t.assetId)!);
    await FilePicker.saveFile(fileName: '${t.name}.docx', bytes: bytes, mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
  }

  Future<void> _remap(BuildContext context, AppState app, TemplateRecord t) async {
    final bytes = await app.s.store.read(app.s.repo.asset(t.assetId)!);
    if (!context.mounted) return;
    final mapped = await Navigator.push<Uint8List>(context, MaterialPageRoute(builder: (_) => MappingWizard(bytes: bytes, name: t.name)));
    if (mapped == null || !context.mounted) return;
    await runWithProgress(context, 'Guardando nueva versión…', () => app.s.addTemplate(mapped, name: t.isBuiltIn ? '${t.name} (personalizada)' : t.name, description: t.description, version: t.isBuiltIn ? 1 : t.version + 1));
    app.changed();
  }
}

Future<void> uploadTemplate(BuildContext context, AppState app, {TemplateRecord? replacing}) async {
  final files = await FilePicker.pickFiles(dialogTitle: 'Plantilla Word (.docx)', type: FileType.custom, allowedExtensions: ['docx']);
  if (files.isEmpty || !context.mounted) return;
  final f = files.single;
  Uint8List bytes = await f.readAsBytes();
  TemplateInspection insp;
  try {
    insp = inspectTemplate(bytes);
  } on TemplateError catch (e) {
    if (context.mounted) showMessage(context, e.message, error: true);
    return;
  }
  if (!context.mounted) return;
  if (!insp.isPrepared) {
    final go = await confirm(context, 'Documento sin marcadores', 'El documento no contiene marcadores ni controles de contenido. ¿Abrir el asistente de mapeo para indicar dónde va cada dato?', ok: 'Abrir asistente');
    if (!go || !context.mounted) return;
    final mapped = await Navigator.push<Uint8List>(context, MaterialPageRoute(builder: (_) => MappingWizard(bytes: bytes, name: f.name)));
    if (mapped == null || !context.mounted) return;
    bytes = mapped;
  } else if (insp.missingStandard.isNotEmpty) {
    showMessage(context, 'Aviso: la plantilla no incluye ${insp.missingStandard.join(', ')}.');
  }
  final name = replacing?.name ?? await promptText(context, 'Nombre de la plantilla', initial: f.name.replaceAll(RegExp(r'\.docx$', caseSensitive: false), ''));
  if (name == null || name.trim().isEmpty || !context.mounted) return;
  await runWithProgress(context, 'Validando y guardando plantilla…', () => app.s.addTemplate(bytes, name: name.trim(), description: replacing?.description ?? 'Plantilla cargada por el usuario', version: (replacing?.version ?? 0) + 1));
  app.changed();
}

/// Asistente para documentos sin marcadores: el usuario elige un párrafo y el dato que corresponde.
class MappingWizard extends StatefulWidget {
  const MappingWizard({super.key, required this.bytes, required this.name});
  final Uint8List bytes;
  final String name;
  @override
  State<MappingWizard> createState() => _MappingWizardState();
}

class _MappingWizardState extends State<MappingWizard> {
  late final List<ParagraphInfo> _paras = listParagraphs(widget.bytes);
  final Map<int, (String, MappingMode)> _map = {};

  static String blockSnippet(String b) => '{{#$b}}\n${knownBlocks[b]!.map((f) => '{{$f}}').join(' · ')}\n{{/$b}}';

  @override
  Widget build(BuildContext context) {
    final options = <String, String>{
      for (final e in knownFields.entries) '{{${e.key}}}': e.value,
      for (final b in knownBlocks.keys) blockSnippet(b): 'Lista repetible: $b',
      '{{%diagrama_decisiones}}': 'Imagen: diagrama de decisiones',
      '{{%fotos}}': 'Imágenes: fotos de pizarra o presentación (con epígrafe)',
    };
    return Scaffold(
      appBar: AppBar(title: Text('Mapeo: ${widget.name}'), actions: [
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: FilledButton(
            onPressed: _map.isEmpty
                ? null
                : () {
                    try {
                      final out = applyMappings(widget.bytes, [for (final e in _map.entries) FieldMapping(e.key, e.value.$1, e.value.$2)]);
                      inspectTemplate(out);
                      Navigator.pop(context, out);
                    } on TemplateError catch (e) {
                      showMessage(context, e.message, error: true);
                    }
                  },
            child: Text('Aplicar (${_map.length})'),
          ),
        ),
      ]),
      body: ListView.builder(
        padding: const EdgeInsets.all(12),
        itemCount: _paras.length + 1,
        itemBuilder: (_, i) {
          if (i == 0) {
            return const InfoNote('Toque un párrafo para indicar qué dato de la minuta debe ir allí: reemplazar el texto, agregarlo al final o insertar después (ideal para listas y tablas de tareas).');
          }
          final pinfo = _paras[i - 1];
          final m = _map[pinfo.index];
          return Card(
            color: m != null ? Theme.of(context).colorScheme.primaryContainer : null,
            child: ListTile(
              title: Text(pinfo.text.isEmpty ? '(párrafo vacío)' : pinfo.text, maxLines: 3, overflow: TextOverflow.ellipsis),
              subtitle: Text([if (pinfo.style.isNotEmpty) 'Estilo: ${pinfo.style}', if (pinfo.inTable) 'En tabla', if (m != null) '→ ${options[m.$1] ?? m.$1} (${_modeLabel(m.$2)})'].join(' · ')),
              trailing: m != null ? IconButton(icon: const Icon(Icons.clear), onPressed: () => setState(() => _map.remove(pinfo.index))) : const Icon(Icons.add_circle_outline),
              onTap: () async {
                var sel = options.keys.first;
                var mode = pinfo.text.trim().isEmpty ? MappingMode.replace : MappingMode.append;
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (c) => StatefulBuilder(
                    builder: (c, setS) => AlertDialog(
                      title: const Text('Dato para este párrafo'),
                      content: SizedBox(
                        width: 480,
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          DropdownButtonFormField<String>(
                              initialValue: sel,
                              isExpanded: true,
                              items: [for (final e in options.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                              onChanged: (v) => setS(() => sel = v!)),
                          const SizedBox(height: 8),
                          SegmentedButton<MappingMode>(
                            segments: [for (final m in MappingMode.values) ButtonSegment(value: m, label: Text(_modeLabel(m)))],
                            selected: {mode},
                            onSelectionChanged: (s) => setS(() => mode = s.first),
                          ),
                        ]),
                      ),
                      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Asignar'))],
                    ),
                  ),
                );
                if (ok == true) setState(() => _map[pinfo.index] = (sel, mode));
              },
            ),
          );
        },
      ),
    );
  }

  String _modeLabel(MappingMode m) => switch (m) {
        MappingMode.replace => 'Reemplazar',
        MappingMode.append => 'Agregar al final',
        MappingMode.insertAfter => 'Insertar después',
      };
}
