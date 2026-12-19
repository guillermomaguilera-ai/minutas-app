# Modelos locales

Se instalan desde **Configuración > Modelos locales** (descarga o importación manual de
archivo/carpeta). Cada archivo se verifica con SHA-256 contra el catálogo
(`lib/engines/model_catalog.dart`). Tras instalarlos, la app funciona sin conexión.

| Modelo | Uso | Descarga | RAM mín. | Licencia |
|---|---|---|---|---|
| pyannote segmentation 3.0 | Detección de voz y turnos de hablantes | 7 MB | 300 MB | MIT |
| WeSpeaker ResNet34 (VoxCeleb) | Representación de voz (agrupar e identificar) | 27 MB | 300 MB | Apache-2.0 (datos VoxCeleb CC BY 4.0) |
| Whisper tiny int8 | Transcripción, perfil "liviano" | 116 MB | 700 MB | MIT |
| Whisper base int8 | Transcripción, perfil "equilibrado" (predeterminado en Android) | 208 MB | 1 GB | MIT |
| Whisper small int8 | Transcripción, perfil "alta" (predeterminado en Windows) | 639 MB | 1,6 GB | MIT |

Origen: versiones publicadas por el proyecto sherpa-onnx en
`https://github.com/k2-fsa/sherpa-onnx/releases` (conversiones ONNX de los modelos originales).

Requisitos mínimos sugeridos: 4 GB de RAM (perfil equilibrado), 8 GB para el perfil alta;
2 GB libres de almacenamiento más ≈ 1,9 MB por minuto de audio.

Motor de inferencia: ONNX Runtime incluido en sherpa-onnx 2.0.4 (Apache-2.0).
En Android, si el equipo está caliente o con batería baja (< 20 % sin cargar) el
procesamiento usa un solo hilo.

## Modelo de lenguaje (opcional, v2)
Redacta la minuta y responde preguntas sobre las reuniones. Se elige en
**Configuración > Modelos locales > Modelo de lenguaje** ("Ninguno" usa sólo el motor por reglas).

| Modelo | Uso | Descarga | RAM mín. | Licencia |
|---|---|---|---|---|
| Qwen3-4B-Instruct-2507 Q4_K_M (GGUF) | Predeterminado en Windows | 2,50 GB | 4,5 GB | Apache-2.0 |
| Qwen3-1.7B Q4_K_M (GGUF) | Predeterminado en Android | 1,11 GB | 2,5 GB | Apache-2.0 |

Origen: conversiones GGUF de Unsloth en Hugging Face, fijadas a una revisión concreta y
verificadas con SHA-256:
- Qwen3-4B: `3605803b982cb64aead44f6c1b2ae36e3acdb41d8e46c8a94c6533bc4c67e597`
- Qwen3-1.7B: `b139949c5bd74937ad8ed8c8cf3d9ffb1e99c866c823204dc42c0d91fa181897`

Motor: llama.cpp mediante llamadart 0.32 (MIT). Contexto: 8192 tokens en Windows, 4096 en Android.
Windows incluye CPU y Vulkan; Android usa CPU. El modelo se carga al usarlo y se libera tras 3 minutos sin uso.
También se puede importar un .gguf descargado por otro medio.
