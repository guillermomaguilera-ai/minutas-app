// Canal de procesamiento independiente del motor:
// detección de voz/diarización -> identificación -> transcripción -> marcas.
// Procesa audio extenso por bloques con solapamiento, vinculando hablantes entre
// bloques por similitud de voz y descartando turnos duplicados del solapamiento.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../audio/wav.dart';
import 'contracts.dart';
import 'speaker_matching.dart';

/// Fuente de audio a 16 kHz mono con lectura por tramos (no carga todo en memoria).
abstract class AudioSource {
  int get durationMs;
  Float32List read(int startMs, int endMs);
}

class MemoryAudioSource implements AudioSource {
  MemoryAudioSource(this.samples);
  final Float32List samples;
  @override
  int get durationMs => samples.length * 1000 ~/ 16000;
  @override
  Float32List read(int startMs, int endMs) {
    final a = (startMs * 16).clamp(0, samples.length), b = (endMs * 16).clamp(0, samples.length);
    return Float32List.sublistView(samples, a, b);
  }
}

/// Lee una lista de WAV PCM16 consecutivos (segmentos de grabación) como una sola línea de tiempo.
class SegmentedWavSource implements AudioSource {
  SegmentedWavSource(this.files) {
    var off = 0;
    for (final f in files) {
      final raf = f.openSync();
      final head = raf.readSync(4096);
      final info = parseWav(head, fileLength: raf.lengthSync());
      raf.closeSync();
      _parts.add((f, info, off));
      off += info.durationMs;
    }
    _duration = off;
  }
  final List<File> files;
  final _parts = <(File, WavInfo, int)>[];
  late final int _duration;
  @override
  int get durationMs => _duration;

  @override
  Float32List read(int startMs, int endMs) {
    final out = <double>[];
    for (final (f, info, off) in _parts) {
      final pEnd = off + info.durationMs;
      if (pEnd <= startMs || off >= endMs) continue;
      final s = max(startMs, off) - off, e = min(endMs, pEnd) - off;
      final frameBytes = info.channels * 2;
      final a = s * info.sampleRate ~/ 1000, b = e * info.sampleRate ~/ 1000;
      final raf = f.openSync();
      raf.setPositionSync(info.dataOffset + a * frameBytes);
      final bytes = raf.readSync((b - a) * frameBytes);
      raf.closeSync();
      final bd = ByteData.sublistView(bytes);
      final frames = bytes.length ~/ frameBytes;
      final mono = Float32List(frames);
      for (var i = 0; i < frames; i++) {
        var acc = 0.0;
        for (var c = 0; c < info.channels; c++) {
          acc += bd.getInt16((i * info.channels + c) * 2, Endian.little) / 32768.0;
        }
        mono[i] = acc / info.channels;
      }
      out.addAll(resampleLinear(mono, info.sampleRate, 16000));
    }
    return Float32List.fromList(out);
  }
}

class PipelineCluster {
  PipelineCluster({required this.index, required this.embedding, required this.speechMs, required this.match});
  final int index;
  final List<double>? embedding;
  final int speechMs;
  final MatchResult match;
}

class PipelineSegment {
  PipelineSegment({required this.startMs, required this.endMs, required this.cluster, required this.text, required this.originalText, required this.flags});
  final int startMs;
  final int endMs;
  final int cluster;
  final String text;
  final String originalText;
  final Set<String> flags;
}

class PipelineResult {
  PipelineResult({required this.clusters, required this.segments, required this.stats});
  final List<PipelineCluster> clusters;
  final List<PipelineSegment> segments;
  final Map<String, Object?> stats;
}

class PipelineOptions {
  const PipelineOptions({
    this.blockMs = 10 * 60 * 1000,
    this.overlapMs = 10 * 1000,
    this.maxChunkMs = 25 * 1000,
    this.mergeGapMs = 600,
    this.linkThreshold = 0.6,
    this.thresholds = const MatchThresholds(),
    this.language = 'es',
    this.numSpeakers = -1,
  });
  final int blockMs;
  final int overlapMs;
  final int maxChunkMs;
  final int mergeGapMs;
  final double linkThreshold;
  final MatchThresholds thresholds;
  final String language;
  final int numSpeakers;
}

/// Frases típicas de "alucinación" de Whisper en silencio o ruido.
final _hallucinations = [
  RegExp(r'subt[ií]tulos (realizados|por)', caseSensitive: false),
  RegExp(r'gracias por ver', caseSensitive: false),
  RegExp(r'suscr[ií]bete', caseSensitive: false),
  RegExp(r'amara\.org', caseSensitive: false),
];

