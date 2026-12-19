# Privacidad y seguridad

## Principios
- Todo el procesamiento (transcripción, diarización, identificación, minutas) ocurre en el dispositivo.
- Sin cuentas, sin telemetría, sin claves de API.
- Red: sólo descarga de modelos iniciada por el usuario, desde la URL oficial mostrada, con verificación SHA-256.

## Cifrado
| Dato | Protección |
|---|---|
| Base de datos (reuniones, transcripciones, minutas, correcciones) | SQLite3 Multiple Ciphers (`PRAGMA key`), clave derivada por HKDF de la clave maestra |
| Audio de reuniones, muestras de voz, plantillas | AES-256-GCM por archivo + SHA-256 del contenido en claro (detecta alteraciones) |
| Perfiles de voz (vectores) | AES-256-GCM dentro de la base cifrada |
| Clave maestra | Almacén seguro del sistema: Android Keystore (flutter_secure_storage) / Windows DPAPI-Credential Manager |
| Paquetes .minuta | AES-256-GCM con clave PBKDF2-SHA256 (210.000 iteraciones) a partir de la contraseña |

Si el cifrado de la base no estuviera disponible, la app lo muestra en un aviso permanente (no falla en silencio).

## Límites conocidos (amenazas no cubiertas)
- El **segmento que se está grabando** (hasta 60 s) existe en claro en la carpeta privada de la app hasta que se detiene la grabación y se cifra. Tras un cierre inesperado, se cifra al reabrir.
- Para reproducir audio se crea una copia descifrada temporal en la carpeta privada `tmp`, que se borra al cerrar la reunión y al iniciar la app.
- Un atacante con acceso al usuario de Windows desbloqueado (o a un Android rooteado) puede obtener la clave del almacén del sistema.
- Si se pierde la clave del dispositivo (p. ej. reinstalación de Windows), los datos locales no se pueden recuperar: use copias de seguridad .minuta.
- Las copias automáticas de Android están desactivadas (`allowBackup=false`, reglas de extracción excluyen todo).

## Consentimiento y datos biométricos
- Antes de cada grabación se exige confirmar el aviso de consentimiento.
- Los perfiles de voz requieren una autorización registrada (texto, quién la registró, fecha). Revocarla elimina el perfil.
- Se puede borrar el audio original de una muestra conservando el perfil.
- Los fragmentos de reuniones nunca se agregan automáticamente a un perfil.
- Las puntuaciones son indicadores técnicos de similitud, no probabilidades. **No usar para autenticación.**
- Los paquetes incluyen perfiles de voz sólo si se marca explícitamente (o en copia completa).

## Retención y borrado
- Borrado de reunión: elimina audio, transcripción, minutas, correcciones y archivos.
- Retención configurable del audio (30/90/180/365 días); conserva texto y minutas.
- Al desinstalar en Windows los datos (`%APPDATA%\ar.acertis\minutas`) se conservan a propósito; bórrelos manualmente si corresponde.

## Validación de archivos importados
- Audio: sólo WAV PCM 16 bits; se rechazan MP3/M4A/OGG y WAV no PCM con mensaje claro.
- Plantillas: se rechazan .doc, documentos con macros (`vbaProject.bin`, tipos *macroEnabled*), dañados, > 50 MB o con rutas sospechosas.
- Paquetes: contraseña, autenticación GCM de cada entrada, SHA-256 de cada archivo, límite de tamaño; nunca sobrescriben datos.
- La transcripción se trata como datos: el generador de minutas no ejecuta instrucciones contenidas en lo dicho.

## Versión 2 (IA local, búsqueda y fotos)
- El modelo de lenguaje corre en el equipo (llama.cpp). Ni la transcripción, ni las preguntas, ni las respuestas salen del dispositivo.
  La única conexión es la descarga del modelo, cuando el usuario la pide.
- La transcripción se envía al modelo entre delimitadores, con `<` y `>` escapados, y con la instrucción de ignorar órdenes
  contenidas en los datos. Además, ninguna decisión del modelo se acepta sin un fragmento citado que la respalde
  (una prueba incluye una frase de inyección y verifica que no genera una decisión).
- El índice de búsqueda vive dentro de la misma base cifrada (no hay archivo de índice aparte).
- Las fotos se guardan cifradas (AES-256-GCM) como el audio; las miniaturas se descifran sólo en memoria.
