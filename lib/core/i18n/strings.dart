// Textos de la interfaz. Español por defecto; la arquitectura admite otros
// idiomas agregando un mapa con las mismas claves y registrando su código en
// [supportedLanguages]. Ver docs/ARQUITECTURA.md (Internacionalización).

const supportedLanguages = ['es'];

const _es = <String, String>{
  'app.title': 'Minutas',
  'nav.meetings': 'Reuniones',
  'nav.people': 'Personas',
  'nav.templates': 'Plantillas',
  'nav.settings': 'Configuración',
  'meeting.new': 'Nueva reunión',
  'meeting.search': 'Buscar en títulos, objetivos y transcripciones',
  'meeting.empty': 'Todavía no hay reuniones. Cree una para grabar o importar audio.',
  'rec.consent.title': 'Antes de grabar',
  'rec.consent.body':
      'Informe a todas las personas presentes que la reunión será grabada y obtenga las autorizaciones necesarias según la normativa aplicable. '
          'El audio y su procesamiento quedan sólo en este dispositivo.',
  'rec.consent.ok': 'Informé y tengo autorización',
  'common.cancel': 'Cancelar',
  'common.save': 'Guardar',
  'common.delete': 'Eliminar',
  'common.close': 'Cerrar',
  'demo.badge': 'DATOS DE DEMOSTRACIÓN',
  'score.note': 'La puntuación es un indicador técnico de similitud de voz, no una probabilidad.',
};

String _lang = 'es';
void setLanguage(String code) => _lang = supportedLanguages.contains(code) ? code : 'es';

String tr(String key) => (switch (_lang) { _ => _es })[key] ?? key;
