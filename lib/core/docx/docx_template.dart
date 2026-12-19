// Motor de plantillas DOCX sin Microsoft Word ni COM. Opera directamente sobre el
// paquete OOXML (zip + XML). Nunca modifica el archivo original: siempre produce
// un documento nuevo. Sintaxis documentada en docs/PLANTILLAS.md:
//
//   {{campo}}                  campo simple (titulo, fecha, lugar, objetivo...)
//   {{#bloque}} ... {{/bloque}} párrafos repetidos por cada elemento del bloque
//   fila de tabla con {{#bloque}} en una celda y {{/bloque}} en la misma fila:
//                              la fila se repite por cada elemento
//   {{%imagen}}                párrafo reemplazado por una imagen (diagramas) o por
//                              una lista de imágenes con epígrafe ({{%fotos}})
//   Control de contenido con etiqueta "minuta:campo": se rellena su contenido.
//
// Dentro de un bloque, {{campo}} se busca primero en el elemento y luego en los
// campos generales.

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

const wNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
const _maxTemplateBytes = 50 * 1024 * 1024;
final _tagRe = RegExp(r'\{\{\s*([#/%]?)\s*([a-zA-Z0-9_.áéíóúñÁÉÍÓÚÑ]+)\s*\}\}');

class TemplateError implements Exception {
  TemplateError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Campos y bloques admitidos (para validación y asistente de mapeo).
const knownFields = {
  'titulo': 'Título de la reunión',
  'fecha': 'Fecha',
  'hora': 'Hora',
  'lugar': 'Lugar',
  'objetivo': 'Objetivo',
  'asistentes': 'Asistentes (lista en una línea)',
  'resumen': 'Resumen',
  'contexto_manual': 'Contexto aportado manualmente',
  'version_minuta': 'Versión de la minuta',
  'estado_minuta': 'Estado (borrador/aprobada)',
  'generado_por': 'Motor que generó la minuta',
};

const knownBlocks = {
  'participantes': ['nombre', 'organizacion', 'cargo'],
  'temas': ['titulo', 'aportes', 'conclusiones', 'inicio'],
  'aportes': ['participante', 'texto', 'tema', 'minuto'],
  'conclusiones': ['texto', 'origen', 'minuto'],
  'decisiones': ['texto', 'minuto', 'participante', 'revision'],
  'tareas': ['descripcion', 'responsable', 'plazo', 'plazo_original', 'estado', 'minuto'],
  'pendientes': ['texto', 'tipo', 'minuto'],
  'riesgos': ['texto', 'tipo', 'minuto'],
  'propuestas': ['texto', 'participante', 'minuto'],
  'desacuerdos': ['texto', 'participante', 'minuto'],
  'notas': ['texto', 'ampliacion', 'minuto'],
};

class TemplateData {
  TemplateData({this.fields = const {}, this.blocks = const {}, this.images = const {}, this.imageLists = const {}});
  final Map<String, String> fields;
  final Map<String, List<Map<String, String>>> blocks;

  /// Imágenes por nombre (p. ej. 'diagrama_decisiones').
  final Map<String, ImageData> images;

  /// Listas de imágenes con epígrafe (p. ej. 'fotos'): el párrafo {{%fotos}} se
  /// reemplaza por una imagen y su epígrafe por cada elemento.
  final Map<String, List<ImageData>> imageLists;
}

class ImageData {
  ImageData(this.png, this.widthPx, this.heightPx, {this.maxWidthCm = 16, this.extension = 'png', this.caption = ''});

  /// Bytes de la imagen (PNG o JPEG según [extension]).
  final Uint8List png;
  final int widthPx;
  final int heightPx;
  final double maxWidthCm;

  /// 'png' | 'jpeg'
  final String extension;
  final String caption;
}

class TemplateInspection {
  TemplateInspection({required this.fields, required this.blocks, required this.images, required this.contentControls, required this.warnings, required this.parts});
  final Set<String> fields;
  final Set<String> blocks;
  final Set<String> images;
  final Set<String> contentControls;
  final List<String> warnings;
  final List<String> parts;

