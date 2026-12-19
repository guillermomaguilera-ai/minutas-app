// Adaptadores de sherpa-onnx (Apache-2.0) para los contratos de motores.
// Funciona en Android (arm64, armeabi, x86_64), Windows x64 y Linux, sin red.

import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

import '../../core/engines/contracts.dart';

bool _initialized = false;

/// Carga la biblioteca nativa (una vez por isolate).
void ensureSherpaInitialized() {
  if (_initialized) return;
  so.initBindings();
  _initialized = true;
}

int defaultThreads() {
  final n = Platform.numberOfProcessors;
  return n <= 2 ? 1 : (n >= 8 ? 4 : n - 1);
}

class SherpaDiarizer implements Diarizer {
  SherpaDiarizer({required String segmentationModel, required String embeddingModel, required this.modelId, int? threads, this.clusterThreshold = 0.6}) {
    ensureSherpaInitialized();
    _segModel = segmentationModel;
    _embModel = embeddingModel;
    _threads = threads ?? defaultThreads();
  }
  @override
  final String modelId;
  final double clusterThreshold;
  late final String _segModel;
  late final String _embModel;
  late final int _threads;

  @override
  List<SpeakerTurn> diarize(Float32List audio16k, {int numSpeakers = -1, ProgressFn? onProgress}) {
    final config = so.OfflineSpeakerDiarizationConfig(
      segmentation: so.OfflineSpeakerSegmentationModelConfig(pyannote: so.OfflineSpeakerSegmentationPyannoteModelConfig(model: _segModel), numThreads: _threads, debug: false),
      embedding: so.SpeakerEmbeddingExtractorConfig(model: _embModel, numThreads: _threads, debug: false),
      clustering: so.FastClusteringConfig(numClusters: numSpeakers, threshold: clusterThreshold),
      minDurationOn: 0.3,
      minDurationOff: 0.5,
    );
    final d = so.OfflineSpeakerDiarization(config);
    try {
      final segs = onProgress == null
          ? d.process(samples: audio16k)
          : d.processWithCallback(
              samples: audio16k,
              callback: (done, total) {
                onProgress(total == 0 ? null : done / total);
                return 0;
              });
      return segs.map((s) => SpeakerTurn(startMs: (s.start * 1000).round(), endMs: (s.end * 1000).round(), speaker: s.speaker)).toList();
    } finally {
      d.free();
    }
  }
}

class SherpaEmbedder implements SpeakerEmbedder {
  SherpaEmbedder({required String model, required this.modelId, required this.modelVersion, int? threads}) {
    ensureSherpaInitialized();
    _ext = so.SpeakerEmbeddingExtractor(config: so.SpeakerEmbeddingExtractorConfig(model: model, numThreads: threads ?? defaultThreads(), debug: false));
  }
  late final so.SpeakerEmbeddingExtractor _ext;
  @override
  final String modelId;
  @override
  final String modelVersion;
  @override
  int get dimension => _ext.dim;

  @override
  List<double> embed(Float32List audio16k) {
    final s = _ext.createStream();
    try {
      s.acceptWaveform(samples: audio16k, sampleRate: 16000);
      s.inputFinished();
      return _ext.compute(s).toList();
    } finally {
      s.free();
    }
  }

  void free() => _ext.free();
}

class SherpaWhisperTranscriber implements Transcriber {
  SherpaWhisperTranscriber({required String dir, required String prefix, required this.modelId, String language = 'es', int? threads}) {
    ensureSherpaInitialized();
    _rec = so.OfflineRecognizer(so.OfflineRecognizerConfig(
      model: so.OfflineModelConfig(
        whisper: so.OfflineWhisperModelConfig(
          encoder: p.join(dir, '$prefix-encoder.int8.onnx'),
          decoder: p.join(dir, '$prefix-decoder.int8.onnx'),
          language: language,
          task: 'transcribe',
        ),
        tokens: p.join(dir, '$prefix-tokens.txt'),
        numThreads: threads ?? defaultThreads(),
        debug: false,
      ),
    ));
  }
  late final so.OfflineRecognizer _rec;
  @override
  final String modelId;

  // Límite de tokens por segundo: por encima se considera posible truncamiento.
  static const _maxTokensPerSecond = 12;

  @override
  TranscribedChunk transcribe(Float32List audio16k, {required int offsetMs, String language = 'es'}) {
    final s = _rec.createStream();
    try {
      s.setOption(key: 'max_tokens_per_second', value: '$_maxTokensPerSecond');
      s.acceptWaveform(samples: audio16k, sampleRate: 16000);
      _rec.decode(s);
      final r = _rec.getResult(s);
      final seconds = audio16k.length / 16000;
      final truncated = r.tokens.length >= (seconds * _maxTokensPerSecond).floor() && seconds > 0.5;
      // Texto con muy pocas palabras para un tramo largo: posible omisión.
      final words = r.text.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length;
      final low = seconds > 6 && words < seconds * 0.5;
      return TranscribedChunk(startMs: offsetMs, endMs: offsetMs + (seconds * 1000).round(), text: r.text, truncated: truncated, lowConfidence: low, language: r.lang);
    } finally {
      s.free();
    }
  }

  void free() => _rec.free();
}
