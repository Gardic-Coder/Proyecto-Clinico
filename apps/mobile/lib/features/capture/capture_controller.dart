import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../ai/local_asr_service.dart';
import '../../ai/local_deid.dart';
import '../../api/api_client.dart';
import '../../api/models.dart';

/// Controlador de estado y lógica para captura/transcripción (OCR/ASR) y DeID.
class CaptureController extends ChangeNotifier {
  bool _disposed = false;
  bool _busy = false;
  bool _checkingServerDeid = false;
  String? _stage;
  String? _error;
  Job? _job;
  bool _isLocalResult = false;
  bool _showOriginals = true;
  bool _initializedShowOriginals = false;

  bool get busy => _busy;
  bool get checkingServerDeid => _checkingServerDeid;
  String? get stage => _stage;
  String? get error => _error;
  Job? get job => _job;
  bool get isLocalResult => _isLocalResult;
  bool get showOriginals => _showOriginals;

  void initShowOriginals(bool defaultValue) {
    if (_initializedShowOriginals) return;
    _showOriginals = defaultValue;
    _initializedShowOriginals = true;
  }

  void setError(String? message) {
    _error = message;
    _notify();
  }

  void setShowOriginals(bool value) {
    _showOriginals = value;
    _notify();
  }

  Future<void> submitRemote({
    required ApiClient api,
    required String kind,
    required File file,
    required String filename,
    required bool defaultOriginals,
    Map<String, dynamic>? options,
  }) async {
    _busy = true;
    _error = null;
    _job = null;
    _isLocalResult = false;
    _showOriginals = defaultOriginals;
    _stage = 'Subiendo…';
    _notify();

    try {
      final created = await api.createJob(
        kind: kind,
        file: file,
        filename: filename,
        options: options,
      );
      _job = created;
      _stage = 'Procesando en servidor…';
      _notify();

      final done = await api.waitForJob(
        created.id,
        onUpdate: (job) {
          _job = job;
          _notify();
        },
      );
      _job = done;
      _error = done.status == JobStatus.failed
          ? (done.error ?? 'El procesamiento falló')
          : null;
    } on ApiException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Error inesperado: $e';
    } finally {
      _busy = false;
      _stage = null;
      _notify();
    }
  }

  Future<void> submitAudioLocal({
    required String path,
    required LocalWhisperModel model,
    required bool defaultOriginals,
  }) async {
    _busy = true;
    _error = null;
    _job = null;
    _isLocalResult = true;
    _showOriginals = defaultOriginals;
    _stage = 'Transcribiendo localmente (${model.label})…';
    _notify();

    try {
      final tr = await LocalAsrService.transcribeFile(
        path,
        model: model,
        language: 'es',
      );
      final deid = LocalDeid.scan(tr.text);
      final segments = tr.segments
          .map(
            (s) => JobSegment(
              start: s.start,
              end: s.end,
              text: applyMapping(deid.mapping, s.text),
            ),
          )
          .toList();

      _job = Job(
        id: 'local-${DateTime.now().millisecondsSinceEpoch}',
        kind: 'asr',
        status: JobStatus.done,
        createdAt: DateTime.now(),
        modelName: tr.modelName,
        modelVersion: 'on-device + deid-local',
        latencyMs: tr.latencyMs,
        mapping: deid.mapping,
        result: JobResult(
          text: deid.text,
          entities: deid.entities,
          segments: segments,
          durationSeconds: tr.durationSeconds,
          language: 'es',
        ),
      );
    } catch (e) {
      _error = '$e';
    } finally {
      _busy = false;
      _stage = null;
      _notify();
    }
  }

  /// Valida texto transcrito localmente contra el DeID completo del servidor
  /// (spaCy + números dictados) sin guardar el texto ni el audio en el servidor.
  Future<void> validateWithServerDeid({required ApiClient api}) async {
    final current = _job;
    if (current == null || current.result == null) return;
    final originalText = restoreText(current.result!.text, current.mapping);
    if (originalText.trim().isEmpty) return;

    _checkingServerDeid = true;
    _error = null;
    _notify();

    try {
      final deid = await api.deidScan(originalText, mode: 'display');
      final origSegments = current.result!.segments
          .map(
            (s) => JobSegment(
              start: s.start,
              end: s.end,
              text: applyMapping(
                deid.mapping,
                restoreText(s.text, current.mapping),
              ),
            ),
          )
          .toList();

      _job = Job(
        id: current.id,
        kind: current.kind,
        status: current.status,
        createdAt: current.createdAt,
        modelName: current.modelName,
        modelVersion: 'on-device + deid-servidor',
        latencyMs: current.latencyMs,
        mapping: deid.mapping,
        result: JobResult(
          text: deid.text,
          entities: deid.entities,
          segments: origSegments,
          durationSeconds: current.result!.durationSeconds,
          language: current.result!.language,
        ),
      );
    } on ApiException catch (e) {
      _error = e.message;
    } catch (e) {
      _error = 'Error al validar DeID: $e';
    } finally {
      _checkingServerDeid = false;
      _notify();
    }
  }

  static String applyMapping(Map<String, String> mapping, String text) {
    var out = text;
    for (final e in mapping.entries) {
      if (e.value.isNotEmpty) {
        out = out.replaceAll(e.value, e.key);
      }
    }
    return out;
  }

  static String restoreText(String text, Map<String, String> mapping) {
    var out = text;
    for (final e in mapping.entries) {
      out = out.replaceAll(e.key, e.value);
    }
    return out;
  }

  /// Limpia resultado y mappings PII en memoria (#32).
  void clearResult() {
    _job = null;
    _error = null;
    _stage = null;
    _isLocalResult = false;
    _notify();
  }

  void _notify() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  @override
  void dispose() {
    _job = null;
    _error = null;
    _stage = null;
    _disposed = true;
    super.dispose();
  }
}
