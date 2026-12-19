// Diagramas dibujados a partir del documento de minuta. Se usan en pantalla y
// para generar la imagen PNG que se inserta en el DOCX.

import 'dart:math';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../core/docx/docx_template.dart';
import '../../core/minutes/minute_document.dart';
import '../screens/minute_tab.dart' show itemColor;

String _short(String s, [int n = 90]) => s.length <= n ? s : '${s.substring(0, n - 1)}…';

/// Filas del diagrama de decisiones: por tema, columnas Propuestas → Decisiones → Tareas, con desacuerdos y pendientes.
class DecisionRow {
  DecisionRow(this.topic, this.proposals, this.disagreements, this.decisions, this.tasks, this.pending);
  final String topic;
  final List<MinuteItem> proposals, disagreements, decisions, tasks, pending;
  bool get isEmpty => proposals.isEmpty && disagreements.isEmpty && decisions.isEmpty && tasks.isEmpty && pending.isEmpty;
}

List<DecisionRow> decisionRows(MinuteDocument doc) {
  final topics = doc.ofType(ItemType.topic).toList();
  final rows = <DecisionRow>[];
  List<MinuteItem> of(String? topicId, ItemType t) => doc.ofType(t).where((i) => i.topicId == topicId).toList();
  for (final t in [...topics.map((t) => t.id), null]) {
    final name = t == null ? 'Sin tema asociado' : doc.item(t)!.text;
    final r = DecisionRow(name, of(t, ItemType.proposal), of(t, ItemType.disagreement), of(t, ItemType.decision), of(t, ItemType.actionItem), [...of(t, ItemType.pending), ...of(t, ItemType.openQuestion)]);
    if (!r.isEmpty) rows.add(r);
  }
  return rows;
}

const _cols = ['Propuestas', 'Desacuerdos', 'Decisiones', 'Tareas', 'Pendientes'];

class DecisionDiagramPainter extends CustomPainter {
  DecisionDiagramPainter(this.rows, {this.textColor = Colors.black, this.lineColor = Colors.black54});
  final List<DecisionRow> rows;
  final Color textColor;
  final Color lineColor;

  static const colWidth = 230.0, boxGap = 8.0, pad = 16.0, headerH = 30.0, topicH = 26.0;

  static List<List<MinuteItem>> _cells(DecisionRow r) => [r.proposals, r.disagreements, r.decisions, r.tasks, r.pending];

  static double _boxHeight(String text) => 18.0 + 15.0 * ((text.length / 34).ceil()).clamp(1, 4);

  static double rowHeight(DecisionRow r) {
    var h = 0.0;
    for (final c in _cells(r)) {
      h = max(h, c.fold<double>(0, (a, i) => a + _boxHeight(_short(i.text)) + boxGap));
    }
    return topicH + max(h, 40);
  }

  static Size measure(List<DecisionRow> rows) => Size(pad * 2 + colWidth * _cols.length, pad * 2 + headerH + rows.fold<double>(0, (a, r) => a + rowHeight(r) + 12));

  void _text(Canvas c, String s, Offset o, double w, {double size = 12, FontWeight weight = FontWeight.normal, Color? color, int maxLines = 4}) {
    final tp = TextPainter(
      text: TextSpan(text: s, style: TextStyle(fontSize: size, fontWeight: weight, color: color ?? textColor, fontFamily: 'Arial')),
      textDirection: TextDirection.ltr,
      maxLines: maxLines,
      ellipsis: '…',
    )..layout(maxWidth: w);
    tp.paint(c, o);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final line = Paint()
      ..color = lineColor
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;
    for (var i = 0; i < _cols.length; i++) {
      _text(canvas, _cols[i], Offset(pad + i * colWidth + 6, pad), colWidth - 12, size: 14, weight: FontWeight.bold);
    }
    var y = pad + headerH;
    for (final r in rows) {
      final h = rowHeight(r);
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(pad - 6, y - 4, colWidth * _cols.length + 12, h + 4), const Radius.circular(6)), Paint()..color = lineColor.withValues(alpha: 0.06));
      _text(canvas, 'Tema: ${_short(r.topic, 120)}', Offset(pad, y), colWidth * _cols.length, size: 12.5, weight: FontWeight.w600, maxLines: 1);
      final cells = _cells(r);
      final centers = <List<Offset>>[];
      for (var ci = 0; ci < cells.length; ci++) {
        var by = y + topicH;
        final cs = <Offset>[];
        for (final it in cells[ci]) {
          final t = _short(it.text);
          final bh = _boxHeight(t);
          final rect = Rect.fromLTWH(pad + ci * colWidth + 6, by, colWidth - 28, bh);
          final col = itemColor(it.type);
          canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)), Paint()..color = col.withValues(alpha: 0.16));
          canvas.drawRRect(RRect.fromRectAndRadius(rect, const Radius.circular(6)), Paint()
            ..color = col
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4);
          var label = t;
          if (it.type == ItemType.actionItem) label = '$t\n→ ${it.ownerLabel}';
          _text(canvas, label, rect.topLeft + const Offset(6, 5), rect.width - 12, size: 11);
          cs.add(Offset(rect.right, rect.center.dy));
          by += bh + boxGap;
        }
        centers.add(cs);
      }
      // Flechas: propuestas y desacuerdos → decisiones → tareas (dentro del mismo tema).
      void arrows(List<Offset> from, int toCol) {
        if (from.isEmpty || cells[toCol].isEmpty) return;
        final tx = pad + toCol * colWidth + 6;
        final ty = y + topicH + _boxHeight(_short(cells[toCol].first.text)) / 2;
        for (final f in from) {
          canvas.drawLine(f, Offset(tx - 4, ty), line);
          final ang = atan2(ty - f.dy, tx - 4 - f.dx);
          final tip = Offset(tx - 4, ty);
          canvas.drawLine(tip, tip - Offset(cos(ang - 0.4), sin(ang - 0.4)) * 7, line);
          canvas.drawLine(tip, tip - Offset(cos(ang + 0.4), sin(ang + 0.4)) * 7, line);
        }
      }

      if (cells[2].isNotEmpty) {
        arrows(centers[0], 2);
        arrows(centers[1], 2);
        arrows(centers[2], 3);
      }
      y += h + 12;
    }
  }

  @override
  bool shouldRepaint(covariant DecisionDiagramPainter old) => old.rows != rows;
}

