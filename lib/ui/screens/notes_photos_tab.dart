import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pasteboard/pasteboard.dart';
import 'package:uuid/uuid.dart';

import '../../core/minutes/minutes_engine.dart';
import '../../core/model/entities.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/meeting_audio.dart';
import '../widgets/photo_view.dart';

/// Notas propias y fotos (pizarra, presentación, capturas) de una reunión.
class NotesPhotosTab extends StatelessWidget {
  const NotesPhotosTab({super.key, required this.meetingId, required this.audio});
  final String meetingId;
  final MeetingAudio audio;

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final repo = app.s.repo;
    final notes = repo.markers(meetingId);
    final photos = repo.photos(meetingId);
    return ListView(padding: const EdgeInsets.all(12), children: [
      const InfoNote('Las notas y fotos quedan cifradas en este dispositivo y ancladas al minuto de la grabación. Al generar la minuta, '
          'las notas se amplían con lo dicho en ese momento (con la IA local, si está instalada) y las fotos se incluyen en la minuta y en el documento Word.'),
      Row(children: [
        const Expanded(child: SectionTitle('Notas propias')),
        TextButton.icon(onPressed: () => editNoteDialog(context, meetingId), icon: const Icon(Icons.add), label: const Text('Agregar nota')),
      ]),
      if (notes.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Sin notas. Durante la grabación puede escribirlas con el botón "Nota".')),
      for (final n in notes)
        Card(
          child: ListTile(
            leading: CircleAvatar(child: Text(fmtClock(n.atMs), style: const TextStyle(fontSize: 10))),
            title: Text(n.note.isEmpty ? n.label : n.note),
            subtitle: n.note.isEmpty ? const Text('Marcador sin texto') : Text(n.label),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              if (audio.hasAudio) IconButton(tooltip: 'Escuchar ese momento', icon: const Icon(Icons.play_arrow), onPressed: () => audio.playFrom((n.atMs - 5000).clamp(0, 1 << 31), untilMs: n.atMs + 25000)),
              IconButton(tooltip: 'Editar', icon: const Icon(Icons.edit_outlined), onPressed: () => editNoteDialog(context, meetingId, existing: n)),
              IconButton(
                tooltip: 'Eliminar',
                icon: const Icon(Icons.delete_outline),
                onPressed: () async {
                  if (!await confirm(context, 'Eliminar nota', '¿Eliminar esta nota? La minuta ya generada no cambia hasta que la regenere.', ok: 'Eliminar', destructive: true)) return;
                  repo.deleteMarker(n.id);
                  app.changed();
                },
              ),
            ]),
          ),
        ),
      const SizedBox(height: 12),
      Row(children: [
        const Expanded(child: SectionTitle('Fotos de pizarra o presentación')),
        PhotoAddButton(meetingId: meetingId),
      ]),
      if (photos.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Sin fotos.')),
      Wrap(spacing: 10, runSpacing: 10, children: [
        for (final ph in photos)
          SizedBox(
            width: 180,
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                PhotoThumb(photoId: ph.id, size: 180, onTap: () => showPhoto(context, ph.id, photo: ph)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 6, 8, 0),
                  child: Text(ph.caption.isEmpty ? '(sin epígrafe)' : ph.caption, maxLines: 2, overflow: TextOverflow.ellipsis),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(ph.atMs == null ? 'Sin minuto asignado' : 'Minuto ${fmtClock(ph.atMs!)}', style: Theme.of(context).textTheme.bodySmall),
                ),
                Row(children: [
                  IconButton(tooltip: 'Editar epígrafe y minuto', icon: const Icon(Icons.edit_outlined, size: 20), onPressed: () => _editPhoto(context, ph)),
                  IconButton(
                    tooltip: 'Eliminar foto',
                    icon: const Icon(Icons.delete_outline, size: 20),
                    onPressed: () async {
                      if (!await confirm(context, 'Eliminar foto', 'Se borra la foto cifrada de este dispositivo.', ok: 'Eliminar', destructive: true)) return;
                      app.s.deletePhoto(ph.id);
                      forgetPhoto(ph.id);
                      app.changed();
                    },
                  ),
                ]),
              ]),
            ),
          ),
      ]),
    ]);
  }

  Future<void> _editPhoto(BuildContext context, MeetingPhoto ph) async {
    final app = AppScope.read(context);
    final cap = TextEditingController(text: ph.caption);
    final at = TextEditingController(text: ph.atMs == null ? '' : fmtClock(ph.atMs!));
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Foto'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: cap, decoration: const InputDecoration(labelText: 'Epígrafe (qué muestra)')),
          TextField(controller: at, decoration: const InputDecoration(labelText: 'Minuto de la reunión (mm:ss, opcional)')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Guardar'))],
      ),
    );
    if (ok != true) return;
    ph.caption = cap.text.trim();
    ph.atMs = parseClock(at.text);
    app.s.repo.updatePhoto(ph);
    app.changed();
  }
}

