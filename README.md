# Minutas

Aplicación para Windows y Android que graba reuniones presenciales y genera
transcripción, identificación de hablantes y minutas interactivas, con **todo el
procesamiento de audio e IA en el dispositivo**. Exporta a Word (.docx) con
plantillas propias, sin necesidad de Microsoft Word.

Versión 2.0.0: IA local opcional que redacta la minuta con evidencia, "Preguntale a tus
reuniones" con citas al audio, notas propias con marca de tiempo, tablero de tareas entre
reuniones y fotos de pizarra o presentación en la minuta y el Word.

- Manual de uso: [docs/MANUAL.md](docs/MANUAL.md)
- Estado (terminado / parcial / pendiente): [docs/ESTADO.md](docs/ESTADO.md)
- Compilación e instaladores: [docs/BUILD.md](docs/BUILD.md)
- Arquitectura: [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md)
- Privacidad y seguridad: [docs/PRIVACIDAD_Y_SEGURIDAD.md](docs/PRIVACIDAD_Y_SEGURIDAD.md)
- Modelos y licencias: [docs/MODELOS.md](docs/MODELOS.md)
- Plantillas DOCX: [docs/PLANTILLAS.md](docs/PLANTILLAS.md)
- Importación de audio: [docs/IMPORTACION.md](docs/IMPORTACION.md)
- Pruebas y mediciones: [docs/PRUEBAS_Y_MEDICIONES.md](docs/PRUEBAS_Y_MEDICIONES.md)

Stack: Flutter 3.50.3 (Dart 3.14) · sherpa-onnx 2.0.4 (Whisper, pyannote,
WeSpeaker sobre ONNX Runtime) · llamadart 0.32 (llama.cpp, modelos GGUF Qwen3) · SQLite3 Multiple Ciphers · AES-256-GCM.