/// Renderiza el diagrama de decisiones a PNG (fondo blanco) para el DOCX.
Future<ImageData?> renderDecisionDiagramPng(MinuteDocument doc) async {
  final rows = decisionRows(doc);
  if (rows.isEmpty) return null;
  final size = DecisionDiagramPainter.measure(rows);
  const scale = 2.0;
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.scale(scale);
  canvas.drawRect(Offset.zero & size, Paint()..color = Colors.white);
  DecisionDiagramPainter(rows).paint(canvas, size);
  final img = await rec.endRecording().toImage((size.width * scale).ceil(), (size.height * scale).ceil());
  final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
  if (bytes == null) return null;
  return ImageData(bytes.buffer.asUint8List(), img.width, img.height, maxWidthCm: 17);
}

/// Mapa conceptual radial: reunión → temas → elementos.
class ConceptMapPainter extends CustomPainter {
  ConceptMapPainter(this.doc, this.items, this.textColor);
  final MinuteDocument doc;
  final List<MinuteItem> items;
  final Color textColor;

  static const canvasSize = Size(1400, 1100);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final topics = doc.ofType(ItemType.topic).toList();
    final line = Paint()
      ..color = textColor.withValues(alpha: 0.35)
      ..strokeWidth = 1.2;
    void node(Offset o, String text, Color color, {double w = 150, double fs = 11, bool bold = false}) {
      final tp = TextPainter(text: TextSpan(text: _short(text, 70), style: TextStyle(color: textColor, fontSize: fs, fontWeight: bold ? FontWeight.bold : FontWeight.normal)), textDirection: TextDirection.ltr, maxLines: 4, ellipsis: '…', textAlign: TextAlign.center)
        ..layout(maxWidth: w);
      final r = Rect.fromCenter(center: o, width: tp.width + 16, height: tp.height + 12);
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(10)), Paint()..color = color.withValues(alpha: 0.2));
      canvas.drawRRect(RRect.fromRectAndRadius(r, const Radius.circular(10)), Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5);
      tp.paint(canvas, r.topLeft + const Offset(8, 6));
    }

    final groups = <String?, List<MinuteItem>>{};
    for (final it in items.where((i) => i.type != ItemType.topic && i.type != ItemType.contribution)) {
      groups.putIfAbsent(it.topicId, () => []).add(it);
    }
    final hubs = [...topics.map((t) => (t.id, t.text)), if (groups.containsKey(null)) (null, 'Otros')];
    final rTopic = min(size.width, size.height) * 0.27;
    final positions = <Offset>[];
    for (var i = 0; i < hubs.length; i++) {
      final a = -pi / 2 + 2 * pi * i / max(hubs.length, 1);
      final p = center + Offset(cos(a), sin(a)) * rTopic;
      positions.add(p);
      canvas.drawLine(center, p, line);
      final children = groups[hubs[i].$1] ?? const [];
      final shown = children.take(8).toList();
      for (var k = 0; k < shown.length; k++) {
        final spread = shown.length == 1 ? 0.0 : (k / (shown.length - 1) - 0.5) * 1.6;
        final ca = a + spread;
        final cp = p + Offset(cos(ca), sin(ca)) * 190;
        canvas.drawLine(p, cp, line);
        node(cp, '${itemTypeLabels[shown[k].type]}: ${shown[k].text}', itemColor(shown[k].type), w: 140, fs: 10);
      }
    }
    for (var i = 0; i < hubs.length; i++) {
      node(positions[i], hubs[i].$2, Colors.indigo, w: 160, fs: 12, bold: true);
    }
    node(center, doc.meetingTitle.isEmpty ? 'Reunión' : doc.meetingTitle, Colors.blueGrey, w: 200, fs: 14, bold: true);
  }

  @override
  bool shouldRepaint(covariant ConceptMapPainter old) => old.doc != doc || old.items != items;
}