String applyGlossary(String text, Map<String, String> variantsToTerm) {
  var out = text;
  variantsToTerm.forEach((variant, term) {
    out = out.replaceAllMapped(RegExp(r'\b' + RegExp.escape(variant) + r'\b', caseSensitive: false), (_) => term);
  });
  return out;
}

class ProcessingPipeline {
  ProcessingPipeline({required this.diarizer, required this.transcriber, required this.embedder});
  final Diarizer diarizer;
  final Transcriber transcriber;
  final SpeakerEmbedder embedder;

  PipelineResult run(
    AudioSource audio, {
    Map<String, List<double>> profiles = const {},
    Map<String, String> glossary = const {},
    PipelineOptions options = const PipelineOptions(),
    void Function(String stage, double? fraction)? onProgress,
    bool Function()? isCancelled,
  }) {
    final sw = Stopwatch()..start();
    final total = audio.durationMs;
    // ---- 1-2. Diarización por bloques ----
    final globalTurns = <SpeakerTurn>[];
    final globalEmb = <List<double>>[]; // embedding medio por hablante global
    final globalCount = <int>[];
    var blockStart = 0;
    while (blockStart < total) {
      if (isCancelled?.call() ?? false) throw StateError('cancelled');
      final blockEnd = min(total, blockStart + options.blockMs);
      final readEnd = min(total, blockEnd + options.overlapMs);
      final x = audio.read(blockStart, readEnd);
      final turns = diarizer.diarize(x, numSpeakers: options.numSpeakers, onProgress: (f) => onProgress?.call('Separando hablantes', f == null ? null : (blockStart + f * (blockEnd - blockStart)) / total));
      // Embedding por hablante local del bloque.
      final local = <int, List<SpeakerTurn>>{};
      for (final t in turns) {
        local.putIfAbsent(t.speaker, () => []).add(t);
      }
      final mapping = <int, int>{};
      for (final e in local.entries) {
        final emb = _embedTurns(x, e.value, 0);
        var best = -1;
        var bestScore = -1.0;
        if (emb != null) {
          for (var g = 0; g < globalEmb.length; g++) {
            final sc = cosine(emb, globalEmb[g]);
            if (sc > bestScore) {
              bestScore = sc;
              best = g;
            }
          }
        }
        if (best >= 0 && bestScore >= options.linkThreshold && !mapping.values.contains(best)) {
          mapping[e.key] = best;
          final n = globalCount[best];
          globalEmb[best] = [for (var i = 0; i < emb!.length; i++) (globalEmb[best][i] * n + emb[i]) / (n + 1)];
          globalCount[best] = n + 1;
        } else {
          mapping[e.key] = globalEmb.length;
          globalEmb.add(emb ?? const []);
          globalCount.add(1);
        }
      }
      for (final t in turns) {
        final absStart = blockStart + t.startMs, absEnd = blockStart + t.endMs;
        // Control de duplicados: un turno pertenece al bloque donde comienza.
        if (absStart >= blockEnd && blockEnd < total) continue;
        if (blockStart > 0 && absStart < blockStart) continue;
        globalTurns.add(SpeakerTurn(startMs: absStart, endMs: min(absEnd, total), speaker: mapping[t.speaker]!));
      }
      blockStart = blockEnd;
    }
    globalTurns.sort((a, b) => a.startMs.compareTo(b.startMs));
    final diarMs = sw.elapsedMilliseconds;

    // Solapamientos.
    for (var i = 0; i < globalTurns.length; i++) {
      for (var j = i + 1; j < globalTurns.length && globalTurns[j].startMs < globalTurns[i].endMs; j++) {
        if (globalTurns[j].speaker != globalTurns[i].speaker && globalTurns[i].endMs - globalTurns[j].startMs > 300) {
          globalTurns[i].overlap = true;
          globalTurns[j].overlap = true;
        }
      }
    }

    // ---- 3. Identificación por hablante global ----
    onProgress?.call('Identificando personas', null);
    final clusters = <PipelineCluster>[];
    final speakers = globalTurns.map((t) => t.speaker).toSet().toList()..sort();
    for (final s in speakers) {
      final mine = globalTurns.where((t) => t.speaker == s && !t.overlap).toList();
      final speechMs = globalTurns.where((t) => t.speaker == s).fold(0, (a, t) => a + t.endMs - t.startMs);
      final emb = _embedFromSource(audio, mine);
      clusters.add(PipelineCluster(index: s, embedding: emb, speechMs: speechMs, match: matchSpeaker(emb, profiles, speechMs: speechMs, t: options.thresholds)));
    }

    // ---- 4. Transcripción por turnos ----
    final chunks = _mergeAndSplit(globalTurns, options);
    final levels = <double>[];
    final out = <PipelineSegment>[];
    final asrSw = Stopwatch()..start();
    for (var i = 0; i < chunks.length; i++) {
      if (isCancelled?.call() ?? false) throw StateError('cancelled');
      final c = chunks[i];
      onProgress?.call('Transcribiendo', i / chunks.length);
      final x = audio.read(c.startMs, c.endMs);
      levels.add(_rmsDb(x));
      final r = transcriber.transcribe(x, offsetMs: c.startMs, language: options.language);
      final raw = r.text.trim();
      if (raw.isEmpty) continue;
      final flags = <String>{};
      if (c.overlap) flags.add('overlap');
      if (r.truncated) flags.add('truncated');
      if (r.lowConfidence || _hallucinations.any((h) => h.hasMatch(raw))) flags.add('low_confidence');
      if (out.isNotEmpty && out.last.originalText == raw) {
        flags.add('possible_duplicate');
      }
      final cl = clusters.firstWhere((k) => k.index == c.speaker);
      if (cl.match.assignment == 'ambiguous') flags.add('uncertain_speaker');
      out.add(PipelineSegment(startMs: c.startMs, endMs: c.endMs, cluster: c.speaker, text: applyGlossary(raw, glossary), originalText: raw, flags: flags));
    }
    // Voces lejanas: nivel muy inferior a la mediana de la reunión.
    if (levels.isNotEmpty) {
      final med = ([...levels]..sort())[levels.length ~/ 2];
      var k = 0;
      for (var i = 0; i < chunks.length && k < out.length; i++) {
        if (out[k].startMs != chunks[i].startMs) continue;
        if (levels[i] < med - 15) out[k].flags.add('far_voice');
        k++;
      }
    }
    onProgress?.call('Completado', 1);
    return PipelineResult(clusters: clusters, segments: out, stats: {
      'audioMs': total,
      'diarizationMs': diarMs,
      'asrMs': asrSw.elapsedMilliseconds,
      'totalMs': sw.elapsedMilliseconds,
      'speakers': clusters.length,
      'segments': out.length,
      'diarizationModel': diarizer.modelId,
      'embeddingModel': embedder.modelId,
      'asrModel': transcriber.modelId,
    });
  }

