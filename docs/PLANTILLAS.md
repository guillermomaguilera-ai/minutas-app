# Plantillas DOCX

Las plantillas son documentos .docx normales con marcadores. Se procesan sin Word.
Formato de encabezados, pies, tablas, estilos y logos se conserva.

## Campos simples `{{campo}}`
titulo, fecha, hora, lugar, objetivo, asistentes, resumen, contexto_manual,
version_minuta, estado_minuta, generado_por. También funcionan en encabezados y pies.
Alternativa: controles de contenido de Word con etiqueta `minuta:campo`.

## Bloques repetibles `{{#bloque}} … {{/bloque}}`
- Entre párrafos: los párrafos intermedios se repiten por cada elemento.
- En una fila de tabla: si la fila contiene `{{#tareas}}` … `{{/tareas}}`, se repite la fila.

| Bloque | Campos internos |
|---|---|
| participantes | nombre, organizacion, cargo |
| temas | titulo, aportes, conclusiones, inicio |
| aportes | participante, texto, tema, minuto |
| conclusiones | texto, origen, minuto |
| decisiones | texto, minuto, participante, revision |
| tareas | descripcion, responsable, plazo, plazo_original, estado, minuto |
| pendientes, riesgos | texto, tipo, minuto |
| propuestas, desacuerdos | texto, participante, minuto |

Responsable y plazo muestran "Sin asignar" / "Sin fecha definida" si no se expresaron.

## Imágenes `{{%nombre}}`
`{{%diagrama_decisiones}}` (en un párrafo propio) se reemplaza por el diagrama de decisiones en PNG.
`{{%fotos}}` (v2) se reemplaza por todas las fotos de la reunión, cada una seguida de su epígrafe y minuto
(o "Sin imágenes registradas.").

## Bloque de notas propias (v2)
`{{#notas}} … {{/notas}}` repite su contenido por cada nota, con los campos `{{texto}}`, `{{ampliacion}}` y `{{minuto}}`.

## Documentos sin marcadores
Al cargarlos, el **asistente de mapeo** lista los párrafos y permite elegir qué dato va en
cada uno (reemplazar, agregar al final o insertar después). Se guarda como nueva versión.

## Rechazos
.doc (Word 97-2003), documentos con macros, dañados o de más de 50 MB.

## Ejemplos incluidos
`assets/templates/ejecutiva.docx` y `formal.docx` (generados con `tool/make_templates.py`).
Verificados abriéndolos y convirtiéndolos a PDF con LibreOffice; **no verificados en Microsoft Word**.