  bool get isPrepared => fields.isNotEmpty || blocks.isNotEmpty || contentControls.isNotEmpty || images.isNotEmpty;

  /// Campos estándar ausentes en la plantilla (informativo).
  List<String> get missingStandard => [
        for (final f in ['titulo', 'fecha', 'lugar', 'objetivo', 'asistentes', 'resumen'])
          if (!fields.contains(f) && !contentControls.contains(f)) f,
        for (final b in ['temas', 'conclusiones', 'decisiones', 'tareas'])
          if (!blocks.contains(b)) b,
      ];
}

class RenderResult {
  RenderResult(this.bytes, this.warnings);
  final Uint8List bytes;
  final List<String> warnings;
}

Archive _openPackage(Uint8List bytes) {
  if (bytes.length > _maxTemplateBytes) throw TemplateError('La plantilla supera el tamaño máximo admitido (50 MB).');
  if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
    if (bytes.length > 8 && bytes[0] == 0xD0 && bytes[1] == 0xCF) {
      throw TemplateError('Formato .doc (Word 97-2003) no admitido. Guarde el archivo como .docx.');
    }
    throw TemplateError('El archivo no es un documento DOCX válido.');
  }
  final Archive a;
  try {
    a = ZipDecoder().decodeBytes(bytes);
  } on Object {
    throw TemplateError('El archivo DOCX está dañado (no se pudo abrir el paquete).');
  }
  final names = a.files.map((f) => f.name).toSet();
  if (!names.contains('word/document.xml') || !names.contains('[Content_Types].xml')) {
    throw TemplateError('El paquete no contiene un documento de Word.');
  }
  for (final n in names) {
    if (n.contains('..') || n.startsWith('/')) throw TemplateError('Ruta no válida dentro del paquete: $n');
  }
  final ct = utf8.decode(a.findFile('[Content_Types].xml')!.content);
  if (names.any((n) => n.toLowerCase().endsWith('vbaproject.bin')) || ct.contains('macroEnabled')) {
    throw TemplateError('La plantilla contiene macros (.docm). Por seguridad no se admiten; guárdela como .docx sin macros.');
  }
  var total = 0;
  for (final f in a.files) {
    total += f.size;
  }
  if (total > 200 * 1024 * 1024) throw TemplateError('El contenido descomprimido es demasiado grande.');
  return a;
}

Iterable<String> _xmlParts(Archive a) => a.files
    .map((f) => f.name)
    .where((n) => n == 'word/document.xml' || RegExp(r'^word/(header|footer)\d*\.xml$').hasMatch(n));

/// Compara por nombre local y espacio de nombres; los elementos creados en memoria
/// pueden no resolver aún su URI, por eso se acepta también el prefijo "w".
bool _isW(XmlElement e, String local) => e.name.local == local && (e.name.namespaceUri == wNs || e.name.prefix == 'w');

Iterable<XmlElement> _wDesc(XmlNode e, String local) => e.descendants.whereType<XmlElement>().where((x) => _isW(x, local));
Iterable<XmlElement> _wKids(XmlNode e, String local) => e.children.whereType<XmlElement>().where((x) => _isW(x, local));

extension _WordXml on XmlNode {
  Iterable<XmlElement> wDescX(String local) => _wDesc(this, local);
  Iterable<XmlElement> wKidsX(String local) => _wKids(this, local);
}

String _paragraphText(XmlElement p) => _wDesc(p, 't').map((e) => e.innerText).join();

