"""Genera las plantillas DOCX de ejemplo (herramienta de desarrollo, no se distribuye).
Uso: python tool/make_templates.py assets/templates"""
import sys, os, io
from docx import Document
from docx.shared import Cm, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.oxml.ns import qn
from docx.oxml import OxmlElement
from PIL import Image, ImageDraw, ImageFont

out = sys.argv[1]; os.makedirs(out, exist_ok=True)

def logo(color):
    im = Image.new('RGB', (360, 120), 'white'); d = ImageDraw.Draw(im)
    d.rounded_rectangle([4, 4, 356, 116], 18, outline=color, width=6)
    try: f = ImageFont.truetype('DejaVuSans-Bold.ttf', 44)
    except Exception: f = ImageFont.load_default()
    d.text((180, 60), 'SU LOGO', fill=color, font=f, anchor='mm')
    b = io.BytesIO(); im.save(b, 'PNG'); b.seek(0); return b

def page_number(par):
    r = par.add_run()
    for kind, text in (('begin', None), (None, 'PAGE'), ('end', None)):
        if kind:
            e = OxmlElement('w:fldChar'); e.set(qn('w:fldCharType'), kind); r._r.append(e)
        else:
            e = OxmlElement('w:instrText'); e.set(qn('xml:space'), 'preserve'); e.text = text; r._r.append(e)

def setup(doc, color, title_text):
    s = doc.sections[0]
    s.top_margin, s.bottom_margin, s.left_margin, s.right_margin = Cm(2.5), Cm(2), Cm(2.5), Cm(2)
    st = doc.styles['Normal']; st.font.name = 'Calibri'; st.font.size = Pt(10.5)
    h = s.header.paragraphs[0]; h.add_run().add_picture(logo(color), width=Cm(3.2))
    h.add_run('\t\t' + title_text + ' · {{titulo}}').font.size = Pt(9)
    f = s.footer.paragraphs[0]; f.alignment = WD_ALIGN_PARAGRAPH.CENTER
    f.add_run('Minuta {{version_minuta}} ({{estado_minuta}}) · Página ').font.size = Pt(8)
    page_number(f)

def table(doc, headers, row, color):
    t = doc.add_table(rows=2, cols=len(headers)); t.style = 'Table Grid'
    for i, h in enumerate(headers):
        c = t.rows[0].cells[i]; c.text = ''; r = c.paragraphs[0].add_run(h); r.bold = True
    for i, v in enumerate(row): t.rows[1].cells[i].text = v
    return t

# ---- Ejecutiva ----
doc = Document(); setup(doc, (20, 90, 160), 'Minuta ejecutiva')
doc.add_heading('{{titulo}}', 0)
p = doc.add_paragraph(); p.add_run('Fecha: ').bold = True; p.add_run('{{fecha}}   '); p.add_run('Lugar: ').bold = True; p.add_run('{{lugar}}')
p = doc.add_paragraph(); p.add_run('Objetivo: ').bold = True; p.add_run('{{objetivo}}')
p = doc.add_paragraph(); p.add_run('Asistentes: ').bold = True; p.add_run('{{asistentes}}')
doc.add_heading('Resumen ejecutivo', 1); doc.add_paragraph('{{resumen}}')
doc.add_heading('Decisiones', 1)
doc.add_paragraph('{{#decisiones}}'); doc.add_paragraph('{{texto}} (min. {{minuto}}) {{revision}}', style='List Bullet'); doc.add_paragraph('{{/decisiones}}')
doc.add_heading('Tareas y próximos pasos', 1)
table(doc, ['Tarea', 'Responsable', 'Plazo', 'Estado'], ['{{#tareas}}{{descripcion}}', '{{responsable}}', '{{plazo}}', '{{estado}}{{/tareas}}'], None)
doc.add_heading('Asuntos pendientes', 1)
doc.add_paragraph('{{#pendientes}}'); doc.add_paragraph('{{texto}}', style='List Bullet'); doc.add_paragraph('{{/pendientes}}')
doc.add_heading('Notas propias', 1)
doc.add_paragraph('{{#notas}}'); doc.add_paragraph('{{texto}} (min. {{minuto}}). {{ampliacion}}', style='List Bullet'); doc.add_paragraph('{{/notas}}')
doc.add_heading('Diagrama de decisiones y próximos pasos', 1); doc.add_paragraph('{{%diagrama_decisiones}}')
doc.add_heading('Imágenes de la reunión', 1); doc.add_paragraph('{{%fotos}}')
doc.save(os.path.join(out, 'ejecutiva.docx'))

