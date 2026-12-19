import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/model/entities.dart';
import '../app_state.dart';

/// Caché en memoria de fotos descifradas (pocas y sólo mientras la app está abierta;
/// nunca se escriben descifradas en disco).
final _cache = <String, Uint8List>{};

Future<Uint8List?> loadPhotoBytes(BuildContext context, String photoId) async {
  final hit = _cache[photoId];
  if (hit != null) return hit;
  final s = AppScope.read(context).s;
  final ph = s.repo.photo(photoId);
  if (ph == null) return null;
  final bytes = await s.photoBytes(ph);
  if (_cache.length > 24) _cache.remove(_cache.keys.first);
  _cache[photoId] = bytes;
  return bytes;
}

void forgetPhoto(String photoId) => _cache.remove(photoId);

class PhotoThumb extends StatelessWidget {
  const PhotoThumb({super.key, required this.photoId, this.size = 96, this.onTap});
  final String photoId;
  final double size;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Uint8List?>(
      future: loadPhotoBytes(context, photoId),
      builder: (context, snap) {
        final Widget child;
        if (snap.connectionState != ConnectionState.done) {
          child = const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)));
        } else if (snap.data == null) {
          child = const Center(child: Icon(Icons.broken_image_outlined));
        } else {
          child = Image.memory(snap.data!, fit: BoxFit.cover, cacheWidth: (size * 2).round(), semanticLabel: 'Foto de la reunión');
        }
        return InkWell(
          onTap: onTap ?? (snap.data == null ? null : () => showPhoto(context, photoId)),
          child: ClipRRect(borderRadius: BorderRadius.circular(6), child: SizedBox(width: size, height: size, child: ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: child))),
        );
      },
    );
  }
}

Future<void> showPhoto(BuildContext context, String photoId, {MeetingPhoto? photo}) async {
  final bytes = await loadPhotoBytes(context, photoId);
  if (bytes == null || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (c) => Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Flexible(child: InteractiveViewer(maxScale: 6, child: Image.memory(bytes))),
        if (photo != null && photo.caption.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text(photo.caption)),
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cerrar')),
      ]),
    ),
  );
}