TemplateInspection inspectTemplate(Uint8List bytes) {
  final a = _openPackage(bytes);
  final fields = <String>{}, blocks = <String>{}, images = <String>{}, cc = <String>{};
  final warnings = <String>[];
  final parts = _xmlParts(a).toList();
  for (final part in parts) {
    final doc = XmlDocument.parse(utf8.decode(a.findFile(part)!.content));
    for (final p in doc.wDescX('p')) {
      for (final m in _tagRe.allMatches(_paragraphText(p))) {
        final kind = m.group(1)!, name = m.group(2)!;
        switch (kind) {
          case '#':
            blocks.add(name);
            if (!knownBlocks.containsKey(name)) warnings.add('Bloque desconocido "{{#$name}}" en $part: se eliminará.');
          case '%':
            images.add(name);
          case '/':
            break;
          default:
            if (!name.contains('.')) fields.add(name);
        }
      }
    }
    for (final sdt in doc.findAllElements('sdt', namespace: wNs)) {
      final tag = sdt.findAllElements('tag', namespace: wNs).firstOrNull?.getAttribute('val', namespace: wNs);
      if (tag != null && tag.startsWith('minuta:')) cc.add(tag.substring(7));
    }
  }
  final allBlockFields = knownBlocks.values.expand((v) => v).toSet();
  for (final f in fields) {
    if (!knownFields.containsKey(f) && !allBlockFields.contains(f)) warnings.add('Campo desconocido "{{$f}}": quedará vacío.');
  }
  if (a.files.any((f) => f.name.startsWith('word/embeddings/'))) warnings.add('La plantilla contiene objetos incrustados: se conservan sin modificar.');
  if (a.files.any((f) => f.name == 'word/glossary/document.xml')) warnings.add('La plantilla tiene bloques de creación rápida: no se procesan.');
  return TemplateInspection(fields: fields, blocks: blocks, images: images, contentControls: cc, warnings: warnings, parts: parts);
}