# ---- Formal (acta) ----
doc = Document(); setup(doc, (120, 30, 30), 'Acta de reunión')
h = doc.add_heading('ACTA DE REUNIÓN', 0); h.alignment = WD_ALIGN_PARAGRAPH.CENTER
doc.add_paragraph('{{titulo}}').alignment = WD_ALIGN_PARAGRAPH.CENTER
t = doc.add_table(rows=4, cols=2); t.style = 'Table Grid'
for i, (k, v) in enumerate([('Fecha y hora', '{{fecha}} {{hora}}'), ('Lugar', '{{lugar}}'), ('Objetivo', '{{objetivo}}'), ('Estado', '{{estado_minuta}} — {{version_minuta}}')]):
    t.rows[i].cells[0].text = k; t.rows[i].cells[1].text = v
doc.add_heading('1. Asistentes', 1)
table(doc, ['Nombre', 'Organización', 'Cargo'], ['{{#participantes}}{{nombre}}', '{{organizacion}}', '{{cargo}}{{/participantes}}'], None)
doc.add_heading('2. Orden del día y desarrollo', 1)
doc.add_paragraph('{{#temas}}'); doc.add_heading('{{titulo}} (desde {{inicio}})', 2); doc.add_paragraph('{{aportes}}'); doc.add_paragraph('{{/temas}}')
doc.add_heading('3. Propuestas y desacuerdos registrados', 1)
doc.add_paragraph('{{#propuestas}}'); doc.add_paragraph('Propuesta de {{participante}}: {{texto}} ({{minuto}})', style='List Bullet'); doc.add_paragraph('{{/propuestas}}')
doc.add_paragraph('{{#desacuerdos}}'); doc.add_paragraph('Desacuerdo de {{participante}}: {{texto}} ({{minuto}})', style='List Bullet'); doc.add_paragraph('{{/desacuerdos}}')
doc.add_heading('4. Resoluciones adoptadas', 1)
doc.add_paragraph('{{#decisiones}}'); doc.add_paragraph('{{texto}} — minuto {{minuto}}', style='List Number'); doc.add_paragraph('{{/decisiones}}')
doc.add_heading('5. Tareas encomendadas', 1)
table(doc, ['Tarea', 'Responsable', 'Plazo', 'Expresión original', 'Estado'], ['{{#tareas}}{{descripcion}}', '{{responsable}}', '{{plazo}}', '{{plazo_original}}', '{{estado}}{{/tareas}}'], None)
doc.add_heading('6. Riesgos, dependencias y pendientes', 1)
doc.add_paragraph('{{#riesgos}}'); doc.add_paragraph('{{tipo}}: {{texto}}', style='List Bullet'); doc.add_paragraph('{{/riesgos}}')
doc.add_paragraph('{{#pendientes}}'); doc.add_paragraph('{{tipo}}: {{texto}}', style='List Bullet'); doc.add_paragraph('{{/pendientes}}')
doc.add_heading('7. Contexto aportado manualmente', 1); doc.add_paragraph('{{contexto_manual}}')
doc.add_heading('8. Notas e imágenes', 1)
doc.add_paragraph('{{#notas}}'); doc.add_paragraph('Nota (minuto {{minuto}}): {{texto}}. {{ampliacion}}', style='List Bullet'); doc.add_paragraph('{{/notas}}')
doc.add_paragraph('{{%fotos}}')
doc.add_paragraph('\n\n_______________________\t\t_______________________\nFirma\t\t\t\t\tFirma')
doc.save(os.path.join(out, 'formal.docx'))
print('ok')
