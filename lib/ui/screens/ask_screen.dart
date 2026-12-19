import 'package:material_ui/material_ui.dart';

import '../../core/llm/llm_client.dart';
import '../../core/minutes/minutes_engine.dart';
import '../../core/search/meeting_search.dart';
import '../app_state.dart';
import '../widgets/common.dart';
import '../widgets/meeting_audio.dart';
import 'meeting_screen.dart';

/// "Preguntale a tus reuniones": búsqueda en todas las transcripciones y notas, y
/// respuesta redactada por la IA local con citas al momento exacto del audio.
class AskScreen extends StatefulWidget {
  const AskScreen({super.key});
  @override
  State<AskScreen> createState() => _AskScreenState();
}

class _AskScreenState extends State<AskScreen> {
  final _q = TextEditingController();
  AskAnswer? _answer;
  List<SearchHit> _hits = [];
  bool _busy = false;
  String? _error;
  MeetingAudio? _audio;
  String? _playingRef;

  @override
  void dispose() {
    _q.dispose();
    _audio?.dispose();
    super.dispose();
  }

  void _search() {
    final app = AppScope.read(context);
    setState(() {
      _answer = null;
      _error = null;
      _hits = MeetingSearch(app.s.repo).search(_q.text, limit: 40);
    });
  }

  Future<void> _ask() async {
    final app = AppScope.read(context);
    final question = _q.text.trim();
    if (question.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
      _answer = null;
    });
    try {
      final search = MeetingSearch(app.s.repo);
      AskAnswer a;
      if (await app.s.llm.installedSelected() != null) {
        a = await app.s.llm.use((llm) => search.ask(question, llm: llm));
      } else {
        a = await search.ask(question);
      }
      if (!mounted) return;
      setState(() {
        _answer = a;
        _hits = a.hits;
      });
    } on LlmUnavailable catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'No se pudo responder: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _play(SearchHit h) async {
    final app = AppScope.read(context);
    if (_audio?.meetingId != h.meetingId) {
      _audio?.dispose();
      _audio = MeetingAudio(app.s, h.meetingId);
    }
    final a = _audio!;
    if (!a.hasAudio) {
      showMessage(context, 'Esa reunión no tiene audio guardado (puede haberse eliminado por la política de retención).', error: true);
      return;
    }
    setState(() => _playingRef = h.refId);
    await a.playFrom((h.atMs - 1500).clamp(0, 1 << 31), untilMs: h.atMs + 20000);
    if (a.error != null && mounted) showMessage(context, a.error!, error: true);
  }

  void _open(SearchHit h) {
    _audio?.dispose();
    _audio = null;
    Navigator.push(context, MaterialPageRoute<void>(builder: (_) => MeetingScreen(meetingId: h.meetingId, initialTab: 1, playAtMs: h.atMs)));
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Preguntar a mis reuniones')),
      body: ListView(padding: const EdgeInsets.all(12), children: [
        const InfoNote('Busca en las transcripciones y notas de todas sus reuniones, dentro de la base cifrada de este dispositivo. '
            'Si instaló el modelo de lenguaje local, además redacta una respuesta usando sólo los fragmentos encontrados y cita el minuto exacto.'),
        const SizedBox(height: 8),
        TextField(
          controller: _q,
          minLines: 1,
          maxLines: 3,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _ask(),
          decoration: const InputDecoration(border: OutlineInputBorder(), labelText: 'Pregunta o palabras clave', hintText: '¿Qué se decidió sobre los inversores?'),
        ),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 6, children: [
          FilledButton.icon(onPressed: _busy ? null : _ask, icon: const Icon(Icons.question_answer), label: const Text('Preguntar')),
          OutlinedButton.icon(onPressed: _busy ? null : _search, icon: const Icon(Icons.search), label: const Text('Sólo buscar')),
          if (_busy) TextButton.icon(onPressed: app.s.llm.cancel, icon: const Icon(Icons.stop), label: const Text('Detener')),
        ]),
        if (_busy) const Padding(padding: EdgeInsets.symmetric(vertical: 12), child: LinearProgressIndicator()),
        if (_busy) Text('La IA local está leyendo los fragmentos encontrados. En equipos sin aceleración puede tardar uno o dos minutos.', style: Theme.of(context).textTheme.bodySmall),
        if (_error != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        if (_answer != null) ...[
          const SizedBox(height: 12),
          Card(
            color: Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.4),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(_answer!.found ? Icons.check_circle_outline : Icons.help_outline, size: 18),
                  const SizedBox(width: 6),
                  Text(_answer!.fromLlm ? 'Respuesta de la IA local' : 'Resultado de la búsqueda', style: Theme.of(context).textTheme.titleSmall),
                ]),
                const SizedBox(height: 6),
                SelectableText(_answer!.answer),
                if (_answer!.fromLlm) ...[
                  const SizedBox(height: 6),
                  Text('Redactado a partir de los fragmentos citados; no es una cita textual. Verifique escuchando el audio.', style: Theme.of(context).textTheme.bodySmall?.copyWith(fontStyle: FontStyle.italic)),
                ],
                if (_answer!.citations.isNotEmpty) ...[
                  const SectionTitle('Fuentes citadas'),
                  for (final h in _answer!.citations) _hitTile(h, cited: true),
                ],
              ]),
            ),
          ),
        ],
        if (_hits.isNotEmpty) ...[
          SectionTitle('Fragmentos encontrados (${_hits.length})'),
          for (final h in _hits) _hitTile(h),
        ] else if (_answer == null && !_busy && _q.text.isNotEmpty)
          const Padding(padding: EdgeInsets.only(top: 16), child: EmptyState(icon: Icons.search_off, text: 'Sin resultados.')),
      ]),
    );
  }

  Widget _hitTile(SearchHit h, {bool cited = false}) {
    final d = h.meetingDate;
    Widget button() {
      final playing = _playingRef == h.refId && (_audio?.playing ?? false);
      return IconButton(
        tooltip: playing ? 'Pausar' : 'Escuchar este momento',
        icon: Icon(playing ? Icons.pause : Icons.play_arrow),
        onPressed: () => playing ? _audio!.toggle() : _play(h),
      );
    }

    return Card(
      elevation: cited ? 0 : null,
      child: ListTile(
        leading: Icon(h.refKind == 'note' ? Icons.sticky_note_2_outlined : Icons.format_quote),
        title: Text(h.text, maxLines: 4, overflow: TextOverflow.ellipsis),
        subtitle: Text('${h.meetingTitle} · ${d.day}/${d.month}/${d.year} · minuto ${fmtClock(h.atMs)} · ${h.speakerLabel}'),
        onTap: () => _open(h),
        trailing: h.refKind != 'segment' ? null : (_audio == null ? button() : ListenableBuilder(listenable: _audio!, builder: (_, _) => button())),
      ),
    );
  }
}
