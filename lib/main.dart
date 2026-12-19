import 'dart:async';

import 'package:flutter_localizations/flutter_localizations.dart' show GlobalWidgetsLocalizations, GlobalCupertinoLocalizations;
import 'package:material_ui/material_ui.dart';

import 'app/services.dart';
import 'core/i18n/strings.dart';
import 'platform/recorder_service.dart';
import 'ui/app_state.dart';
import 'ui/shell.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  RecorderService.initForegroundTask();
  runApp(const _Boot());
}

class _Boot extends StatefulWidget {
  const _Boot();
  @override
  State<_Boot> createState() => _BootState();
}

class _BootState extends State<_Boot> {
  AppState? _state;
  Object? _error;

  @override
  void initState() {
    super.initState();
    AppServices.init().then((s) => setState(() => _state = AppState(s)), onError: (Object e) => setState(() => _error = e));
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF1F5AA6));
    return MaterialApp(
      title: tr('app.title'),
      debugShowCheckedModeBanner: false,
      locale: const Locale('es'),
      supportedLocales: const [Locale('es')],
      localizationsDelegates: const [GlobalMaterialLocalizations.delegate, GlobalWidgetsLocalizations.delegate, GlobalCupertinoLocalizations.delegate],
      theme: ThemeData(colorScheme: scheme, useMaterial3: true, visualDensity: VisualDensity.standard),
      darkTheme: ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1F5AA6), brightness: Brightness.dark), useMaterial3: true),
      // AppScope envuelve al Navigator (builder) para que también lo vean las pantallas que se abren encima.
      builder: (context, child) => _state == null ? child! : AppScope(state: _state!, child: child!),
      home: _error != null
          ? Scaffold(body: Center(child: Padding(padding: const EdgeInsets.all(24), child: Text('No se pudo iniciar la aplicación:\n$_error', textAlign: TextAlign.center))))
          : _state == null
              ? const Scaffold(body: Center(child: CircularProgressIndicator(semanticsLabel: 'Iniciando')))
              : const Shell(),
    );
  }
}