  List<double>? _embedTurns(Float32List x, List<SpeakerTurn> turns, int offsetMs) {
    final parts = <double>[];
    for (final t in turns) {
      final a = ((t.startMs - offsetMs) * 16).clamp(0, x.length), b = ((t.endMs - offsetMs) * 16).clamp(0, x.length);
      parts.addAll(x.sublist(a, b));
      if (parts.length > 16000 * 60) break;
    }
    if (parts.length < 16000) return null;
    return embedder.embed(Float32List.fromList(parts));
  }

  List<double>? _embedFromSource(AudioSource audio, List<SpeakerTurn> turns) {
    final parts = <double>[];
    for (final t in turns) {
      parts.addAll(audio.read(t.startMs, t.endMs));
      if (parts.length > 16000 * 60) break;
    }
    if (parts.length < 16000) return null;
    return embedder.embed(Float32List.fromList(parts));
  }

  List<SpeakerTurn> _mergeAndSplit(List<SpeakerTurn> turns, PipelineOptions o) {
    final merged = <SpeakerTurn>[];
    for (final t in turns) {
      if (merged.isNotEmpty) {
        final last = merged.last;
        if (last.speaker == t.speaker && t.startMs - last.endMs <= o.mergeGapMs && t.endMs - last.startMs <= o.maxChunkMs && last.overlap == t.overlap) {
          merged[merged.length - 1] = SpeakerTurn(startMs: last.startMs, endMs: max(last.endMs, t.endMs), speaker: t.speaker, overlap: last.overlap);
          continue;
        }
      }
      merged.add(SpeakerTurn(startMs: t.startMs, endMs: t.endMs, speaker: t.speaker, overlap: t.overlap));
    }
    final out = <SpeakerTurn>[];
    for (final t in merged) {
      var s = t.startMs;
      while (t.endMs - s > o.maxChunkMs) {
        out.add(SpeakerTurn(startMs: s, endMs: s + o.maxChunkMs, speaker: t.speaker, overlap: t.overlap));
        s += o.maxChunkMs;
      }
      if (t.endMs - s >= 200) out.add(SpeakerTurn(startMs: s, endMs: t.endMs, speaker: t.speaker, overlap: t.overlap));
    }
    return out;
  }

  double _rmsDb(Float32List x) {
    if (x.isEmpty) return -100;
    var s = 0.0;
    for (final v in x) {
      s += v * v;
    }
    return 10 * log(s / x.length + 1e-12) / ln10;
  }
}
