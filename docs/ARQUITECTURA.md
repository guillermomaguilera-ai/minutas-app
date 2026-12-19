# Arquitectura

## Decisión principal
Flutter (una sola base de código para Windows y Android) + motores nativos locales
vía FFI (sherpa-onnx sobre ONNX Runtime). No hay servidor Python ni servicios
remotos en tiempo de ejecución. La única conexión de red es la descarga de modelos
que el usuario inicia.

## Capas
```
lib/
  core/            Dominio puro (sin Flutter): se prueba con flutter test
    model/         Entidades: Meeting, Person, VoiceProfile, ConsentRecord, AudioAsset,
                   SpeakerCluster, TranscriptSegment, CorrectionRecord, ProcessingJob,
                   TemplateRecord, ExportJobRecord, GlossaryTerm, Marker
    db/            SQLite cifrada + migraciones versionadas (PRAGMA user_version) + repositorio
    crypto/        Vault: AES-256-GCM, HKDF (clave de la base), PBKDF2 (paquetes)
    storage/       FileStore: archivos cifrados con SHA-256 del contenido, escritura atómica
    audio/         WAV, grabador por segmentos con manifiesto y recuperación
    jobs/          Cola persistente (pendiente, ejecutándose, interrumpido, completado, fallido, cancelado)
    engines/       Contratos reemplazables (Diarizer, SpeakerEmbedder, Transcriber, VAD),
                   pipeline por bloques e identificación de hablantes con umbrales
    minutes/       MinuteDocument (estructura única), generador por reglas, edición/merge/diff, fechas
    docx/          Motor de plantillas DOCX (sin Word ni COM) y mapeo de la minuta a campos
    transfer/      Paquetes .minuta cifrados, vista previa de conflictos, importación sin sobrescritura
    i18n/          Textos (español; preparado para más idiomas)
  engines/         Implementaciones: sherpa-onnx, catálogo y gestor de modelos (descarga, SHA-256)
  platform/        Micrófono (record), servicio en primer plano Android, clave en almacén seguro,
                   información del sistema (espacio, RAM, batería, temperatura)
  app/             Composición de servicios, procesadores de la cola, datos de demostración
  ui/              Pantallas Flutter
```

## Flujo
1. Grabación → segmentos WAV de 60 s + `recording.json` (manifiesto atómico).
2. Al detener (o al recuperar tras un cierre) los segmentos se cifran en el almacén.
3. Cola `process_meeting` (en un *isolate*): diarización por bloques de 10 min con
   solapamiento de 10 s, enlace de hablantes entre bloques por similitud, identificación
   contra perfiles (umbral 0,55 y margen 0,08; si no, desconocido o ambiguo), transcripción
   Whisper por fragmentos ≤ 25 s, glosario y marcas de calidad.
4. Se guarda una **versión** de transcripción; luego `generate_minutes` crea la minuta v1.
5. Correcciones (texto, hablante por fragmento o en toda la reunión, fusión, separación) quedan
   registradas y pueden aplicarse a la minuta como nueva versión (marca elementos a revisar).

## Motor de minutas (contrato `MinutesGenerator`)
Implementación actual `rules-es-1`: extracción por reglas en español. Clasifica oraciones
con marcadores explícitos (propuesta, desacuerdo, decisión, tarea, riesgo, pregunta…);
bloquea decisiones condicionales o interrogativas; asigna responsables sólo si hay
compromiso en primera persona o un nombre conocido con "se encarga"; conserva la
expresión original de las fechas relativas y propone una fecha sin confirmar.
Un adaptador para un LLM local (p. ej. llama.cpp) puede agregarse implementando el mismo
contrato: **pendiente**, ver ESTADO.md.

## Internacionalización
Los textos de la interfaz pasan por `tr()` (`lib/core/i18n/strings.dart`). Para otro idioma:
agregar un mapa con las mismas claves y registrar el código. El generador por reglas es
específico del español; otro idioma requiere otra implementación del contrato. Parte de
los textos de pantallas todavía están escritos directamente en español (pendiente migrarlos a `tr()`).

## Versión 2
- `core/llm/llm_client.dart`: contrato `LlmClient` (JSON con esquema, texto, cancelar). Implementación
  `engines/llama/llama_client.dart` (llamadart). `app/llm_service.dart` carga el modelo bajo demanda y lo libera sin uso.
- `core/minutes/llm_minutes.dart`: `LlmMinutesGenerator` parte de la minuta por reglas, pide al modelo elementos por
  bloques de transcripción con un esquema cuyo campo `segmentos` es un enum de los ids reales, valida (evidencia,
  decisión explícita, responsable conocido, fechas con el intérprete de la v1), fusiona sin perder decisiones/tareas
  explícitas de las reglas, amplía notas y redacta resumen y títulos. Id del motor: `llm-local:<modelo>+rules-es-1`.
- `core/search/meeting_search.dart`: consulta FTS5 (`search_index`, bm25) y respuesta con citas F1..Fn restringidas por esquema.
- `core/tasks/task_board.dart`: tablero leído de la última versión de cada minuta; los cambios guardan una versión nueva.
- Base de datos v2: tablas `photos` y `search_index` (FTS5, `unicode61 remove_diacritics 2`); el índice se reconstruye
  al migrar y se actualiza al guardar transcripciones, ediciones y notas.
- Fotos: `AppServices.addPhoto` decodifica, orienta y reduce en un isolate, y guarda el JPEG cifrado como asset `photo`.
