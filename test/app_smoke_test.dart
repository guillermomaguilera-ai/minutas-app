// Prueba de humo de la aplicación completa (sin micrófono ni modelos):
// arranque de servicios con base cifrada, reunión de demostración, minuta,
// exportación DOCX con las plantillas incluidas y navegación por la interfaz.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:minutas/app/demo_data.dart';
import 'package:minutas/app/services.dart';
import 'package:minutas/core/crypto/vault.dart';
import 'package:minutas/core/docx/docx_template.dart';
import 'package:minutas/core/docx/minute_export.dart';
import 'package:minutas/core/minutes/minute_document.dart';
import 'package:minutas/ui/app_state.dart';
import 'package:minutas/ui/screens/meeting_screen.dart';
import 'package:minutas/ui/shell.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tmp;
  late AppServices s;

  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('minutas_smoke');
    s = await AppServices.init(keys: InMemoryKeyProvider(), baseDir: tmp);
  });

  tearDownAll(() {
    s.system.dispose();
    s.db.close();
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // Windows: archivos aún abiertos por complementos; temporal del sistema
    }
  });

  test('servicios, demo, minuta y DOCX', () async {
    expect(s.encryptionWarning, isNull, reason: 'la base debe quedar cifrada');
    expect(s.repo.templates().where((t) => t.isBuiltIn).length, 2);
    final id = createDemoMeeting(s);
    final m = s.repo.meeting(id)!;
    expect(m.isDemo, isTrue);
    final minute = s.repo.latestMinute(id)!;
    final doc = minute.document;
    expect(doc.ofType(ItemType.decision), isNotEmpty);
    expect(doc.ofType(ItemType.actionItem), isNotEmpty);
    expect(doc.ofType(ItemType.disagreement), isNotEmpty);
    // La tarea sin responsable explícito queda "Sin asignar"; la de primera persona, asignada al hablante.
    final owners = doc.ofType(ItemType.actionItem).map((i) => i.ownerLabel).toList();
    expect(owners, contains('Ingeniero de campo (demo)'));
    for (final t in s.repo.templates()) {
      final bytes = await s.store.read(s.repo.asset(t.assetId)!);
      final r = DocxTemplateEngine().render(bytes, minuteToTemplateData(doc, versionNumber: minute.number, approved: false));
      final insp = inspectTemplate(r.bytes);
      expect(insp.fields, isEmpty, reason: 'no deben quedar marcadores sin reemplazar en ${t.name}');
      File('${tmp.path}/${t.id}.docx').writeAsBytesSync(r.bytes);
    }
  });

  testWidgets('navegación principal y pestañas de una reunión', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 900));
    final state = AppState(s);
    // Igual que main.dart: AppScope sobre el Navigator, para que lo vean las pantallas apiladas.
    await tester.pumpWidget(MaterialApp(builder: (c, child) => AppScope(state: state, child: child!), home: const Shell()));
    await tester.pumpAndSettle();
    expect(find.text('Reuniones'), findsWidgets);
    expect(find.textContaining('demostración'), findsWidgets);
    for (final label in ['Personas', 'Plantillas', 'Configuración']) {
      await tester.tap(find.text(label).first);
      await tester.pumpAndSettle();
    }
    expect(find.text('Modelos locales'), findsOneWidget);
    // Cada pantalla de Configuración se abre encima (Navigator.push) sin errores.
    for (final label in ['Modelos locales', 'Plantillas Word', 'Almacenamiento y retención', 'Glosario', 'Copias de seguridad y transferencia', 'Acerca de, privacidad y limitaciones']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: label);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
    // Abrir una reunión desde la lista (también apilada).
    await tester.tap(find.text('Reuniones').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('demostración').first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Notas y fotos'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    final id = s.repo.meetings().firstWhere((m) => m.isDemo).id;
    await tester.pumpWidget(MaterialApp(builder: (c, child) => AppScope(state: state, child: child!), home: MeetingScreen(meetingId: id)));
    await tester.pumpAndSettle();
    for (final tab in ['Transcripción', 'Hablantes', 'Minuta', 'Visualizaciones', 'Exportar']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
    }
    expect(find.text('Exportar a Word (.docx)'), findsOneWidget);
    await tester.tap(find.text('Visualizaciones'));
    await tester.pumpAndSettle();
    for (final v in ['Mapa conceptual', 'Línea de tiempo', 'Tablero de tareas', 'Diagrama de decisiones', 'Participación']) {
      await tester.ensureVisible(find.text(v));
      await tester.pumpAndSettle();
      await tester.tap(find.text(v));
      await tester.pumpAndSettle();
    }
    await tester.tap(find.text('Alternativa en texto'));
    await tester.pumpAndSettle();
    expect(find.textContaining('de habla'), findsWidgets);
    await tester.ensureVisible(find.text('Diagrama de decisiones'));
    await tester.tap(find.text('Diagrama de decisiones'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Tema:'), findsWidgets);
  });
}
