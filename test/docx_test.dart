import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/docx/docx_template.dart';
import 'package:minutas/core/docx/minute_export.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/minutes/minutes_engine.dart';
import 'package:path/path.dart' as p;
import 'package:xml/xml.dart';

import 'minutes_engine_test.dart' show sampleSegments, ctx;

// PNG 1x1 válido.
final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==');

String docXml(Uint8List docx, [String part = 'word/document.xml']) => utf8.decode(ZipDecoder().decodeBytes(docx).findFile(part)!.content);

void main() {
  final outDir = Directory(p.join(Directory.systemTemp.path, 'minutas_docx_out'))..createSync(recursive: true);
  final doc = RuleBasedMinutesGenerator().generate(ctx(sampleSegments()), MinuteConfig(detail: DetailLevel.detailed));
  doc.location = 'Sala de reuniones — Pilar';
  doc.objective = 'Revisar presupuesto y logística (texto con acentos: áéíóú ñ ü ¿? ¡!)';
  // Texto largo para forzar varias páginas.
  doc.section('summary')!.body = List.filled(40, 'Párrafo extenso de resumen para comprobar textos largos y múltiples páginas.').join(' ');

  for (final name in ['ejecutiva', 'formal']) {
    test('plantilla $name: campos, tablas variables, imagen, encabezado y pie', () {
      final tpl = File('assets/templates/$name.docx').readAsBytesSync();
      final inspection = inspectTemplate(tpl);
      expect(inspection.isPrepared, isTrue);
      expect(inspection.blocks, contains('tareas'));
      final data = minuteToTemplateData(doc, versionNumber: 3, approved: false, images: {'diagrama_decisiones': ImageData(_png, 1600, 900)});
      final r = DocxTemplateEngine().render(tpl, data);
      final xml = docXml(r.bytes);
      XmlDocument.parse(xml); // XML bien formado
      expect(xml.contains('{{'), isFalse, reason: 'no deben quedar marcadores');
      expect(xml, contains('Presupuesto torres'));
      expect(xml, contains('áéíóú ñ'));
      expect(xml, contains('Sin asignar'));
      expect(xml, contains('Yo me encargo de pedir la cotización'));
      final tasks = doc.ofType(ItemType.actionItem).length;
      expect(RegExp('cotización actualizada|avisar al área').allMatches(xml).length, greaterThanOrEqualTo(tasks));
      final header = docXml(r.bytes, 'word/header1.xml');
      expect(header, contains('Presupuesto torres'));
      final footer = docXml(r.bytes, 'word/footer1.xml');
      expect(footer, contains('v3 (Borrador)'));
      expect(footer, contains('PAGE'));
      if (name == 'ejecutiva') {
        expect(xml, contains('r:embed="rIdMinutaImg1"'));
        final arc = ZipDecoder().decodeBytes(r.bytes);
        expect(arc.findFile('word/media/minuta_img1.png'), isNotNull);
        expect(utf8.decode(arc.findFile('word/_rels/document.xml.rels')!.content), contains('rIdMinutaImg1'));
      }
      // El original no se modifica.
      expect(File('assets/templates/$name.docx').readAsBytesSync(), tpl);
      File(p.join(outDir.path, '$name.docx')).writeAsBytesSync(r.bytes);
    });
  }

  test('secciones vacías muestran "Sin elementos registrados"', () {
    final empty = RuleBasedMinutesGenerator().generate(MeetingContext(title: 'Vacía', date: DateTime(2026), segments: [], transcriptVersion: 1), MinuteConfig());
    final r = DocxTemplateEngine().render(File('assets/templates/formal.docx').readAsBytesSync(), minuteToTemplateData(empty, versionNumber: 1, approved: true));
    final xml = docXml(r.bytes);
    expect(xml, contains('Sin elementos registrados'));
    expect(xml.contains('{{'), isFalse);
    File(p.join(outDir.path, 'vacia.docx')).writeAsBytesSync(r.bytes);
  });

  test('rechaza macros, .doc antiguos y archivos dañados con mensaje claro', () {
    final tpl = ZipDecoder().decodeBytes(File('assets/templates/ejecutiva.docx').readAsBytesSync());
    final withMacro = Archive();
    for (final f in tpl.files) {
      withMacro.addFile(ArchiveFile(f.name, f.size, f.content));
    }
    withMacro.addFile(ArchiveFile('word/vbaProject.bin', 3, [1, 2, 3]));
    expect(() => inspectTemplate(Uint8List.fromList(ZipEncoder().encode(withMacro))), throwsA(isA<TemplateError>().having((e) => e.message, 'm', contains('macros'))));
    expect(() => inspectTemplate(Uint8List.fromList([0xD0, 0xCF, 0x11, 0xE0, 0, 0, 0, 0, 0, 0])), throwsA(isA<TemplateError>().having((e) => e.message, 'm', contains('.doc'))));
    expect(() => inspectTemplate(Uint8List.fromList([0x50, 0x4B, 1, 2, 3])), throwsA(isA<TemplateError>()));
  });

  test('asistente de mapeo prepara una copia de un documento sin marcadores', () {
    final tpl = File('assets/templates/formal.docx').readAsBytesSync();
    // Simular documento "sin preparar": quitar todos los marcadores.
    final arc = ZipDecoder().decodeBytes(tpl);
    final clean = Archive();
    for (final f in arc.files) {
      var c = f.content;
      if (f.name == 'word/document.xml') c = utf8.encode(utf8.decode(c).replaceAll(RegExp(r'\{\{[^}]*\}\}'), ''));
      clean.addFile(ArchiveFile(f.name, c.length, c));
    }
    final raw = Uint8List.fromList(ZipEncoder().encode(clean));
    final paras = listParagraphs(raw);
    final titleIdx = paras.indexWhere((x) => x.text == 'ACTA DE REUNIÓN');
    final prepared = applyMappings(raw, [FieldMapping(titleIdx, '{{titulo}}', MappingMode.insertAfter), FieldMapping(titleIdx, '{{#decisiones}}\n• {{texto}}\n{{/decisiones}}', MappingMode.insertAfter)]);
    final insp = inspectTemplate(prepared);
    expect(insp.fields, contains('titulo'));
    expect(insp.blocks, contains('decisiones'));
    final r = DocxTemplateEngine().render(prepared, minuteToTemplateData(doc, versionNumber: 1, approved: false));
    expect(docXml(r.bytes), contains('decidimos comprar'));
  });
}