class DocxTemplateEngine {
  RenderResult render(Uint8List templateBytes, TemplateData data) {
    final a = _openPackage(templateBytes);
    final warnings = <String>[];
    final out = Archive();
    final newMedia = <String, Uint8List>{};
    final relsToAdd = <String, List<(String id, String target)>>{};
    var imgCounter = 0;

    for (final f in a.files) {
      if (!_xmlParts(a).contains(f.name)) continue;
    }
    final processed = <String, String>{};
    for (final part in _xmlParts(a)) {
      final doc = XmlDocument.parse(utf8.decode(a.findFile(part)!.content));
      final body = doc.rootElement;
      // 1) Unificar ejecuciones en párrafos con marcadores divididos.
      for (final p in body.wDescX('p').toList()) {
        if (_paragraphText(p).contains('{{')) _mergeRuns(p);
      }
      // 2) Filas de tabla repetibles.
      for (final tr in body.wDescX('tr').toList()) {
        final text = tr.wDescX('p').map(_paragraphText).join('\n');
        final open = RegExp(r'\{\{\s*#\s*([a-zA-Z0-9_]+)\s*\}\}').firstMatch(text);
        if (open == null) continue;
        final name = open.group(1)!;
        final items = data.blocks[name] ?? const [];
        final parent = tr.parent!;
        final idx = parent.children.indexOf(tr);
        for (var i = items.length - 1; i >= 0; i--) {
          final copy = tr.copy();
          for (final p in copy.wDescX('p')) {
            _replaceInRuns(p, (tag, kind, key) => kind == '#' || kind == '/' ? '' : _lookup(key, items[i], data.fields, warnings));
          }
          parent.children.insert(idx + 1, copy);
        }
        if (items.isEmpty) {
          // Fila vacía explícita para que la tabla no quede sin cuerpo.
          final copy = tr.copy();
          var first = true;
          for (final p in copy.wDescX('p')) {
            _replaceInParagraph(p, (tag, kind, key) => kind == '#' || kind == '/' ? '' : (first ? (first = false, 'Sin elementos registrados').$2 : ''));
          }
          parent.children.insert(idx + 1, copy);
        }
        parent.children.remove(tr);
      }
      // 3) Bloques de párrafos.
      _expandParagraphBlocks(body, data, warnings);
      // 4) Imágenes.
      for (final p in body.wDescX('p').toList()) {
        final m = RegExp(r'\{\{\s*%\s*([a-zA-Z0-9_]+)\s*\}\}').firstMatch(_paragraphText(p));
        if (m == null) continue;
        final list = data.imageLists[m.group(1)!];
        if (list != null) {
          if (list.isEmpty) {
            _setParagraphText(p, 'Sin imágenes registradas.');
            continue;
          }
          var at = p.parent!.children.indexOf(p);
          for (final im in list) {
            imgCounter++;
            final rid = 'rIdMinutaImg$imgCounter';
            final media = 'media/minuta_img$imgCounter.${im.extension == 'jpeg' ? 'jpeg' : 'png'}';
            newMedia['word/$media'] = im.png;
            relsToAdd.putIfAbsent(part, () => []).add((rid, media));
            final pic = p.copy();
            _replaceWithImage(pic, rid, im, imgCounter);
            p.parent!.children.insert(at++, pic);
            if (im.caption.isNotEmpty) {
              final cap = p.copy();
              _setParagraphText(cap, im.caption);
              p.parent!.children.insert(at++, cap);
            }
          }
          p.parent!.children.remove(p);
          continue;
        }
        final img = data.images[m.group(1)!];
        if (img == null) {
          _setParagraphText(p, '');
          warnings.add('No hay imagen para "{{%${m.group(1)}}}": se dejó vacío.');
          continue;
        }
        imgCounter++;
        final rid = 'rIdMinutaImg$imgCounter';
        final media = 'media/minuta_img$imgCounter.${img.extension == 'jpeg' ? 'jpeg' : 'png'}';
        newMedia['word/$media'] = img.png;
        relsToAdd.putIfAbsent(part, () => []).add((rid, media));
        _replaceWithImage(p, rid, img, imgCounter);
      }
      // 5) Campos simples restantes.
      for (final p in body.wDescX('p').toList()) {
        _replaceInRuns(p, (tag, kind, key) => kind.isEmpty ? _lookup(key, const {}, data.fields, warnings) : '');
      }
      // 6) Controles de contenido.
      for (final sdt in body.findAllElements('sdt', namespace: wNs).toList()) {
        final tag = sdt.findAllElements('tag', namespace: wNs).firstOrNull?.getAttribute('val', namespace: wNs);
        if (tag == null || !tag.startsWith('minuta:')) continue;
        final key = tag.substring(7);
        final value = data.fields[key];
        if (value == null) {
          warnings.add('Control de contenido "$key" sin dato.');
          continue;
        }
        final content = sdt.findElements('sdtContent', namespace: wNs).firstOrNull;
        if (content == null) continue;
        final ps = content.wDescX('p').toList();
        if (ps.isNotEmpty) {
          _setParagraphText(ps.first, value);
          for (final extra in ps.skip(1)) {
            extra.parent?.children.remove(extra);
          }
        } else {
          final rs = content.wDescX('r').toList();
          if (rs.isNotEmpty) {
            _setRunText(rs.first, value);
            for (final extra in rs.skip(1)) {
              extra.parent?.children.remove(extra);
            }
          }
        }
        // Quitar el estado "texto de marcador de posición".
        for (final ph in sdt.findAllElements('showingPlcHdr', namespace: wNs).toList()) {
          ph.parent?.children.remove(ph);
        }
      }
      processed[part] = doc.toXmlString();
    }

    // Copiar el paquete, reemplazando partes procesadas y agregando imágenes/relaciones.
    for (final f in a.files) {
      if (!f.isFile) continue;
      Uint8List content = f.content;
      if (processed.containsKey(f.name)) {
        content = Uint8List.fromList(utf8.encode(processed[f.name]!));
      } else if (f.name == '[Content_Types].xml' && newMedia.isNotEmpty) {
        content = Uint8List.fromList(utf8.encode(_ensurePngContentType(utf8.decode(content))));
      } else {
        final relsFor = relsToAdd.keys.firstWhere((part) => f.name == _relsPath(part), orElse: () => '');
        if (relsFor.isNotEmpty) {
          content = Uint8List.fromList(utf8.encode(_addRels(utf8.decode(content), relsToAdd.remove(relsFor)!)));
        }
      }
      out.addFile(ArchiveFile(f.name, content.length, content));
    }
    // Partes sin archivo de relaciones previo.
    relsToAdd.forEach((part, rels) {
      const empty = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"></Relationships>';
      final c = utf8.encode(_addRels(empty, rels));
      out.addFile(ArchiveFile(_relsPath(part), c.length, c));
    });
    newMedia.forEach((name, bytes) => out.addFile(ArchiveFile(name, bytes.length, bytes)));
    final encoded = ZipEncoder().encode(out);
    return RenderResult(Uint8List.fromList(encoded), warnings.toSet().toList());
  }

