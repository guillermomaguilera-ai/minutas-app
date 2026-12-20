# Manual de uso de Minutas

## 1. Primer uso
1. Instale la app (Windows: ejecute el instalador; Android: abra el APK y permita "instalar apps desconocidas").
2. Vaya a **Configuración > Modelos locales** y elija un perfil de calidad:
   - *Liviano* (Whisper tiny): equipos con poca memoria.
   - *Equilibrado* (Whisper base): predeterminado en Android.
   - *Alta* (Whisper small): predeterminado en Windows; requiere ≈ 2,2 GB de RAM libre.
3. Descargue los tres modelos marcados como **NECESARIO** (o impórtelos desde archivo/carpeta si el equipo no tiene Internet).
   La descarga muestra origen, tamaño y licencia, y verifica la integridad.
4. Opcional: **Configuración > Crear reunión de demostración** para recorrer las funciones sin grabar
   (aparece marcada como DATOS DE DEMOSTRACIÓN).

## 2. Personas y perfiles de voz
1. **Personas > Nueva persona**: nombre, organización, cargo.
2. **Registrar autorización**: la persona lee y acepta la declaración; se guarda quién la registró y cuándo.
3. **Grabar muestra** (15–30 s de lectura natural, en silencio) o **Importar WAV**. La app evalúa duración, volumen,
   ruido y saturación; sólo guarda muestras aceptables. Se recomiendan 2–3 muestras.
4. **Crear o actualizar perfil**. Puede luego **eliminar el audio original** de las muestras: el perfil se conserva.
5. **Revocar** la autorización elimina el perfil de voz.

## 3. Reuniones
1. **Reuniones > Nueva reunión**: título, fecha y hora, lugar, objetivo, orden del día (un tema por línea),
   participantes previstos y contexto manual (se muestra separado de lo dicho).
2. **Grabar** (ícono de micrófono): confirme el aviso de consentimiento, elija micrófono, y use Iniciar, Pausar, Marcador y Detener.
   - Se ve el tiempo, el nivel de entrada y el espacio libre (≈ minutos restantes).
   - Android: sigue grabando con la pantalla bloqueada (notificación "Grabando reunión"). Ante una llamada, se pausa sola.
   - Si queda poco espacio, la grabación se detiene sola conservando lo grabado.
   - Si la app se cierra de golpe, al reabrirla se recupera la grabación y se avisa con un cartel.
   - Puede grabar en varias tandas en la misma reunión.
3. Alternativa: menú ⋮ > **Importar audio WAV** (ver IMPORTACION.md).
4. **Procesar** (ícono ✨): la app verifica modelos, memoria y espacio, y encola el trabajo. En **Resumen** se ve la etapa
   y el porcentaje real; se puede **Cancelar** o **Reintentar**. Si se cierra la app durante el proceso, se reanuda al volver.

## 4. Transcripción
- Tocar un fragmento lo reproduce. Buscar, filtrar por hablante o ver sólo fragmentos con advertencias
  (voces superpuestas, poco fiable, voz lejana, hablante incierto, posiblemente incompleto, posible duplicado).
- Menú del fragmento: **Editar texto** (se conserva el original y el historial), **Agregar nota**,
  **Corregir hablante de este fragmento**.

## 5. Hablantes
- Cada hablante detectado muestra su estado: identificado automáticamente (revisar), asignado, ambiguo o desconocido,
  con el indicador de similitud (no es una probabilidad).
- Acciones: **Confirmar**, **Asignar persona**, **Marcar desconocido**, **Renombrar**, **Fusionar con…**, **Separar fragmentos**.
- Todas las correcciones quedan en el registro. **Aplicar correcciones a la minuta** crea una nueva versión y marca los elementos afectados.

## 6. Minuta
- **Configurar y regenerar**: estructura (por temas, por participante, mixta, resumen ejecutivo, acta formal),
  nivel de detalle (5 niveles), tono (formal, ejecutivo, de trabajo) e inclusiones.
- Cada elemento indica su tipo (propuesta, opinión, desacuerdo, decisión confirmada, tarea, riesgo, pendiente…),
  quién lo dijo y botones ▶ para escuchar la evidencia.
- Tareas: responsable y plazo sólo si se expresaron; si no, "Sin asignar" / "Sin fecha definida".
  Las fechas relativas ("el viernes") se conservan tal cual y se propone una fecha que usted puede confirmar.
- Secciones: **bloquear** (no cambia al regenerar), **editar**, **regenerar sólo esta sección**, **ampliar**, **resumir**.
  Si editó una sección, antes de reemplazarla verá las diferencias y podrá conservar su versión.
- Elementos: tocar para editar tipo, texto, responsable, plazo y estado, o quitarlos. **Agregar elemento** crea uno manual.
- **Versiones**: todas quedan guardadas; **Restaurar** crea una nueva versión igual a la elegida. **Aprobar** marca la vigente como aprobada.

