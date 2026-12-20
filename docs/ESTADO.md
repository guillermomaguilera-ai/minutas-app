# Estado del proyecto (versión 2.1.0, 20/12/2026)

## Versión 2.1.0
- **Demostración completa** (Configuración > Crear demostración completa): 3 personas ficticias con perfil de voz
  (voz sintética Piper), 3 reuniones encadenadas de un proyecto inventado con audio sintético de 4 voces, notas propias
  y fotos de pizarra dibujadas. Se procesa con el pipeline real. Todo queda marcado como demostración.
  Medido con modelos reales en Linux (whisper small, sin IA local): 107 s para las 3 reuniones; las 3 personas
  identificadas en las 3 reuniones y la voz sin perfil quedó desconocida; en la 3.ª reunión una voz se partió en dos
  grupos y uno quedó "ambiguo" (se corrige en la pestaña Hablantes). Audio generado con `tool/make_demo_audio.py`.
- **Corrección importante (presente desde v1)**: guardar una reunión, persona o grupo de hablantes usaba
  `INSERT OR REPLACE`, que borra y recrea la fila y dispara `ON DELETE CASCADE` (podía borrar audio, notas, trabajos o
  autorizaciones asociadas). Ahora se actualiza en el lugar (`ON CONFLICT DO UPDATE`). Prueba `test/upsert_test.dart`.
- Reglas de minuta: detecta tareas con "me comprometo" y "voy a contactar/consultar/…", y preguntas que la
  transcripción escribió sin signos ("Quién puede…").

## Corrección 2.0.2
- Al terminar de descargar un modelo .tar.bz2 grande (Whisper small, 610 MB) la ventana quedaba "No responde"
  durante la descompresión. Ahora la descompresión y la verificación SHA-256 corren en otro isolate y la tarjeta
  muestra "Descomprimiendo…" y "Verificando…" (prueba `test/model_install_test.dart`).

## Corrección 2.0.1
- Las pantallas que se abren encima de la principal (Modelos locales, Glosario, Almacenamiento, Copias de seguridad,
  Acerca de, y abrir una reunión desde la lista) quedaban en gris en la app instalada: el estado compartido no llegaba
  a esas pantallas. Corregido en `main.dart` y cubierto por una prueba que abre cada una.
- "database disk image is malformed" al abrir: dos procesos escribieron la misma base por caminos distintos
  (una copia abierta desde otra app con carpetas virtualizadas de Windows) y el registro WAL quedó ajeno a la base.
  Ahora: (a) una sola instancia por carpeta de datos (archivo de bloqueo); (b) al abrir, si hay un WAL pendiente se
  toma una instantánea; si la base no pasa la verificación, se guarda una copia en `respaldos/` y se recupera sin el WAL
  ajeno (se pierden sólo segundos sin consolidar) o reconstruyendo el índice de búsqueda; nunca se borra sin copiar.
  Probado con una simulación del daño (`test/db_recovery_test.dart`).

## Novedades de la versión 2.0.0 (verificadas con pruebas en Linux)
- **IA local que redacta la minuta (opcional)**: modelo de lenguaje GGUF (Qwen3) ejecutado con llama.cpp
  (llamadart) en el propio equipo. Cada elemento debe citar fragmentos reales de la transcripción
  (la salida está restringida por esquema JSON a los identificadores existentes); se descartan los que no
  citan nada, una "decisión" sin respaldo explícito baja a propuesta/pendiente o queda "a revisar",
  el responsable debe ser un hablante o persona conocida. Si el modelo no está o falla, se usa el motor
  por reglas de la v1. Medido con un modelo real (ver PRUEBAS_Y_MEDICIONES.md).
- **Preguntale a tus reuniones**: índice de búsqueda FTS5 dentro de la base cifrada (sin acentos ni
  mayúsculas); respuesta redactada por la IA local sólo con citas a fragmentos recuperados, cada una con
  botón para escuchar ese momento del audio. Sin modelo, muestra los fragmentos encontrados.