  String _relsPath(String part) {
    final i = part.lastIndexOf('/');
    return '${part.substring(0, i)}/_rels/${part.substring(i + 1)}.rels';
  }

  String _ensurePngContentType(String xml) {
    var out = xml;
    if (!out.contains('Extension="png"')) out = out.replaceFirst('</Types>', '<Default Extension="png" ContentType="image/png"/></Types>');
    if (!out.contains('Extension="jpeg"')) out = out.replaceFirst('</Types>', '<Default Extension="jpeg" ContentType="image/jpeg"/></Types>');
    return out;
  }

  String _addRels(String xml, List<(String, String)> rels) {
    final add = rels.map((r) => '<Relationship Id="${r.$1}" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="${r.$2}"/>').join();
    return xml.replaceFirst('</Relationships>', '$add</Relationships>');
  }

  String _lookup(String key, Map<String, String> item, Map<String, String> fields, List<String> warnings) {
    final k = key.startsWith('.') ? key.substring(1) : key;
    final v = item[k] ?? fields[k];
    if (v == null) {
      warnings.add('Campo "{{$k}}" sin dato: quedó vacío.');
      return '';
    }
    return v;
  }

  /// Une SÓLO las ejecuciones que contienen partes de un mismo marcador, para no
  /// perder el formato del resto del párrafo (p. ej. una etiqueta en negrita).
  void _mergeRuns(XmlElement p) {
    final runs = _wKids(p, 'r').where((r) => r.wKidsX('t').isNotEmpty).toList();
    if (runs.length <= 1) return;
    final texts = runs.map((r) => r.wKidsX('t').map((t) => t.innerText).join()).toList();
    final full = texts.join();
    final starts = <int>[];
    var acc = 0;
    for (final t in texts) {
      starts.add(acc);
      acc += t.length;
    }
    int runAt(int offset) {
      for (var i = starts.length - 1; i >= 0; i--) {
        if (offset >= starts[i]) return i;
      }
      return 0;
    }

    // Grupos de ejecuciones a fusionar [a..b].
    final groups = <(int, int)>[];
    for (final m in RegExp(r'\{\{.*?\}\}').allMatches(full)) {
      final a = runAt(m.start), b = runAt(m.end - 1);
      if (a == b) continue;
      if (groups.isNotEmpty && groups.last.$2 >= a) {
        groups[groups.length - 1] = (groups.last.$1, b > groups.last.$2 ? b : groups.last.$2);
      } else {
        groups.add((a, b));
      }
    }
    for (final (a, b) in groups.reversed) {
      _setRunText(runs[a], texts.sublist(a, b + 1).join());
      for (var i = a + 1; i <= b; i++) {
        runs[i].parent?.children.remove(runs[i]);
      }
    }
  }

  /// Reemplaza marcadores ejecución por ejecución (tras [_mergeRuns]) para conservar formatos.
  void _replaceInRuns(XmlElement p, String Function(String tag, String kind, String key) value) {
    for (final r in _wDesc(p, 'r').toList()) {
      final ts = r.wKidsX('t').toList();
      if (ts.isEmpty) continue;
      final text = ts.map((t) => t.innerText).join();
      if (!text.contains('{{')) continue;
      _setRunText(r, text.replaceAllMapped(_tagRe, (m) => value(m.group(0)!, m.group(1)!, m.group(2)!)));
    }
  }

  void _replaceInParagraph(XmlElement p, String Function(String tag, String kind, String key) value) {
    final text = _paragraphText(p);
    if (!text.contains('{{')) return;
    final replaced = text.replaceAllMapped(_tagRe, (m) => value(m.group(0)!, m.group(1)!, m.group(2)!));
    _setParagraphText(p, replaced);
  }

