// Contrato mínimo para un modelo de lenguaje LOCAL. La aplicación nunca usa
// servicios remotos: la implementación real (llama.cpp vía llamadart) carga un
// archivo GGUF del dispositivo. Este contrato permite probar la lógica de
// fidelidad con un cliente simulado.

abstract class LlmClient {
  /// Identificador del modelo cargado (p. ej. "qwen3-4b-instruct-2507-q4km").
  String get modelId;

  /// Tamaño de contexto en tokens.
  int get contextSize;

  /// Respuesta en JSON restringida por [schema] (decodificación guiada por gramática).
  Future<Map<String, dynamic>> json({required String system, required String user, required Map<String, dynamic> schema, int maxTokens = 1024});

  /// Respuesta de texto libre.
  Future<String> text({required String system, required String user, int maxTokens = 512});

  /// Cancela la generación en curso (si la hay).
  void cancel();

  Future<void> dispose();
}

class LlmUnavailable implements Exception {
  LlmUnavailable(this.message);
  final String message;
  @override
  String toString() => message;
}