- **Notas propias** con marca de tiempo durante la grabación (o agregadas después); en la minuta aparecen
  textuales con lo que se decía en ese momento y, con IA local, una ampliación marcada como "no es una cita".
- **Tablero de tareas entre reuniones**: todas las tareas de todas las minutas, filtros por estado y persona,
  vista lista o columnas; cambiar estado/responsable/plazo guarda una nueva versión de la minuta.
  Al grabar o abrir una reunión con las mismas personas se muestran sus pendientes anteriores.
- **Fotos de pizarra o presentación**: cámara (Android), portapapeles/captura o archivo (Windows); se
  orientan, reducen a 2000 px, se guardan cifradas, ancladas a un minuto, y aparecen en la minuta y en el
  Word (`{{%fotos}}`). Se incluyen en los paquetes .minuta.
- Migración automática de bases v1 a v2 (probada).


## Terminado y verificado con pruebas
- Base de datos cifrada con migraciones versionadas; archivos cifrados con verificación de integridad.
- Grabación por segmentos con recuperación tras cierre, pausa/reanudación, marcadores, selección de micrófono,
  nivel de entrada, espacio libre y detención por poco espacio.
- Cola persistente de trabajos con progreso real, cancelación, reintentos y reanudación tras reinicio.
- Pipeline local: diarización por bloques, identificación contra perfiles con umbrales (desconocido/ambiguo),
  transcripción Whisper por fragmentos, glosario y marcas de calidad (prueba de integración real con modelos).
- Perfiles de voz con autorización registrada, evaluación de calidad de muestras, borrado del audio original y revocación.
- Correcciones de hablantes (fragmento, reunión, fusión, separación) y de texto, con registro e historial.
- Minutas: 5 estructuras, 5 niveles, 3 tonos, inclusiones, reglas de fidelidad, evidencia, versiones, restauración,
  aprobación, bloqueo de secciones, regeneración parcial con diferencias.
- Visualizaciones (6) derivadas de la misma minuta, con filtros y alternativa en texto.
- Exportación DOCX sin Word: campos, bloques, filas de tabla, encabezados/pies, imagen del diagrama;
  asistente de mapeo; rechazo de macros y .doc; dos plantillas de ejemplo.
- Paquetes .minuta cifrados (copia completa o selección) con verificación, vista previa y conflictos sin sobrescritura.
- Interfaz completa (todas las pantallas) recorrida por una prueba automática.
- APK Android arm64 compilado.
- Instalador de Windows (Inno Setup, por usuario) compilado y publicado como versión v1.0.0 en el repositorio.

## Parcial (implementado pero sin verificar en el entorno real)
- **Android en teléfono real**: el APK compila, pero no se probó en un dispositivo (grabación con pantalla bloqueada,
  interrupción por llamadas, servicio en primer plano, permisos, rendimiento y temperatura).
- **Windows**: compilado en GitHub Actions (29/29 pruebas en Windows, prueba de arranque de 20 s), instalado y abierto
  en la laptop del usuario el 19/12/2026 sin errores. Falta recorrer grabación y procesamiento reales en ese equipo.
- **Calidad con reuniones reales**: medido sólo con voces sintéticas.
- **DOCX en Microsoft Word**: verificado sólo con LibreOffice.
- **Internacionalización**: arquitectura lista, pero parte de los textos de pantallas aún no pasan por `tr()`.

- **IA local en Android y en Windows**: medida sólo en Linux x86-64 (CPU). No medida en un teléfono real
  (tiempo, memoria, temperatura) ni con aceleración Vulkan en Windows.
- **Fotos con la cámara**: el flujo usa la cámara del sistema; no probado en un teléfono real.
  Fotos en Word: verificadas sólo con LibreOffice.

## Pendiente
- Chat con varias preguntas encadenadas (hoy cada pregunta es independiente).
- Importación de MP3/M4A/OGG (hoy sólo WAV PCM 16 bits).
- Firma de código del instalador de Windows y clave de publicación de Android (configuración lista, faltan los certificados).
- APK para teléfonos de 32 bits (excluido para reducir tamaño).
- Edición de la transcripción para dividir o unir fragmentos.
