// Ciclo de vida del modelo de lenguaje local: se carga a demanda (sólo si el
// usuario lo instaló y no lo desactivó), se comparte entre la generación de
// minutas y las preguntas, y se libera tras unos minutos sin uso para devolver
// la memoria al sistema.

import 'dart:async';
import 'dart:io';

import '../core/engines/contracts.dart';
import '../core/llm/llm_client.dart';
import '../engines/llama/llama_client.dart';
import '../engines/model_catalog.dart';
import '../engines/model_manager.dart';
import '../core/db/repository.dart';

typedef LlmLoader = Future<LlmClient> Function(String path, ModelDescriptor m, int contextSize);

class LlmService {
  LlmService(this.repo, this.models, {LlmLoader? loader, this.idle = const Duration(minutes: 3)})
      : _loader = loader ?? ((path, m, ctx) => LlamaLlmClient.load(path, modelId: m.version, contextSize: ctx));
  final Repository repo;
  final ModelManager models;
  final LlmLoader _loader;
  final Duration idle;
  LlmClient? _client;
  String? _clientModel;
  Future<LlmClient>? _loading;
  Timer? _idleTimer;
  int _users = 0;

  /// Modelo elegido: el de la configuración o, si no hay, el recomendado para la plataforma.
  ModelDescriptor? get selected {
    final v = repo.setting('llm.model');
    if (v == 'none') return null;
    if (v != null) return catalogById(v);
    return catalogById(Platform.isAndroid ? 'llm-qwen3-1.7b' : 'llm-qwen3-4b');
  }

  bool get enabled => repo.setting('llm.model') != 'none';

  int get contextSize => Platform.isAndroid ? 4096 : 8192;

  /// Devuelve el descriptor si el modelo elegido está instalado y verificado (por tamaño).
  Future<ModelDescriptor?> installedSelected() async {
    final m = selected;
    if (m == null) return null;
    final st = await models.state(m);
    return st.status == ModelStatus.installed ? m : null;
  }

  /// Ejecuta [body] con el modelo cargado. Lanza [LlmUnavailable] si no está instalado.
  Future<T> use<T>(Future<T> Function(LlmClient llm) body) async {
    final m = await installedSelected();
    if (m == null) throw LlmUnavailable('El modelo de lenguaje local no está instalado (Configuración > Modelos).');
    _idleTimer?.cancel();
    _users++;
    try {
      if (_client != null && _clientModel != m.id) {
        await _client!.dispose();
        _client = null;
      }
      if (_client == null) {
        _loading ??= _loader(models.filePath(m, m.files.single.path), m, contextSize);
        try {
          _client = await _loading!;
          _clientModel = m.id;
        } finally {
          _loading = null;
        }
      }
      return await body(_client!);
    } finally {
      _users--;
      if (_users == 0) _idleTimer = Timer(idle, release);
    }
  }

  void cancel() => _client?.cancel();

  Future<void> release() async {
    _idleTimer?.cancel();
    if (_users > 0) return;
    final c = _client;
    _client = null;
    _clientModel = null;
    await c?.dispose();
  }
}
