import 'dart:convert';

import 'package:crypto/crypto.dart';

String textHash(String s) => sha256.convert(utf8.encode(s.trim())).toString().substring(0, 16);

const _accents = {'á': 'a', 'é': 'e', 'í': 'i', 'ó': 'o', 'ú': 'u', 'ü': 'u', 'ñ': 'n', 'à': 'a', 'è': 'e', 'ì': 'i', 'ò': 'o', 'ù': 'u'};

String normalize(String s) {
  final lower = s.toLowerCase();
  final b = StringBuffer();
  for (final ch in lower.split('')) {
    b.write(_accents[ch] ?? ch);
  }
  return b.toString();
}

const stopwords = {
  'el', 'la', 'los', 'las', 'un', 'una', 'unos', 'unas', 'de', 'del', 'al', 'a', 'y', 'o', 'u', 'e', 'en', 'que', 'por', 'para', 'con', 'sin',
  'se', 'su', 'sus', 'lo', 'le', 'les', 'me', 'mi', 'mis', 'te', 'tu', 'nos', 'es', 'son', 'fue', 'ser', 'esta', 'este', 'esto', 'estos',
  'estas', 'eso', 'esa', 'ese', 'esas', 'esos', 'hay', 'muy', 'mas', 'pero', 'como', 'cuando', 'donde', 'porque', 'si', 'no', 'ya', 'tambien',
  'todo', 'todos', 'toda', 'todas', 'hoy', 'entonces', 'bueno', 'buenos', 'dias', 'hola', 'gracias', 'yo', 'vos', 'usted', 'ustedes', 'ellos',
  'nosotros', 'estoy', 'estamos', 'tiene', 'tenemos', 'hacer', 'puede', 'podemos', 'queda', 'vamos', 'voy', 'van', 'sobre', 'entre',
  'desde', 'hasta', 'cada', 'otro', 'otra', 'otros', 'ahora', 'despues', 'antes', 'algo', 'nada', 'bien', 'asi', 'aqui', 'alli', 'ahi', 'cual',
  'quien', 'creo', 'parece', 'acuerdo', 'propongo', 'prefiero', 'decidimos', 'encargo', 'pendiente', 'definir', 'problema', 'semana',
  'mes', 'viernes', 'lunes', 'martes', 'miercoles', 'jueves', 'sabado', 'domingo', 'proxima', 'proximo', 'objetivo', 'revisar', 'mitad', 'resto',
  'the', 'and', 'of', 'to',
};

List<String> sentences(String text) {
  final out = <String>[];
  final re = RegExp(r'[^.!?¿¡]*[.!?]+|[^.!?]+$');
  var buf = '';
  for (final m in re.allMatches(text)) {
    final s = m.group(0)!.trim();
    if (s.isEmpty) continue;
    buf = s;
    out.add(buf);
  }
  if (out.isEmpty && text.trim().isNotEmpty) out.add(text.trim());
  // Reunir signos de apertura "¿" que quedan separados.
  return out.map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
}

List<String> keywords(String text) {
  final words = normalize(text).split(RegExp(r'[^a-z0-9]+'));
  return words.where((w) => w.length > 3 && !stopwords.contains(w)).toList();
}

String capitalize(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);
