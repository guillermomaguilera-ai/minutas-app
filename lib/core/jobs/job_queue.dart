// Cola persistente de trabajos prolongados (transcripción, diarización,
// identificación, generación de minutas, exportación).
//
// - Estados: pendiente, ejecutándose, interrumpido, completado, fallido, cancelado.
// - Progreso real informado por el motor; si el motor no lo informa, null.
// - Recuperación: al iniciar, todo trabajo "ejecutándose" pasa a "interrumpido" y
//   se reencola si le quedan intentos.
// - Un solo trabajo a la vez para acotar memoria y temperatura en Android.

import 'dart:async';

import 'package:uuid/uuid.dart';

import '../db/database.dart';
import '../model/entities.dart';

class JobCancelled implements Exception {}

class JobContext {
  JobContext(this._queue, this.job);
  final JobQueue _queue;
  final ProcessingJob job;

  void report({String? stage, double? progress}) {
    if (stage != null) job.stage = stage;
    job.progress = progress;
    _queue._save(job);
  }

  bool get isCancelled => _queue._isCancelRequested(job.id);

  void throwIfCancelled() {
    if (isCancelled) throw JobCancelled();
  }
}

typedef JobHandler = Future<void> Function(JobContext ctx);

class JobQueue {
  JobQueue(this.db, {this.retryDelay = const Duration(seconds: 5)});
  final AppDatabase db;
  final Duration retryDelay;
  final Map<String, JobHandler> _handlers = {};
  final _updates = StreamController<ProcessingJob>.broadcast();
  bool _running = false;
  bool _disposed = false;
  Timer? _retryTimer;

  Stream<ProcessingJob> get updates => _updates.stream;

  void register(String kind, JobHandler handler) => _handlers[kind] = handler;

  /// Llamar al iniciar la app. Devuelve los trabajos que estaban en curso al cerrarse.
  List<ProcessingJob> recoverAfterRestart() {
    final interrupted = db.query("SELECT * FROM processing_jobs WHERE state = 'running'").map(ProcessingJob.fromRow).toList();
    for (final j in interrupted) {
      j.state = j.attempts < j.maxAttempts ? JobState.interrupted : JobState.failed;
      j.error = 'La aplicación se cerró mientras el trabajo se ejecutaba.';
      j.progress = null;
      _save(j);
    }
    return interrupted;
  }

  ProcessingJob enqueue(String kind, {String? meetingId, Map<String, Object?> payload = const {}, int maxAttempts = 3}) {
    final j = ProcessingJob(id: const Uuid().v4(), kind: kind, payload: payload, meetingId: meetingId, maxAttempts: maxAttempts);
    db.insert('processing_jobs', j.toRow());
    _updates.add(j);
    unawaited(pump());
    return j;
  }

  List<ProcessingJob> list({String? meetingId}) => db
      .query('SELECT * FROM processing_jobs ${meetingId != null ? 'WHERE meeting_id = ?' : ''} ORDER BY created_at DESC', [if (meetingId != null) meetingId])
      .map(ProcessingJob.fromRow)
      .toList();

  ProcessingJob? get(String id) => db.query('SELECT * FROM processing_jobs WHERE id = ?', [id]).map(ProcessingJob.fromRow).firstOrNull;

  void cancel(String id) {
    final j = get(id);
    if (j == null) return;
    if (j.state == JobState.pending || j.state == JobState.interrupted) {
      j.state = JobState.cancelled;
      _save(j);
    } else if (j.state == JobState.running) {
      db.update('processing_jobs', {'cancel_requested': 1}, 'id = ?', [id]);
    }
  }

  /// Reintento manual de un trabajo fallido o interrumpido.
  void retry(String id) {
    final j = get(id);
    if (j == null || !(j.state == JobState.failed || j.state == JobState.interrupted || j.state == JobState.cancelled)) return;
    j.state = JobState.pending;
    j.error = null;
    j.cancelRequested = false;
    if (j.attempts >= j.maxAttempts) j.maxAttempts = j.attempts + 1;
    _save(j);
    unawaited(pump());
  }

  bool _isCancelRequested(String id) => (db.query('SELECT cancel_requested FROM processing_jobs WHERE id = ?', [id]).firstOrNull?['cancel_requested'] as int? ?? 0) == 1;

  void _save(ProcessingJob j) {
    j.updatedAt = nowMs();
    db.update('processing_jobs', {
      'state': j.state.name,
      'progress': j.progress,
      'stage': j.stage,
      'attempts': j.attempts,
      'max_attempts': j.maxAttempts,
      'error': j.error,
      'updated_at': j.updatedAt,
    }, 'id = ?', [j.id]);
    if (!_disposed) _updates.add(j);
  }

  /// Ejecuta trabajos pendientes e interrumpidos (con intentos disponibles) de a uno.
  Future<void> pump() async {
    if (_running || _disposed) return;
    _running = true;
    try {
      while (!_disposed) {
        final row = db
            .query("SELECT * FROM processing_jobs WHERE state IN ('pending','interrupted') AND attempts < max_attempts ORDER BY created_at LIMIT 1")
            .firstOrNull;
        if (row == null) break;
        final job = ProcessingJob.fromRow(row);
        final handler = _handlers[job.kind];
        if (handler == null) {
          job.state = JobState.failed;
          job.error = 'No hay un procesador registrado para "${job.kind}".';
          _save(job);
          continue;
        }
        job.state = JobState.running;
        job.attempts += 1;
        job.progress = null;
        job.error = null;
        _save(job);
        try {
          await handler(JobContext(this, job));
          job.state = JobState.completed;
          job.progress = 1.0;
          job.stage = 'Completado';
        } on JobCancelled {
          job.state = JobState.cancelled;
          job.stage = 'Cancelado por el usuario';
        } catch (e) {
          job.error = e.toString();
          job.state = job.attempts < job.maxAttempts && _isRetryable(e) ? JobState.interrupted : JobState.failed;
          if (job.state == JobState.interrupted) {
            _save(job);
            _scheduleRetry();
            break; // reintento controlado tras una espera
          }
        }
        _save(job);
      }
    } finally {
      _running = false;
    }
  }

  bool _isRetryable(Object e) => e is! ArgumentError && e is! StateError && e is! UnsupportedError;

  void _scheduleRetry() {
    _retryTimer?.cancel();
    _retryTimer = Timer(retryDelay, () => unawaited(pump()));
  }

  void dispose() {
    _disposed = true;
    _retryTimer?.cancel();
    _updates.close();
  }
}
