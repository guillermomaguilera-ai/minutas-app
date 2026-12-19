# Importación de audio

Formato admitido: **WAV PCM de 16 bits**, mono o estéreo, cualquier frecuencia de
muestreo (se convierte internamente a 16 kHz mono). Duración mínima: 1 segundo.

No admitidos (se rechazan con un mensaje claro): MP3, M4A/AAC, OGG/Opus, WAV con
compresión (ADPCM, flotante de 32 bits). Conviértalos antes, por ejemplo:
```
ffmpeg -i reunion.m4a -ac 1 -ar 16000 -c:a pcm_s16le reunion.wav
```
Se pueden importar varios archivos en la misma reunión: se concatenan en el orden de importación.