/// "mm:ss" o "h:mm:ss" → milisegundos (null si está vacío o es inválido).
int? parseClock(String s) {
  final parts = s.trim().split(':').map(int.tryParse).toList();
  if (s.trim().isEmpty || parts.any((p) => p == null)) return null;
  var total = 0;
  for (final p in parts) {
    total = total * 60 + p!;
  }
  return total * 1000;
}

Future<void> editNoteDialog(BuildContext context, String meetingId, {Marker? existing, int? atMs}) async {
  final app = AppScope.read(context);
  final text = TextEditingController(text: existing?.note ?? '');
  final at = TextEditingController(text: existing != null ? fmtClock(existing.atMs) : (atMs != null ? fmtClock(atMs) : ''));
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(existing == null ? 'Nueva nota' : 'Editar nota'),
      content: SizedBox(
        width: 480,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: text, autofocus: true, minLines: 2, maxLines: 6, decoration: const InputDecoration(labelText: 'Nota', hintText: 'p. ej. "ojo con el plazo de los inversores"')),
          if (existing == null) TextField(controller: at, decoration: const InputDecoration(labelText: 'Minuto de la reunión (mm:ss)', hintText: '00:00')),
        ]),
      ),
      actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancelar')), FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Guardar'))],
    ),
  );
  if (ok != true || text.text.trim().isEmpty) return;
  if (existing != null) {
    app.s.repo.updateMarkerNote(existing.id, text.text.trim());
  } else {
    app.s.repo.addMarker(Marker(id: const Uuid().v4(), meetingId: meetingId, atMs: parseClock(at.text) ?? 0, label: 'Nota', note: text.text.trim()));
  }
  app.changed();
}

/// Botón para agregar fotos: cámara (Android), galería o archivo, y portapapeles (capturas en Windows).
class PhotoAddButton extends StatelessWidget {
  const PhotoAddButton({super.key, required this.meetingId, this.atMs, this.compact = false});
  final String meetingId;

  /// Minuto de la grabación en curso (si se agrega durante la grabación).
  final int Function()? atMs;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      tooltip: 'Agregar foto',
      onSelected: (v) => _add(context, v),
      itemBuilder: (_) => [
        if (Platform.isAndroid || Platform.isIOS) const PopupMenuItem(value: 'camera', child: ListTile(leading: Icon(Icons.photo_camera), title: Text('Tomar foto'))),
        if (Platform.isWindows || Platform.isMacOS || Platform.isLinux)
          const PopupMenuItem(value: 'clipboard', child: ListTile(leading: Icon(Icons.content_paste), title: Text('Pegar captura (Win + Shift + S)'))),
        const PopupMenuItem(value: 'file', child: ListTile(leading: Icon(Icons.image_outlined), title: Text('Elegir imagen'))),
      ],
      child: compact
          ? const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.add_a_photo))
          : const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.add_a_photo), SizedBox(width: 6), Text('Agregar foto')]),
            ),
    );
  }

  Future<void> _add(BuildContext context, String how) async {
    final app = AppScope.read(context);
    final when = atMs?.call();
    Uint8List? bytes;
    var source = how;
    try {
      switch (how) {
        case 'camera':
          final x = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 2400, imageQuality: 90);
          bytes = await x?.readAsBytes();
        case 'clipboard':
          bytes = await Pasteboard.image;
          if (bytes == null && context.mounted) {
            showMessage(context, 'No hay una imagen en el portapapeles. Use Win + Shift + S para capturar una parte de la pantalla y vuelva a intentar.', error: true);
            return;
          }
        default:
          source = 'file';
          if (Platform.isAndroid || Platform.isIOS) {
            final x = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 2400, imageQuality: 90);
            bytes = await x?.readAsBytes();
          } else {
            final files = await FilePicker.pickFiles(dialogTitle: 'Imagen (JPEG, PNG)', type: FileType.image);
            if (files.isNotEmpty) bytes = await files.single.readAsBytes();
          }
      }
    } catch (e) {
      if (context.mounted) showMessage(context, 'No se pudo obtener la imagen: $e', error: true);
      return;
    }
    if (bytes == null || !context.mounted) return;
    final data = bytes;
    final ph = await runWithProgress(context, 'Guardando foto cifrada…', () => app.s.addPhoto(meetingId, data, atMs: when, source: source));
    if (ph == null) return;
    app.changed();
    if (context.mounted) showMessage(context, when == null ? 'Foto agregada.' : 'Foto agregada en el minuto ${fmtClock(when)}.');
  }
}
