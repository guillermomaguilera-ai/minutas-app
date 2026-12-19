import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:uuid/uuid.dart';

import '../../core/docx/docx_template.dart';
import '../../core/docx/minute_export.dart';
import '../../core/minutes/minute_document.dart';
import '../../core/minutes/minute_editing.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/diagrams.dart';

/// Exportación a Word (.docx) con plantillas. No requiere Microsoft Word.
class ExportTab extends StatefulWidget {
  const ExportTab({super.key, required this.meetingId});
  final String meetingId;
  @override
  State<ExportTab> createState() => _ExportTabState();
}

class _ExportTabState extends State<ExportTab> {
  String? _templateId;
  bool _includeDiagram = true;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final repo = app.s.repo;
    final cur = repo.latestMinute(widget.meetingId);
    if (cur == null) return const EmptyState(icon: Icons.ios_share, text: 'Genere la minuta para poder exportarla.');
    final templates = repo.templates();
    _templateId ??= templates.isNotEmpty ? templates.first.id : null;
    final t = templates.where((t) => t.id == _templateId).firstOrNull;
    final info = t == null ? null : (jsonDecode(t.fieldsJson) as Map).cast<String, Object?>();
    final warnings = <String>[
      if (!cur.isApproved) 'La minuta vigente (v${cur.number}) es un BORRADOR: el documento indicará "Borrador".',
      if (cur.document.items.any((i) => i.needsReview)) 'Hay elementos marcados para revisión.',
      ...((info?['warnings'] as List?)?.cast<String>() ?? const []),
    ];
    final usesImage = ((info?['images'] as List?) ?? const []).contains('diagrama_decisiones');
    return ListView(padding: const EdgeInsets.all(16), children: [
      const SectionTitle('Plantilla'),
      if (templates.isEmpty) const InfoNote('No hay plantillas. Agregue una en la sección Plantillas.'),
      for (final tp in templates)
        RadioListTile<String>(
          value: tp.id,
          groupValue: _templateId,
          onChanged: (v) => setState(() => _templateId = v),
          title: Text('${tp.name}${tp.version > 1 ? ' (v${tp.version})' : ''}'),
          subtitle: Text(tp.description),
        ),
      if (usesImage) SwitchListTile(value: _includeDiagram, onChanged: (v) => setState(() => _includeDiagram = v), title: const Text('Insertar diagrama de decisiones como imagen')),
      for (final w in warnings) InfoNote(w, icon: Icons.warning_amber, warning: true),
      const SizedBox(height: 8),
      Wrap(spacing: 8, runSpacing: 8, children: [
        FilledButton.icon(onPressed: t == null ? null : () => _export(app, t), icon: const Icon(Icons.description), label: const Text('Exportar a Word (.docx)')),
        OutlinedButton.icon(onPressed: () => _preview(cur.document), icon: const Icon(Icons.preview), label: const Text('Vista previa del contenido')),
      ]),
      const InfoNote('La vista previa muestra el contenido, no la paginación final: los saltos de página y el aspecto exacto dependen del programa con que se abra el .docx.'),
      SectionTitle('Exportaciones anteriores'),
      for (final e in app.s.db.query('SELECT * FROM export_jobs WHERE meeting_id = ? ORDER BY created_at DESC LIMIT 10', [widget.meetingId]))
        ListTile(dense: true, leading: const Icon(Icons.history), title: Text(e['output_path'] as String), subtitle: Text(fmtDate(e['created_at'] as int))),
    ]);
  }

  void _preview(MinuteDocument doc) {
    final b = StringBuffer();
    for (final s in doc.sections) {
      b.writeln(s.title.toUpperCase());
      b.writeln(sectionText(doc, s));
      b.writeln();
    }
    showDialog<void>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Vista previa (sin paginación)'),
        content: SizedBox(width: 640, child: SingleChildScrollView(child: SelectableText(b.toString()))),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cerrar'))],
      ),
    );
  }

  Future<void> _export(AppState app, TemplateRecord t) async {
    final repo = app.s.repo;
    final cur = repo.latestMinute(widget.meetingId)!;
    final result = await runWithProgress(context, 'Generando documento…', () async {
      final asset = repo.asset(t.assetId)!;
      final bytes = await app.s.store.read(asset);
      final images = <String, ImageData>{};
      if (_includeDiagram) {
        final png = await renderDecisionDiagramPng(cur.document);
        if (png != null) images['diagrama_decisiones'] = png;
      }
      final participants = [
        for (final p in repo.participants(widget.meetingId)) {'nombre': p.displayName, 'organizacion': p.organization, 'cargo': p.role},
      ];
      final photos = <ImageData>[];
      for (final i in cur.document.ofType(ItemType.image)) {
        final ph = i.attachmentId == null ? null : repo.photo(i.attachmentId!);
        if (ph == null) continue;
        final bytes = await app.s.photoBytes(ph);
        photos.add(ImageData(bytes, ph.width, ph.height, maxWidthCm: 15, extension: 'jpeg', caption: '${i.text}${ph.atMs != null && !i.text.contains(formatMs(ph.atMs!)) ? ' (minuto ${formatMs(ph.atMs!)})' : ''}'));
      }
      final data = minuteToTemplateData(cur.document, versionNumber: cur.number, approved: cur.isApproved, participants: participants, images: images, photos: photos);
      final r = DocxTemplateEngine().render(bytes, data);
      inspectTemplate(r.bytes); // valida que el resultado sea un paquete DOCX bien formado
      return r;
    });
    if (result == null || !mounted) return;
    final m = repo.meeting(widget.meetingId)!;
    final name = '${m.title.replaceAll(RegExp(r'[^\w\- áéíóúÁÉÍÓÚñÑ]'), '_')} - minuta v${cur.number}.docx';
    final uri = await FilePicker.saveFile(fileName: name, bytes: result.bytes, mimeType: 'application/vnd.openxmlformats-officedocument.wordprocessingml.document');
    if (uri == null) return;
    repo.addExportJob(ExportJobRecord(id: const Uuid().v4(), meetingId: widget.meetingId, minuteVersionId: cur.id, templateId: t.id, outputPath: uri.toString(), warningsJson: jsonEncode(result.warnings)));
    app.changed();
    if (!mounted) return;
    showMessage(context, result.warnings.isEmpty ? 'Documento exportado.' : 'Documento exportado con ${result.warnings.length} advertencia(s): ${result.warnings.join(' ')}');
  }
}
