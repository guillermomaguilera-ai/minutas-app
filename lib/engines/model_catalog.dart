// Catálogo de modelos locales: origen, licencia, tamaño, requisitos y SHA-256 de
// cada archivo (verificado tras la descarga o importación manual).
//
// Sumas de verificación calculadas sobre los archivos publicados en
// https://github.com/k2-fsa/sherpa-onnx/releases (descargados el 2026-12-19).

import '../core/engines/contracts.dart';

const _gh = 'https://github.com/k2-fsa/sherpa-onnx/releases/download';

const modelCatalog = <ModelDescriptor>[
  ModelDescriptor(
    id: 'pyannote-seg-3.0',
    name: 'Segmentación de hablantes pyannote 3.0',
    kind: ModelKind.diarizationSegmentation,
    version: '3.0',
    license: 'MIT',
    licenseUrl: 'https://huggingface.co/pyannote/segmentation-3.0',
    url: '$_gh/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2',
    downloadBytes: 6958444,
    archiveRoot: 'sherpa-onnx-pyannote-segmentation-3-0',
    files: [ModelFile(path: 'model.onnx', sha256: '220ad67ca923bef2fa91f2390c786097bf305bceb5e261d4af67b38e938e1079', sizeBytes: 5992913)],
    minRamMb: 300,
    description: 'Detecta voz y separa turnos de hablantes (tareas 1 y 2).',
  ),
  ModelDescriptor(
    id: 'wespeaker-resnet34',
    name: 'Representación de voz WeSpeaker ResNet34',
    kind: ModelKind.speakerEmbedding,
    version: 'voxceleb-LM',
    license: 'Apache-2.0 (modelo); entrenado con VoxCeleb (CC BY 4.0)',
    licenseUrl: 'https://github.com/wenet-e2e/wespeaker/blob/master/LICENSE',
    url: '$_gh/speaker-recongition-models/wespeaker_en_voxceleb_resnet34_LM.onnx',
    downloadBytes: 26530589,
    files: [ModelFile(path: 'wespeaker_en_voxceleb_resnet34_LM.onnx', sha256: 'ce2c5db3fb2c438f1d58de35577c951bc27ea0d41ef74968de4a480a1a59e39b', sizeBytes: 26530589)],
    minRamMb: 300,
    description: 'Genera la representación de voz para agrupar hablantes y compararlos con personas registradas (tarea 3).',
  ),
  ModelDescriptor(
    id: 'whisper-tiny',
    name: 'Whisper tiny (int8)',
    kind: ModelKind.transcription,
    version: 'openai-whisper-tiny-int8',
    license: 'MIT',
    licenseUrl: 'https://github.com/openai/whisper/blob/main/LICENSE',
    url: '$_gh/asr-models/sherpa-onnx-whisper-tiny.tar.bz2',
    downloadBytes: 116204861,
    archiveRoot: 'sherpa-onnx-whisper-tiny',
    files: [
      ModelFile(path: 'tiny-encoder.int8.onnx', sha256: 'd24fb083ae3b1041fc24e97971d60e280c9342201fbb67b0ab428a8b4a51a434', sizeBytes: 12937772),
      ModelFile(path: 'tiny-decoder.int8.onnx', sha256: 'd2fece8dd42771f1df975c6c0445770d0c292bf7547c2cae04a6c0cc57540925', sizeBytes: 89855401),
      ModelFile(path: 'tiny-tokens.txt', sha256: 'b34b360dbb493e781e479794586d661700670d65564001f23024971d1f2fa126', sizeBytes: 816730),
    ],
    minRamMb: 700,
    description: 'Perfil liviano para teléfonos modestos. Precisión en español limitada.',
    qualityNote: 'Liviano',
  ),
  ModelDescriptor(
    id: 'whisper-base',
    name: 'Whisper base (int8)',
    kind: ModelKind.transcription,
    version: 'openai-whisper-base-int8',
    license: 'MIT',
    licenseUrl: 'https://github.com/openai/whisper/blob/main/LICENSE',
    url: '$_gh/asr-models/sherpa-onnx-whisper-base.tar.bz2',
    downloadBytes: 207557382,
    archiveRoot: 'sherpa-onnx-whisper-base',
    files: [
      ModelFile(path: 'base-encoder.int8.onnx', sha256: '0b8fb1304b6109976038efff5ace81720e00386f3ff6b54ee8c75291ca0a1e11', sizeBytes: 29120534),
      ModelFile(path: 'base-decoder.int8.onnx', sha256: '9759d217388a01b3a4c7c15533201067b48ae819c4daafc8624e64b9409dc02d', sizeBytes: 130672026),
      ModelFile(path: 'base-tokens.txt', sha256: 'b34b360dbb493e781e479794586d661700670d65564001f23024971d1f2fa126', sizeBytes: 816730),
    ],
    minRamMb: 1000,
    description: 'Perfil equilibrado para teléfonos de gama media.',
    qualityNote: 'Equilibrado',
  ),
  ModelDescriptor(
    id: 'whisper-small',
    name: 'Whisper small (int8)',
    kind: ModelKind.transcription,
    version: 'openai-whisper-small-int8',
    license: 'MIT',
    licenseUrl: 'https://github.com/openai/whisper/blob/main/LICENSE',
    url: '$_gh/asr-models/sherpa-onnx-whisper-small.tar.bz2',
    downloadBytes: 639387718,
    archiveRoot: 'sherpa-onnx-whisper-small',
    files: [
      ModelFile(path: 'small-encoder.int8.onnx', sha256: '4cbe7b22fa9026b843b60a68640c747de05bafb1a11b57edc0e66c232d9f33a9', sizeBytes: 112442483),
      ModelFile(path: 'small-decoder.int8.onnx', sha256: 'acad50b5c782696e91b55914cc5ab4f756f1532f76e22aa6fc615f39fb69a8ee', sizeBytes: 262226114),
      ModelFile(path: 'small-tokens.txt', sha256: 'b34b360dbb493e781e479794586d661700670d65564001f23024971d1f2fa126', sizeBytes: 816730),
    ],
    minRamMb: 1600,
    description: 'Mejor calidad en español. Recomendado en PC; en teléfonos de gama alta es lento.',
    recommendedFor: {'windows'},
    qualityNote: 'Alta calidad',
  ),
];

ModelDescriptor? catalogById(String id) {
  for (final m in modelCatalog) {
    if (m.id == id) return m;
  }
  return null;
}

/// Perfiles de calidad y consumo. La elección final la hace el usuario.
const qualityProfiles = {
  'liviano': ['pyannote-seg-3.0', 'wespeaker-resnet34', 'whisper-tiny'],
  'equilibrado': ['pyannote-seg-3.0', 'wespeaker-resnet34', 'whisper-base'],
  'alta': ['pyannote-seg-3.0', 'wespeaker-resnet34', 'whisper-small'],
};
