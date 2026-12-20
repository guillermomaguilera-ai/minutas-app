import numpy as np, soundfile as sf, json, os, sys
M='/opt/models'; OUT=sys.argv[1]; os.makedirs(OUT, exist_ok=True)
from piper_tts import PiperVoice
def mk(name):
    d=f'{M}/{name}'; onnx=[f for f in os.listdir(d) if f.endswith('.onnx')][0]
    return PiperVoice.load(f'{d}/{onnx}')
V={'Ana':mk('vits-piper-es_AR-daniela-high'),'Carlos':mk('vits-piper-es_ES-davefx-medium'),'Lucia':mk('vits-piper-es_MX-claude-high'),'Desconocido':mk('vits-piper-es_ES-carlfm-x_low')}
def say(who,text):
    ch=list(V[who].synthesize(text)); x=np.concatenate([c.audio_float_array for c in ch]).astype(np.float32); sr=ch[0].sample_rate
    n=int(len(x)*16000/sr); return np.interp(np.linspace(0,len(x)-1,n),np.arange(len(x)),x).astype(np.float32)
enroll={'Ana':'Hola, soy Ana Ruiz. Esta es mi muestra de voz para el registro. Trabajo en el área comercial y coordino las ventas de la región norte. Me gusta planificar con tiempo y revisar cada detalle.',
 'Carlos':'Buen día, mi nombre es Carlos Méndez. Registro mi voz para que la aplicación me reconozca en futuras reuniones. Soy responsable de ingeniería, infraestructura y energía renovable.',
 'Lucia':'Qué tal, soy Lucía Torres. Estoy grabando esta muestra para mi perfil de voz. Me encargo de finanzas, costos y análisis de rentabilidad de los proyectos de la empresa.'}
meetings={
 'reunion1':[('Ana','Buenos días. Empezamos la reunión de lanzamiento del parque solar de Cafayate. El objetivo es definir el cronograma y el presupuesto inicial.'),
  ('Carlos','Para el cronograma, propongo comenzar las obras civiles en febrero, apenas tengamos el permiso de uso de suelo.'),
  ('Lucia','El presupuesto preliminar es de dos millones cuatrocientos mil dólares. Me preocupa el costo de los inversores, que subió un quince por ciento.'),
  ('Desconocido','Desde logística les aviso que el puerto de Buenos Aires tiene demoras de tres semanas para contenedores.'),
  ('Carlos','Eso es un riesgo para el cronograma. Si los paneles llegan tarde, se corre toda la obra.'),
  ('Ana','Entonces decidimos pedir cotización a dos proveedores de inversores, uno europeo y uno chino.'),
  ('Lucia','Yo me encargo de pedir las dos cotizaciones antes del viernes.'),
  ('Carlos','Yo me ocupo de hacer el seguimiento del permiso de suelo en el municipio todas las semanas.'),
  ('Ana','Queda pendiente definir quién va a ser el responsable de seguridad e higiene en la obra.')],
 'reunion2':[('Ana','Buenas tardes. Esta es la reunión de seguimiento del parque solar de Cafayate. Revisemos las tareas de la semana pasada.'),
  ('Lucia','Ya tengo las dos cotizaciones. El proveedor europeo entrega en sesenta días pero cuesta un quince por ciento más que el chino.'),
  ('Carlos','No estoy de acuerdo con elegir solo por precio. El proveedor chino no tiene servicio técnico en la Argentina.'),
  ('Lucia','Propongo pedirle al proveedor europeo una contraoferta antes de decidir.'),
  ('Ana','De acuerdo. Acordamos pedir una contraoferta al proveedor europeo y decidir en la próxima reunión.'),
  ('Lucia','Me comprometo a enviar el pedido de contraoferta mañana.'),
  ('Carlos','Sobre el permiso de suelo, el municipio pidió un estudio de impacto ambiental. Eso puede demorar un mes.'),
  ('Ana','¿Quién puede hacer el estudio de impacto ambiental y cuánto cuesta?'),
  ('Carlos','Yo voy a contactar a dos consultoras ambientales antes del quince de enero.')],
 'reunion3':[('Ana','Buen día. Reunión de decisión del parque solar de Cafayate. Tenemos la contraoferta del proveedor europeo.'),
  ('Lucia','El proveedor europeo bajó el precio un ocho por ciento. Ahora la diferencia con el chino es de solo siete por ciento.'),
  ('Carlos','Con el servicio técnico local incluido, para mí conviene el europeo.'),
  ('Ana','Entonces decidimos contratar los inversores al proveedor europeo.'),
  ('Lucia','Yo me encargo de preparar la orden de compra para el lunes.'),
  ('Carlos','Las consultoras ambientales cotizaron. Recomiendo la de Salta porque conoce el municipio.'),
  ('Ana','Decidimos contratar a la consultora de Salta para el estudio de impacto ambiental.'),
  ('Carlos','Hay un riesgo: si el estudio tarda más de treinta días, las obras civiles se pasan a marzo.'),
  ('Ana','Sigue pendiente definir el responsable de seguridad e higiene. Lo vemos en la próxima reunión.')],
}
truth={}
for k,v in enroll.items():
    sf.write(f'{OUT}/muestra_{k.lower()}.wav', say(k,v), 16000, subtype='PCM_16')
for name,script in meetings.items():
    out=[]; t=0; tr=[]
    for who,txt in script:
        a=say(who,txt); out.append(a); tr.append([who,round(t/16000,2),round((t+len(a))/16000,2),txt]); t+=len(a)
        g=np.zeros(int(0.7*16000),np.float32); out.append(g); t+=len(g)
    sf.write(f'{OUT}/{name}.wav', np.concatenate(out), 16000, subtype='PCM_16'); truth[name]=tr
    print(name, round(t/16000,1),'s')
json.dump(truth, open(f'{OUT}/guion.json','w'), ensure_ascii=False, indent=1)
