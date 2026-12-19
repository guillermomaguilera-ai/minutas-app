# Pruebas y mediciones

Todo lo de esta página se ejecutó realmente en el entorno de desarrollo
(Linux x86-64, 4 núcleos, 15 GB de RAM) el 19/12/2026, salvo donde se indica.

## Pruebas automáticas (`flutter test`): 30 de 30 pasan
| Archivo | Cubre | Resultado |
|---|---|---|
| test/minutes_engine_test.dart | Clasificación, decisiones condicionales, responsables, "Sin asignar", fechas relativas, evidencia, regeneración con bloqueos y diferencias | 9/9 |
| test/core_test.dart | Migraciones, cifrado de base (sin texto plano en disco; clave incorrecta falla), almacén con integridad, WAV, recuperación de grabación, cola (interrupción, reintento, cancelación), correcciones de hablantes | 11/11 |
| test/docx_test.dart | Campos, bloques, filas de tabla, encabezado/pie, imagen, rechazo de macros/.doc, asistente de mapeo | 5/5 |
| test/transfer_test.dart | Paquete cifrado, contraseña incorrecta, conflictos, importar como copia sin sobrescribir | 2/2 |
| test/app_smoke_test.dart | Arranque real de servicios con base cifrada, reunión de demostración, DOCX con las dos plantillas, navegación de todas las pantallas, pestañas y visualizaciones | 2/2 |
| test/integration/pipeline_integration_test.dart | Pipeline real con modelos (ver abajo) | 1/1 |

## Integración real con modelos
Audio sintético en español (voces TTS Piper, 4 hablantes, 37,7 s; 3 registrados con perfil, 1 no registrado).
Modelos: pyannote 3.0 + WeSpeaker ResNet34 + Whisper small int8.

| Medida | Resultado |
|---|---|
| Tiempo total | 21,0 s (diarización 4,9 s; transcripción 15,5 s) → 0,56 × tiempo real |
| Identificación | 3 de 3 registrados identificados (similitud 0,88–0,92); el no registrado quedó **desconocido** (0,25) |
| Atribución correcta por tiempo | 96,5 % (corrida previa con la misma prueba) |
| Memoria del proceso (corrida de viabilidad en Python con los mismos modelos) | ≈ 1,1 GB |

**Limitación importante:** son voces sintéticas en condiciones ideales. No representan
reuniones reales (ruido, superposición, micrófono lejano, acentos). Falta medir con grabaciones reales.

## Compilación
- APK Android arm64 de publicación: compilado (54,7 MB), firmado con la clave de depuración local.
  Permisos verificados con `aapt`: micrófono, servicio en primer plano (micrófono), notificaciones, wake lock, Internet.
- **No probado en un teléfono real** (el entorno no tiene emulador con aceleración).
- Windows (GitHub Actions, windows-latest): 29/29 pruebas, compilación, instalador y prueba de arranque de 20 s: correctos. Instalado y abierto en la laptop del usuario sin errores.

## DOCX
Las dos plantillas de ejemplo, completadas, se convirtieron a PDF con LibreOffice y se revisaron
visualmente (encabezado con logo, pie con número de página, filas variables, imagen, negritas conservadas).
**No se verificó en Microsoft Word.**
