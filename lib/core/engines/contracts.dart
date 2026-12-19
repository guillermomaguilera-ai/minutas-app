// Contratos reemplazables de los motores de IA locales. Las implementaciones
// concretas (sherpa-onnx) viven en lib/engines/; las pruebas pueden usar dobles.

import 'dart:typed_data';

/// Tramo con voz detectada (tarea 1: detección de voz).
class SpeechSpan {
  SpeechSpan(this.startMs, this.endMs);
  final int startMs;
  final int endMs;
}

/// Turno de hablante (tarea 2: separar turnos). `speaker` es un índice local.
class SpeakerTurn {
  SpeakerTurn({required this.startMs, required this.endMs, required this.speaker, this.overlap = false});
  final int startMs;
  final int endMs;
  final int speaker;

  /// true si el turno se solapa con otro hablante (voz simultánea).
  bool overlap;
}

class TranscribedChunk {
  TranscribedChunk({required this.startMs, required this.endMs, required this.text, this.truncated = false, this.lowConfidence = false, this.language});
  final int startMs;
  final int endMs;
  final String text;

  /// El decodificador se detuvo por límite de tokens: el texto puede estar incompleto.
  final bool truncated;
  final bool lowConfidence;
  final String? language;
}

typedef ProgressFn = void Function(double? fraction);

abstract class VoiceActivityDetector {
  List<SpeechSpan> detect(Float32List audio16k);
}

abstract class Diarizer {
  String get modelId;

  /// [numSpeakers] = -1 para estimar automáticamente.
  List<SpeakerTurn> diarize(Float32List audio16k, {int numSpeakers = -1, ProgressFn? onProgress});
}

abstract class SpeakerEmbedder {
  String get modelId;
  String get modelVersion;
  int get dimension;
  List<double> embed(Float32List audio16k);
}

abstract class Transcriber {
  String get modelId;

  /// Transcribe un fragmento corto (≤ 30 s para Whisper). [prompt] permite sesgar
  /// hacia términos del glosario si el motor lo admite.
  TranscribedChunk transcribe(Float32List audio16k, {required int offsetMs, String language = 'es'});
}

/// Descriptor de un modelo instalable (catálogo con licencias y requisitos).
class ModelFile {
  const ModelFile({required this.path, required this.sha256, required this.sizeBytes});
  final String path;
  final String sha256;
  final int sizeBytes;
}

enum ModelKind { vad, diarizationSegmentation, speakerEmbedding, transcription, language }

class ModelDescriptor {
  const ModelDescriptor({
    required this.id,
    required this.name,
    required this.kind,
    required this.version,
    required this.license,
    required this.licenseUrl,
    required this.url,
    required this.downloadBytes,
    required this.files,
    required this.minRamMb,
    required this.description,
    this.archiveRoot,
    this.recommendedFor = const {'windows', 'android'},
    this.qualityNote = '',
  });
  final String id;
  final String name;
  final ModelKind kind;
  final String version;
  final String license;
  final String licenseUrl;

  /// Origen oficial de la descarga (se muestra al usuario antes de descargar).
  final String url;
  final int downloadBytes;

  /// Si la descarga es un .tar.bz2, carpeta raíz dentro del archivo.
  final String? archiveRoot;
  final List<ModelFile> files;
  final int minRamMb;
  final String description;
  final Set<String> recommendedFor;
  final String qualityNote;

  int get installedBytes => files.fold(0, (a, f) => a + f.sizeBytes);
}
