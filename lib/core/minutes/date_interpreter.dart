// Interpretación de expresiones de fecha relativas. Siempre conserva la expresión
// original y devuelve una fecha PROPUESTA que el usuario debe revisar.

import 'minute_document.dart';
import 'text_utils.dart';

const _weekdays = {'lunes': 1, 'martes': 2, 'miercoles': 3, 'jueves': 4, 'viernes': 5, 'sabado': 6, 'domingo': 7};
const _months = {
  'enero': 1, 'febrero': 2, 'marzo': 3, 'abril': 4, 'mayo': 5, 'junio': 6, 'julio': 7, 'agosto': 8,
  'septiembre': 9, 'setiembre': 9, 'octubre': 10, 'noviembre': 11, 'diciembre': 12,
};

String isoDate(DateTime d) => _iso(d);

String _iso(DateTime d) => '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

DueDate? interpretDueDate(String sentence, DateTime reference) {
  final n = normalize(sentence);
  final ref = DateTime(reference.year, reference.month, reference.day);

  // "el 15 de marzo", "15 de marzo"
  final dm = RegExp(r'(?:el\s+)?(\d{1,2})\s+de\s+(' + _months.keys.join('|') + r')(?:\s+de\s+(\d{4}))?').firstMatch(n);
  if (dm != null) {
    final day = int.parse(dm.group(1)!);
    final month = _months[dm.group(2)]!;
    var year = dm.group(3) != null ? int.parse(dm.group(3)!) : ref.year;
    var d = DateTime(year, month, day);
    if (dm.group(3) == null && d.isBefore(ref)) d = DateTime(year + 1, month, day);
    return DueDate(originalExpression: _original(sentence, dm), proposedIso: _iso(d));
  }

  // "antes del viernes", "el viernes", "para el lunes", "el próximo martes"
  final wd = RegExp(r'(?:antes del|para el|el|este|proximo|el proximo)\s+(' + _weekdays.keys.join('|') + r')').firstMatch(n);
  if (wd != null) {
    final target = _weekdays[wd.group(1)]!;
    var delta = (target - ref.weekday) % 7;
    if (delta == 0) delta = 7;
    if (wd.group(0)!.contains('proximo') && delta < 7) {
      // "el próximo martes" se interpreta como el de la semana siguiente si cae en esta misma semana.
      if (delta <= (7 - ref.weekday)) delta += 7;
    }
    return DueDate(originalExpression: _original(sentence, wd), proposedIso: _iso(ref.add(Duration(days: delta))));
  }

  if (RegExp(r'pasado manana').hasMatch(n)) {
    final m = RegExp(r'pasado manana').firstMatch(n)!;
    return DueDate(originalExpression: _original(sentence, m), proposedIso: _iso(ref.add(const Duration(days: 2))));
  }
  final tomorrow = RegExp(r'\bmanana\b').firstMatch(n);
  if (tomorrow != null) {
    return DueDate(originalExpression: _original(sentence, tomorrow), proposedIso: _iso(ref.add(const Duration(days: 1))));
  }
  final nextWeek = RegExp(r'(la semana (?:proxima|que viene)|la proxima semana)').firstMatch(n);
  if (nextWeek != null) {
    final daysToMonday = 8 - ref.weekday;
    return DueDate(originalExpression: _original(sentence, nextWeek), proposedIso: _iso(ref.add(Duration(days: daysToMonday + 4))));
  }
  final endMonth = RegExp(r'(fin de mes|fines de mes|final de mes)').firstMatch(n);
  if (endMonth != null) {
    return DueDate(originalExpression: _original(sentence, endMonth), proposedIso: _iso(DateTime(ref.year, ref.month + 1, 0)));
  }
  final inDays = RegExp(r'en (\d+) dias|dentro de (\d+) dias').firstMatch(n);
  if (inDays != null) {
    final k = int.parse(inDays.group(1) ?? inDays.group(2)!);
    return DueDate(originalExpression: _original(sentence, inDays), proposedIso: _iso(ref.add(Duration(days: k))));
  }
  final inMonth = RegExp(r'(?:en|para|durante|antes de)\s+(' + _months.keys.join('|') + r')').firstMatch(n);
  if (inMonth != null) {
    final month = _months[inMonth.group(1)]!;
    var year = ref.year;
    if (month < ref.month) year++;
    return DueDate(originalExpression: _original(sentence, inMonth), proposedIso: _iso(DateTime(year, month + 1, 0)));
  }
  return null;
}

/// Recupera el fragmento original (con acentos) correspondiente a la coincidencia normalizada.
String _original(String sentence, RegExpMatch m) {
  // normalize() conserva longitudes (sólo reemplaza caracteres 1 a 1).
  if (sentence.length == normalize(sentence).length) {
    return sentence.substring(m.start, m.end);
  }
  return m.group(0)!;
}
