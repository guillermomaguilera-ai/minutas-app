// Comparación de hablantes detectados con personas registradas (tarea 3).
//
// La puntuación es una similitud coseno entre embeddings: un indicador técnico,
// NO una probabilidad calibrada. Se exige un umbral absoluto y un margen sobre el
// segundo candidato; si no se cumplen, el hablante queda como desconocido o
// ambiguo. Estar en la lista de asistentes NO fuerza una identidad.

import 'dart:math';

double cosine(List<double> a, List<double> b) {
  var dot = 0.0, na = 0.0, nb = 0.0;
  for (var i = 0; i < a.length; i++) {
    dot += a[i] * b[i];
    na += a[i] * a[i];
    nb += b[i] * b[i];
  }
  if (na == 0 || nb == 0) return 0;
  return dot / (sqrt(na) * sqrt(nb));
}

List<double> meanEmbedding(List<List<double>> xs) {
  final out = List<double>.filled(xs.first.length, 0);
  for (final x in xs) {
    for (var i = 0; i < x.length; i++) {
      out[i] += x[i] / xs.length;
    }
  }
  return out;
}

class MatchThresholds {
  const MatchThresholds({this.accept = 0.55, this.margin = 0.08, this.minSpeechMs = 2000});

  /// Similitud mínima para aceptar una identificación automática.
  final double accept;

  /// Diferencia mínima con el segundo candidato; si no, "ambiguo".
  final double margin;

  /// Voz mínima del hablante en la reunión para intentar identificarlo.
  final int minSpeechMs;
}

class MatchResult {
  MatchResult({required this.personId, required this.score, required this.secondScore, required this.assignment, required this.ranking});
  final String? personId;
  final double? score;
  final double? secondScore;

  /// 'auto' | 'ambiguous' | 'unknown'
  final String assignment;
  final List<(String personId, double score)> ranking;
}

MatchResult matchSpeaker(List<double>? clusterEmbedding, Map<String, List<double>> profiles, {int speechMs = 1 << 30, MatchThresholds t = const MatchThresholds()}) {
  if (clusterEmbedding == null || profiles.isEmpty || speechMs < t.minSpeechMs) {
    return MatchResult(personId: null, score: null, secondScore: null, assignment: 'unknown', ranking: const []);
  }
  final ranking = profiles.entries.map((e) => (e.key, cosine(clusterEmbedding, e.value))).toList()..sort((a, b) => b.$2.compareTo(a.$2));
  final best = ranking.first;
  final second = ranking.length > 1 ? ranking[1].$2 : null;
  if (best.$2 < t.accept) {
    return MatchResult(personId: null, score: best.$2, secondScore: second, assignment: 'unknown', ranking: ranking);
  }
  if (second != null && best.$2 - second < t.margin) {
    return MatchResult(personId: null, score: best.$2, secondScore: second, assignment: 'ambiguous', ranking: ranking);
  }
  return MatchResult(personId: best.$1, score: best.$2, secondScore: second, assignment: 'auto', ranking: ranking);
}

/// Evaluación de calidad de una muestra de voz para el asistente de registro.
class SampleQuality {
  SampleQuality({required this.durationMs, required this.speechMs, required this.rmsDb, required this.noiseDb, required this.clippingRatio});
  final int durationMs;
  final int speechMs;
  final double rmsDb;
  final double noiseDb;
  final double clippingRatio;

  double get snrDb => rmsDb - noiseDb;

  List<String> get problems => [
        if (speechMs < 8000) 'Se recomiendan al menos 8 s de voz (hay ${(speechMs / 1000).toStringAsFixed(1)} s).',
        if (rmsDb < -35) 'Volumen muy bajo: acerque el micrófono.',
        if (snrDb < 15) 'Mucho ruido de fondo (relación señal/ruido ${snrDb.toStringAsFixed(0)} dB).',
        if (clippingRatio > 0.01) 'Saturación: aleje el micrófono o baje el volumen.',
      ];

  bool get acceptable => speechMs >= 5000 && rmsDb >= -40 && snrDb >= 10 && clippingRatio <= 0.05;

  Map<String, Object?> toJson() => {'durationMs': durationMs, 'speechMs': speechMs, 'rmsDb': rmsDb, 'noiseDb': noiseDb, 'clippingRatio': clippingRatio, 'problems': problems};
}

SampleQuality assessSample(List<double> audio, int sampleRate, {int? speechMs}) {
  const frame = 400; // 25 ms a 16 kHz
  final energies = <double>[];
  var clipped = 0;
  for (var i = 0; i + frame <= audio.length; i += frame) {
    var s = 0.0;
    for (var j = i; j < i + frame; j++) {
      s += audio[j] * audio[j];
      if (audio[j].abs() > 0.99) clipped++;
    }
    energies.add(s / frame);
  }
  if (energies.isEmpty) return SampleQuality(durationMs: 0, speechMs: 0, rmsDb: -100, noiseDb: -100, clippingRatio: 0);
  final sorted = [...energies]..sort();
  double db(double e) => 10 * log(e + 1e-12) / ln10;
  final noise = db(sorted[(sorted.length * 0.1).floor()]);
  final loud = db(sorted[(sorted.length * 0.9).floor()]);
  final voiced = energies.where((e) => db(e) > noise + 10).length;
  return SampleQuality(
    durationMs: audio.length * 1000 ~/ sampleRate,
    speechMs: speechMs ?? voiced * frame * 1000 ~/ sampleRate,
    rmsDb: loud,
    noiseDb: noise,
    clippingRatio: clipped / audio.length,
  );
}
