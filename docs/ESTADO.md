# Estado del proyecto (versión 1.0.0, 19/12/2026)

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

## Parcial (implementado pero sin verificar en el entorno real)
- **Android en teléfono real**: el APK compila, pero no se probó en un dispositivo (grabación con pantalla bloqueada,
  interrupción por llamadas, servicio en primer plano, permisos, rendimiento y temperatura).
- **Windows**: ver la última ejecución del flujo de GitHub Actions; las APIs de espacio/RAM por FFI y el almacén seguro
  de Windows no se probaron en un equipo de usuario.
- **Calidad con reuniones reales**: medido sólo con voces sintéticas.
- **DOCX en Microsoft Word**: verificado sólo con LibreOffice.
- **Internacionalización**: arquitectura lista, pero parte de los textos de pantallas aún no pasan por `tr()`.

## Pendiente
- Motor de minutas con un modelo de lenguaje local (adaptador al contrato `MinutesGenerator`); hoy es por reglas.
- Importación de MP3/M4A/OGG (hoy sólo WAV PCM 16 bits).
- Firma de código del instalador de Windows y clave de publicación de Android (configuración lista, faltan los certificados).
- APK para teléfonos de 32 bits (excluido para reducir tamaño).
- Edición de la transcripción para dividir o unir fragmentos.
