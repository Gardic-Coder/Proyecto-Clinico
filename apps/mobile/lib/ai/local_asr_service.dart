import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:sherpa_onnx/sherpa_onnx.dart' as sherpa;

import '../api/models.dart';

enum LocalWhisperModel {
  base(
    id: 'base',
    label: 'Whisper Base (int8)',
    approxSize: '~62 MB',
    description: 'Muy rápido, ideal para pruebas ligeras o teléfonos con poca RAM.',
    repo: 'csukuangfj/sherpa-onnx-whisper-base',
    encoderFile: 'base-encoder.int8.onnx',
    decoderFile: 'base-decoder.int8.onnx',
    tokensFile: 'base-tokens.txt',
  ),
  small(
    id: 'small',
    label: 'Whisper Small (int8)',
    approxSize: '~250 MB',
    description: 'Mejor precisión en español clínico (recomendado para 6–8 GB RAM).',
    repo: 'csukuangfj/sherpa-onnx-whisper-small',
    encoderFile: 'small-encoder.int8.onnx',
    decoderFile: 'small-decoder.int8.onnx',
    tokensFile: 'small-tokens.txt',
  );

  const LocalWhisperModel({
    required this.id,
    required this.label,
    required this.approxSize,
    required this.description,
    required this.repo,
    required this.encoderFile,
    required this.decoderFile,
    required this.tokensFile,
  });

  final String id;
  final String label;
  final String approxSize;
  final String description;
  final String repo;
  final String encoderFile;
  final String decoderFile;
  final String tokensFile;

  List<String> get files => [encoderFile, decoderFile, tokensFile];

  String urlFor(String filename) =>
      'https://huggingface.co/$repo/resolve/main/$filename';

  static LocalWhisperModel fromId(String? id) => switch (id) {
        'base' => LocalWhisperModel.base,
        _ => LocalWhisperModel.small,
      };
}

class LocalTranscriptionResult {
  const LocalTranscriptionResult({
    required this.text,
    required this.segments,
    required this.durationSeconds,
    required this.latencyMs,
    required this.modelName,
  });

  final String text;
  final List<JobSegment> segments;
  final double durationSeconds;
  final int latencyMs;
  final String modelName;
}

/// Servicio de transcripción de audio 100% local en Android (arm64) usando
/// `sherpa_onnx` (Whisper int8) + decodificador nativo Android a WAV 16 kHz mono.
class LocalAsrService {
  const LocalAsrService._();

  static const MethodChannel _audioDecoder = MethodChannel('mednexo/audio_decoder');

  static Future<Directory> _modelDir(LocalWhisperModel model) async {
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/models/whisper_${model.id}');
  }

  static Future<bool> isDownloaded(LocalWhisperModel model) async {
    final dir = await _modelDir(model);
    if (!await dir.exists()) return false;
    for (final name in model.files) {
      final f = File('${dir.path}/$name');
      if (!await f.exists() || await f.length() == 0) return false;
    }
    return true;
  }

  static Future<void> deleteModel(LocalWhisperModel model) async {
    final dir = await _modelDir(model);
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  /// Descarga los 3 archivos ONNX/tokens del modelo con progreso acumulado 0..1.
  static Future<void> downloadModel(
    LocalWhisperModel model, {
    void Function(double progress, String status)? onProgress,
  }) async {
    final dir = await _modelDir(model);
    await dir.create(recursive: true);

    final client = http.Client();
    try {
      final files = model.files;
      for (var i = 0; i < files.length; i++) {
        final name = files[i];
        final target = File('${dir.path}/$name');
        if (await target.exists() && await target.length() > 0) {
          onProgress?.call((i + 1) / files.length, 'Listo: $name');
          continue;
        }

        final part = File('${target.path}.part');
        onProgress?.call(i / files.length, 'Descargando $name…');

        final req = http.Request('GET', Uri.parse(model.urlFor(name)));
        final resp = await client.send(req);
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          throw Exception('Error HTTP ${resp.statusCode} al descargar $name');
        }

        final total = resp.contentLength ?? 0;
        var received = 0;
        final sink = part.openWrite();
        try {
          await for (final chunk in resp.stream) {
            sink.add(chunk);
            received += chunk.length;
            if (total > 0) {
              final fileFrac = received / total;
              final overall = (i + fileFrac) / files.length;
              final mbDone = (received / (1024 * 1024)).toStringAsFixed(1);
              final mbTot = (total / (1024 * 1024)).toStringAsFixed(1);
              onProgress?.call(overall, '$name ($mbDone / $mbTot MB)');
            }
          }
          await sink.flush();
        } finally {
          await sink.close();
        }

        await part.rename(target.path);
      }
      onProgress?.call(1.0, 'Modelo listo');
    } finally {
      client.close();
    }
  }