## 7. Visualizaciones
Tarjetas, mapa conceptual, línea de tiempo, tablero de tareas (mover entre Pendiente / En curso / Completada),
diagrama de decisiones y participación. Filtros por participante y por tipo. **Alternativa en texto** para lectores
de pantalla o para copiar. Todas salen de la misma minuta: un cambio se refleja en todas.

## 8. Exportar a Word
Pestaña **Exportar**: elija plantilla (ejecutiva o formal de ejemplo, o las suyas), revise las advertencias
(borrador, elementos sin revisar) y **Exportar a Word (.docx)**. La vista previa no muestra la paginación final.
Para sus propias plantillas ver PLANTILLAS.md y **Plantillas > Cargar .docx**.

## 9. Copias de seguridad y otro dispositivo
**Configuración > Copias de seguridad y transferencia**:
- **Copia completa** o **exportar reuniones seleccionadas** a un archivo .minuta cifrado con contraseña (se verifica al crearlo).
- **Verificar un paquete**.
- **Importar**: muestra qué contiene; las reuniones idénticas se omiten y las que difieren se pueden omitir o importar como copia.
  Nunca se sobrescribe nada.

## 10. Almacenamiento, glosario y retención
- **Glosario**: forma correcta y variantes (p. ej. "a certis" → ACERTIS); se aplica al procesar.
- **Retención**: borrar automáticamente el audio con más de N días (texto y minutas se conservan).

## 11. Problemas frecuentes
| Problema | Solución |
|---|---|
| "Falta instalar el modelo…" | Configuración > Modelos locales |
| "Memoria disponible insuficiente" | Cierre otras apps o use el perfil liviano |
| No se detecta sonido | Revise el micrófono elegido y los permisos del sistema |
| Hablante mal identificado | Pestaña Hablantes > Asignar persona; mejore las muestras de voz |
| Formato de audio no admitido | Convierta a WAV PCM 16 bits |
| "Redactar con IA local" deshabilitado | Instale y elija un modelo de lenguaje en Configuración > Modelos locales |
| La IA local tarda mucho | Normal en equipos sin GPU; en Android use el modelo 1.7B o el motor por reglas |
| Windows advierte al instalar (SmartScreen) | El instalador no está firmado con certificado de código: "Más información > Ejecutar de todas formas" |

## 12. Novedades de la versión 2

### IA local para redactar la minuta (opcional)
1. **Configuración > Modelos locales > Modelo de lenguaje**: descargue el recomendado (Windows: Qwen3-4B, 2,5 GB;
   Android: Qwen3-1.7B, 1,1 GB) o importe un .gguf.
2. En la pestaña **Minuta**, **Redactar con IA local**. Tarda varios minutos según el equipo y el largo de la reunión
   (barra de progreso y botón para cancelar). Las secciones que usted editó se conservan.
3. Los elementos de la IA llevan la etiqueta "IA local" y sus citas a la transcripción. Las decisiones sin respaldo explícito
   quedan marcadas "a revisar". Si el modelo falla, la minuta se genera con el motor por reglas y se avisa.

### Preguntale a tus reuniones
Sección **Preguntar** del menú. Escriba la pregunta ("¿qué decidimos sobre el proveedor de paneles?").
**Preguntar** redacta una respuesta con la IA local citando las fuentes; **Sólo buscar** lista los fragmentos sin IA.
Cada fuente tiene ▶ para escuchar ese momento y un botón para abrir la reunión en ese punto.
Si no hay respaldo en las reuniones, lo dice y no inventa.

### Notas propias y fotos durante la reunión
- Mientras graba, escriba una nota en el campo **Nota** y pulse Enviar: queda anclada al minuto exacto.
- **Foto**: en Android abre la cámara; en Windows pega una captura del portapapeles (Win+Shift+S) o elige un archivo.
- Después, pestaña **Notas y fotos** de la reunión: editar, borrar, cambiar epígrafe o minuto.
- En la minuta aparecen las secciones "Notas propias" e "Imágenes de la reunión"; en Word, con las plantillas de ejemplo.

### Tablero de tareas
Sección **Tareas** del menú: todas las tareas de todas las reuniones. Filtros Abiertas / Vencidas / Todas / Completadas
y por persona; vista lista o columnas (arrastrar para cambiar estado). Tocar una tarea permite cambiar estado,
responsable y plazo (queda registrado como nueva versión de la minuta). Al iniciar una reunión con las mismas personas,
aparece la tarjeta **Pendientes de reuniones anteriores**.

### Demostración completa
**Configuración > Crear demostración completa (con audio y voces)** crea un proyecto ficticio para conocer toda la app:
personas con perfil de voz, tres reuniones con audio sintético que se procesan de verdad en su equipo, notas, fotos,
tareas que pasan de una reunión a otra y búsqueda. Requiere los modelos de voz y de transcripción instalados.
Todo queda marcado como demostración y se puede borrar.