  void _setParagraphText(XmlElement p, String text) {
    final runs = p.wDescX('r').where((r) => r.wKidsX('t').isNotEmpty).toList();
    if (runs.isEmpty) {
      final r = XmlElement(XmlName('w:r'));
      p.children.add(r);
      _setRunText(r, text);
      return;
    }
    _setRunText(runs.first, text);
    for (final r in runs.skip(1)) {
      for (final t in r.wKidsX('t').toList()) {
        r.children.remove(t);
      }
    }
  }

  /// Escribe texto en una ejecución, convirtiendo saltos de línea en <w:br/>.
  void _setRunText(XmlElement r, String text) {
    r.children.removeWhere((c) => c is XmlElement && (c.name.local == 't' || c.name.local == 'br' || c.name.local == 'tab'));
    final lines = text.split('\n');
    for (var i = 0; i < lines.length; i++) {
      if (i > 0) r.children.add(XmlElement(XmlName('w:br')));
      r.children.add(XmlElement(XmlName('w:t'), [XmlAttribute(XmlName('xml:space'), 'preserve')], [XmlText(lines[i])]));
    }
  }

  void _expandParagraphBlocks(XmlElement root, TemplateData data, List<String> warnings) {
    // Procesar por contenedores (cuerpo, celdas) para conservar el orden.
    final containers = [root, ...root.descendants.whereType<XmlElement>().where((e) => e.namespaceUri == wNs && (e.localName == 'body' || e.localName == 'tc' || e.localName == 'hdr' || e.localName == 'ftr'))];
    for (final c in containers) {
      var changed = true;
      while (changed) {
        changed = false;
        final kids = c.children.whereType<XmlElement>().toList();
        for (var i = 0; i < kids.length; i++) {
          final k = kids[i];
          if (!(k.localName == 'p' && k.namespaceUri == wNs)) continue;
          final m = RegExp(r'^\s*\{\{\s*#\s*([a-zA-Z0-9_]+)\s*\}\}\s*$').firstMatch(_paragraphText(k));
          if (m == null) continue;
          final name = m.group(1)!;
          final endIdx = kids.indexWhere((e) => e.localName == 'p' && RegExp(r'^\s*\{\{\s*/\s*' + name + r'\s*\}\}\s*$').hasMatch(_paragraphText(e)), i + 1);
          if (endIdx < 0) {
            warnings.add('Bloque "{{#$name}}" sin cierre "{{/$name}}".');
            _setParagraphText(k, '');
            continue;
          }
          final inner = kids.sublist(i + 1, endIdx);
          final items = data.blocks[name] ?? const [];
          final insertAt = c.children.indexOf(k);
          for (final e in [k, ...inner, kids[endIdx]]) {
            c.children.remove(e);
          }
          var pos = insertAt;
          if (items.isEmpty && inner.isNotEmpty) {
            final ph = inner.first.copy();
            _setParagraphText(ph, 'Sin elementos registrados.');
            c.children.insert(pos++, ph);
          }
          for (final item in items) {
            for (final e in inner) {
              final copy = e.copy();
              for (final p in [if (copy.localName == 'p') copy, ...copy.wDescX('p')]) {
                _replaceInRuns(p, (tag, kind, key) => kind.isEmpty ? _lookup(key, item, data.fields, warnings) : '');
              }
              c.children.insert(pos++, copy);
            }
          }
          changed = true;
          break;
        }
      }
    }
  }