  /// Convierte cualquier formato soportado por Android (mp3, m4a, ogg, opus,
  /// aac, flac, wav estéreo/44.1kHz) a WAV 16 kHz mono 16-bit PCM.
  static Future<String> _ensureWav16kMono(String inputPath) async {
    if (!Platform.isAndroid) return inputPath;

    final lower = inputPath.toLowerCase();
    // Si ya fue grabado por la app con RecordConfig(wav, 16kHz, mono) evitamos decodificar.
    if (lower.endsWith('.wav') && lower.contains('mednexo-')) {
      return inputPath;
    }

    final tmpDir = await getTemporaryDirectory();
    final outPath =
        '${tmpDir.path}/mednexo-dec-${DateTime.now().millisecondsSinceEpoch}.wav';
    final decoded = await _audioDecoder.invokeMethod<String>(
      'decodeToWav16kMono',
      {'inputPath': inputPath, 'outputPath': outPath},
    );
    if (decoded == null || decoded.isEmpty) {
      throw Exception('El decodificador nativo no devolvió el archivo WAV');
    }
    return decoded;
  }

  /// Transcribe un archivo de audio localmente en un Isolate secundario.
  static Future<LocalTranscriptionResult> transcribeFile(
    String audioPath, {
    required LocalWhisperModel model,
    String language = 'es',
  }) async {
    if (!await isDownloaded(model)) {
      throw StateError(
        'El modelo ${model.label} no está descargado. Ve a Ajustes de IA para descargarlo.',
      );
    }

    final dir = await _modelDir(model);
    final encoderPath = '${dir.path}/${model.encoderFile}';
    final decoderPath = '${dir.path}/${model.decoderFile}';
    final tokensPath = '${dir.path}/${model.tokensFile}';

    final started = DateTime.now();
    final wavPath = await _ensureWav16kMono(audioPath);
    final createdTemp = wavPath != audioPath;

    try {
      final raw = await Isolate.run(() {
        return _runSherpaWhisper(
          wavPath: wavPath,
          encoderPath: encoderPath,
          decoderPath: decoderPath,
          tokensPath: tokensPath,
          language: language,
        );
      });

      final latencyMs = DateTime.now().difference(started).inMilliseconds;
      return LocalTranscriptionResult(
        text: raw.text,
        segments: raw.segments
            .map((s) => JobSegment(start: s.$1, end: s.$2, text: s.$3))
            .toList(),
        durationSeconds: raw.durationSeconds,
        latencyMs: latencyMs,
        modelName: 'local-whisper/${model.id}-int8',
      );
    } finally {
      if (createdTemp) {
        try {
          await File(wavPath).delete();
        } catch (_) {}
      }
    }
  }
}

class _RawWhisperOut {
  const _RawWhisperOut({
    required this.text,
    required this.segments,
    required this.durationSeconds,
  });

  final String text;
  final List<(double, double, String)> segments;
  final double durationSeconds;
}

_RawWhisperOut _runSherpaWhisper({
  required String wavPath,
  required String encoderPath,
  required String decoderPath,
  required String tokensPath,
  required String language,
}) {
  sherpa.initBindings();

  final config = sherpa.OfflineRecognizerConfig(
    model: sherpa.OfflineModelConfig(
      whisper: sherpa.OfflineWhisperModelConfig(
        encoder: encoderPath,
        decoder: decoderPath,
        language: language,
        task: 'transcribe',
      ),
      tokens: tokensPath,
      modelType: 'whisper',
      numThreads: 4,
      debug: false,
    ),
  );

  final recognizer = sherpa.OfflineRecognizer(config);
  try {
    final wave = sherpa.readWave(wavPath);
    final sr = wave.sampleRate > 0 ? wave.sampleRate : 16000;
    final samples = wave.samples;
    final totalSeconds = samples.length / sr;

    // Whisper ONNX decodifica ventanas de hasta 30 s; troceamos audios largos en bloques de 28 s.
    final chunkSamples = sr * 28;
    final segments = <(double, double, String)>[];
    final parts = <String>[];

    for (var offset = 0; offset < samples.length; offset += chunkSamples) {
      final end = (offset + chunkSamples < samples.length)
          ? offset + chunkSamples
          : samples.length;
      final slice = samples.sublist(offset, end);
      if (slice.isEmpty) continue;

      final stream = recognizer.createStream();
      try {
        stream.acceptWaveform(samples: slice, sampleRate: sr);
        recognizer.decode(stream);
        final piece = recognizer.getResult(stream).text.trim();
        if (piece.isNotEmpty) {
          parts.add(piece);
          segments.add((offset / sr, end / sr, piece));
        }
      } finally {
        stream.free();
      }
    }

    return _RawWhisperOut(
      text: parts.join(' ').trim(),
      segments: segments,
      durationSeconds: totalSeconds,
    );
  } finally {
    recognizer.free();
  }
}

