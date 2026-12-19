// Cliente de modelo de lenguaje local basado en llama.cpp (paquete llamadart, MIT).
// Carga un archivo GGUF ya instalado y verificado por el gestor de modelos. No
// descarga nada: la ruta siempre es local. llamadart ejecuta la inferencia en un
// hilo de trabajo nativo, por lo que la interfaz no se bloquea.

import 'dart:io';

import 'package:llamadart/llamadart.dart';

import '../../core/llm/llm_client.dart';

class LlamaLlmClient implements LlmClient {
  LlamaLlmClient._(this._engine, this.modelId, this.contextSize);
  final LlamaEngine _engine;
  @override
  final String modelId;
  @override
  final int contextSize;

  static Future<LlamaLlmClient> load(String path, {required String modelId, int contextSize = 8192, int? threads}) async {
    if (!File(path).existsSync()) throw LlmUnavailable('No se encontró el modelo de lenguaje en el dispositivo.');
    final t = threads ?? Platform.numberOfProcessors.clamp(1, 8);
    final engine = await LlamaEngine.load(
      LlamaModel(ModelSource.path(path)),
      params: ModelParams(contextSize: contextSize, numberOfThreads: t, numberOfThreadsBatch: t, device: ComputeDevice.cpu),
    );
    return LlamaLlmClient._(engine, modelId, contextSize);
  }

  List<LlamaChatMessage> _messages(String system, String user) => [
        LlamaChatMessage.fromText(role: LlamaChatRole.system, text: system),
        LlamaChatMessage.fromText(role: LlamaChatRole.user, text: user),
      ];

  @override
  Future<Map<String, dynamic>> json({required String system, required String user, required Map<String, dynamic> schema, int maxTokens = 1024}) {
    return _engine.createStructuredJson<Map<String, dynamic>>(
      _messages(system, user),
      output: LlamaStructuredOutput.jsonSchema(schema: schema, decoder: (o) => Map<String, dynamic>.from(o)),
      params: GenerationParams(maxTokens: maxTokens, temp: 0.2, topP: 0.9),
      enableThinking: false,
    );
  }

  @override
  Future<String> text({required String system, required String user, int maxTokens = 512}) async {
    final r = await _engine.create(_messages(system, user), params: GenerationParams(maxTokens: maxTokens, temp: 0.3, topP: 0.9), enableThinking: false).text();
    return r.trim();
  }

  @override
  void cancel() => _engine.cancelGeneration();

  @override
  Future<void> dispose() => _engine.dispose();
}