  String _xmlAttr(String s) => s.replaceAll('&', '&amp;').replaceAll('"', '&quot;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  void _replaceWithImage(XmlElement p, String rid, ImageData img, int n) {
    final maxEmu = (img.maxWidthCm * 360000).round();
    var cx = img.widthPx * 9525; // 96 ppp
    var cy = img.heightPx * 9525;
    if (cx > maxEmu) {
      cy = (cy * maxEmu / cx).round();
      cx = maxEmu;
    }
    for (final r in p.wDescX('r').toList()) {
      r.parent!.children.remove(r);
    }
    final drawing = XmlDocument.parse('''
<w:r xmlns:w="$wNs" xmlns:wp="http://schemas.openxmlformats.org/drawingml/2006/wordprocessingDrawing" xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:pic="http://schemas.openxmlformats.org/drawingml/2006/picture" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
<w:drawing><wp:inline distT="0" distB="0" distL="0" distR="0"><wp:extent cx="$cx" cy="$cy"/><wp:docPr id="${9000 + n}" name="Imagen $n" descr="${_xmlAttr(img.caption.isEmpty ? 'Imagen de la minuta' : img.caption)}"/>
<a:graphic><a:graphicData uri="http://schemas.openxmlformats.org/drawingml/2006/picture"><pic:pic><pic:nvPicPr><pic:cNvPr id="${9000 + n}" name="imagen$n.${img.extension}"/><pic:cNvPicPr/></pic:nvPicPr>
<pic:blipFill><a:blip r:embed="$rid"/><a:stretch><a:fillRect/></a:stretch></pic:blipFill><pic:spPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="$cx" cy="$cy"/></a:xfrm><a:prstGeom prst="rect"><a:avLst/></a:prstGeom></pic:spPr></pic:pic></a:graphicData></a:graphic></wp:inline></w:drawing></w:r>''').rootElement.copy();
    p.children.add(drawing);
  }
}

/// Asistente de mapeo para documentos sin preparar: lista los párrafos y genera
/// una COPIA preparada insertando marcadores donde el usuario indique.
class ParagraphInfo {
  ParagraphInfo(this.index, this.text, this.style, this.inTable);
  final int index;
  final String text;
  final String style;
  final bool inTable;
}

List<ParagraphInfo> listParagraphs(Uint8List bytes) {
  final a = _openPackage(bytes);
  final doc = XmlDocument.parse(utf8.decode(a.findFile('word/document.xml')!.content));
  var i = 0;
  return doc.wDescX('p').map((p) {
    final style = p.findAllElements('pStyle', namespace: wNs).firstOrNull?.getAttribute('val', namespace: wNs) ?? '';
    final inTable = p.ancestors.whereType<XmlElement>().any((e) => e.localName == 'tc');
    return ParagraphInfo(i++, _paragraphText(p), style, inTable);
  }).toList();
}

enum MappingMode { replace, append, insertAfter }

class FieldMapping {
  FieldMapping(this.paragraphIndex, this.placeholder, this.mode);
  final int paragraphIndex;

  /// Texto a insertar, p. ej. '{{titulo}}' o un bloque completo '{{#tareas}}'.
  final String placeholder;
  final MappingMode mode;
}

Uint8List applyMappings(Uint8List bytes, List<FieldMapping> mappings) {
  final a = _openPackage(bytes);
  final doc = XmlDocument.parse(utf8.decode(a.findFile('word/document.xml')!.content));
  final ps = doc.wDescX('p').toList();
  final engine = DocxTemplateEngine();
  for (final m in [...mappings]..sort((x, y) => y.paragraphIndex.compareTo(x.paragraphIndex))) {
    if (m.paragraphIndex < 0 || m.paragraphIndex >= ps.length) throw TemplateError('Párrafo ${m.paragraphIndex} inexistente.');
    final p = ps[m.paragraphIndex];
    switch (m.mode) {
      case MappingMode.replace:
        engine._setParagraphText(p, m.placeholder);
      case MappingMode.append:
        engine._setParagraphText(p, '${_paragraphText(p)} ${m.placeholder}');
      case MappingMode.insertAfter:
        final lines = m.placeholder.split('\n');
        var at = p.parent!.children.indexOf(p) + 1;
        for (final line in lines) {
          final np = p.copy();
          engine._setParagraphText(np, line);
          p.parent!.children.insert(at++, np);
        }
    }
  }
  final out = Archive();
  for (final f in a.files) {
    if (!f.isFile) continue;
    final content = f.name == 'word/document.xml' ? Uint8List.fromList(utf8.encode(doc.toXmlString())) : f.content;
    out.addFile(ArchiveFile(f.name, content.length, content));
  }
  return Uint8List.fromList(ZipEncoder().encode(out));
}
