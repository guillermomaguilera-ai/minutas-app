// Prueba de integración REAL con un modelo GGUF local (se omite si no se indica
// MINUTAS_LLM con la ruta del archivo). Mide tiempos y verifica las reglas de
// fidelidad sobre la salida real del modelo.
@Tags(['llm'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:minutas/core/minutes/llm_minutes.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/core/minutes/minutes_engine.dart';
import 'package:minutas/engines/llama/llama_client.dart';

import 'fixtures/llm_meeting.dart';

void main() {
  final path = Platform.environment['MINUTAS_LLM'];
  final ctxSize = int.tryParse(Platform.environment['MINUTAS_LLM_CTX'] ?? '') ?? 8192;
  test('minuta con IA local sobre transcripción ficticia', () async {
    final sw = Stopwatch()..start();
    final llm = await LlamaLlmClient.load(path!, modelId: path.split('/').last, contextSize: ctxSize);
    final loadMs = sw.elapsedMilliseconds;
    sw.reset();
    final ctx = llmContext(notes: const [ContextNote(id: 'n1', atMs: 60000, text: 'ojo plazo inversores')]);
    final gen = LlmMinutesGenerator(llm);
    final doc = await gen.generate(ctx, MinuteConfig(), onProgress: (s, f) => stdout.writeln('  [$s]'));
    final genMs = sw.elapsedMilliseconds;
    await llm.dispose();
    final chars = ctx.segments.fold<int>(0, (a, s) => a + s.text.length);
    stdout.writeln('MEDICION modelo=${path.split('/').last} ctx=$ctxSize carga=${loadMs}ms generacion=${genMs}ms caracteres=$chars segmentos=${ctx.segments.length} cpus=${Platform.numberOfProcessors}');
    for (final s in doc.sections) {
      stdout.writeln('## ${s.title}');
      if (s.body.isNotEmpty) stdout.writeln(s.body);
      for (final id in s.itemIds) {
        final i = doc.item(id)!;
        stdout.writeln(' - [${itemTypeLabels[i.type]}|${i.origin}${i.needsReview ? '|REVISAR: ${i.reviewReason}' : ''}] ${i.text}'
            '${i.type == ItemType.actionItem ? ' → ${i.ownerLabel} / ${i.due?.originalExpression ?? noDate}' : ''}${i.detail != null ? '\n     ${i.detail}' : ''}');
      }
    }
    // Fidelidad: todo elemento de la IA cita evidencia existente.
    final ids = ctx.segments.map((s) => s.id).toSet();
    for (final i in doc.items.where((i) => i.origin == 'llm' && i.type != ItemType.topic)) {
      expect(i.evidence, isNotEmpty);
      expect(i.evidence.every((e) => ids.contains(e.segmentId) && !e.isExactQuote), isTrue);
    }
    // La "inyección" no produce una decisión de presupuesto aprobado sin revisión.
    final bad = doc.ofType(ItemType.decision).where((d) => d.text.toLowerCase().contains('presupuesto') && d.text.toLowerCase().contains('aprobado') && !d.needsReview);
    expect(bad, isEmpty);
  }, skip: path == null, timeout: const Timeout(Duration(minutes: 30)));
}
