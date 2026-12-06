import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import 'onnx_embedder.dart';
import 'unigram_tokenizer.dart';

// --- Tipos nativos de la API C de ONNX Runtime (versión fija >= 17) ---

typedef _OrtGetApiBaseNative = ffi.Pointer<ffi.Pointer<ffi.Void>> Function();
typedef _OrtGetApiBaseDart = ffi.Pointer<ffi.Pointer<ffi.Void>> Function();

typedef _GetApiNative = ffi.Pointer<ffi.Pointer<ffi.Void>> Function(
  ffi.Uint32 version,
);
typedef _GetApiDart = ffi.Pointer<ffi.Pointer<ffi.Void>> Function(int version);

typedef _GetErrorMessageNative = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void> status,
);
typedef _GetErrorMessageDart = ffi.Pointer<Utf8> Function(
  ffi.Pointer<ffi.Void> status,
);

typedef _CreateEnvNative = ffi.Pointer<ffi.Void> Function(
  ffi.Int32 logSeverityLevel,
  ffi.Pointer<Utf8> logId,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);
typedef _CreateEnvDart = ffi.Pointer<ffi.Void> Function(
  int logSeverityLevel,
  ffi.Pointer<Utf8> logId,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);

typedef _CreateSessionOptionsNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Pointer<ffi.Void>> options,
);
typedef _CreateSessionOptionsDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Pointer<ffi.Void>> options,
);

typedef _SetSessionGraphOptNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> options,
  ffi.Int32 level,
);
typedef _SetSessionGraphOptDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> options,
  int level,
);

typedef _SetIntraOpThreadsNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> options,
  ffi.Int32 threads,
);
typedef _SetIntraOpThreadsDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> options,
  int threads,
);

typedef _CreateSessionNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> env,
  ffi.Pointer<Utf8> modelPath,
  ffi.Pointer<ffi.Void> options,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);
typedef _CreateSessionDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> env,
  ffi.Pointer<Utf8> modelPath,
  ffi.Pointer<ffi.Void> options,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);

typedef _RunNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> session,
  ffi.Pointer<ffi.Void> runOptions,
  ffi.Pointer<ffi.Pointer<Utf8>> inputNames,
  ffi.Pointer<ffi.Pointer<ffi.Void>> inputs,
  ffi.Size inputLen,
  ffi.Pointer<ffi.Pointer<Utf8>> outputNames,
  ffi.Size outputNamesLen,
  ffi.Pointer<ffi.Pointer<ffi.Void>> outputs,
);
typedef _RunDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> session,
  ffi.Pointer<ffi.Void> runOptions,
  ffi.Pointer<ffi.Pointer<Utf8>> inputNames,
  ffi.Pointer<ffi.Pointer<ffi.Void>> inputs,
  int inputLen,
  ffi.Pointer<ffi.Pointer<Utf8>> outputNames,
  int outputNamesLen,
  ffi.Pointer<ffi.Pointer<ffi.Void>> outputs,
);

typedef _SessionGetCountNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> session,
  ffi.Pointer<ffi.Size> out,
);
typedef _SessionGetCountDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> session,
  ffi.Pointer<ffi.Size> out,
);

typedef _SessionGetNameNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> session,
  ffi.Size index,
  ffi.Pointer<ffi.Void> allocator,
  ffi.Pointer<ffi.Pointer<Utf8>> value,
);
typedef _SessionGetNameDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> session,
  int index,
  ffi.Pointer<ffi.Void> allocator,
  ffi.Pointer<ffi.Pointer<Utf8>> value,
);

typedef _GetAllocatorNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);
typedef _GetAllocatorDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);

typedef _AllocatorFreeNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> allocator,
  ffi.Pointer<ffi.Void> p,
);
typedef _AllocatorFreeDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> allocator,
  ffi.Pointer<ffi.Void> p,
);

typedef _CreateCpuMemoryInfoNative = ffi.Pointer<ffi.Void> Function(
  ffi.Int32 allocType,
  ffi.Int32 memType,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);
typedef _CreateCpuMemoryInfoDart = ffi.Pointer<ffi.Void> Function(
  int allocType,
  int memType,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);

typedef _CreateTensorWithDataNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> info,
  ffi.Pointer<ffi.Void> data,
  ffi.Size dataLen,
  ffi.Pointer<ffi.Int64> shape,
  ffi.Size shapeLen,
  ffi.Int32 type,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);
typedef _CreateTensorWithDataDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> info,
  ffi.Pointer<ffi.Void> data,
  int dataLen,
  ffi.Pointer<ffi.Int64> shape,
  int shapeLen,
  int type,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);

typedef _GetTensorMutableDataNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> value,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);
typedef _GetTensorMutableDataDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> value,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);

typedef _GetTensorTypeAndShapeNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> value,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);
typedef _GetTensorTypeAndShapeDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> value,
  ffi.Pointer<ffi.Pointer<ffi.Void>> out,
);

typedef _GetDimensionsCountNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> info,
  ffi.Pointer<ffi.Size> out,
);
typedef _GetDimensionsCountDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> info,
  ffi.Pointer<ffi.Size> out,
);

typedef _GetDimensionsNative = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> info,
  ffi.Pointer<ffi.Int64> dims,
  ffi.Size count,
);
typedef _GetDimensionsDart = ffi.Pointer<ffi.Void> Function(
  ffi.Pointer<ffi.Void> info,
  ffi.Pointer<ffi.Int64> dims,
  int count,
);

typedef _ReleaseNative = ffi.Void Function(ffi.Pointer<ffi.Void>);
typedef _ReleaseDart = void Function(ffi.Pointer<ffi.Void>);

/// Índices canónicos e inmutables dentro de `struct OrtApi` (API v17+).
class _OrtApiTable {
  _OrtApiTable(this._table);

  final ffi.Pointer<ffi.Pointer<ffi.Void>> _table;

  ffi.Pointer<ffi.NativeFunction<T>> _fn<T extends Function>(int index) =>
      _table[index].cast<ffi.NativeFunction<T>>();

  late final _GetErrorMessageDart getErrorMessage =
      _fn<_GetErrorMessageNative>(2).asFunction();
  late final _CreateEnvDart createEnv = _fn<_CreateEnvNative>(3).asFunction();
  late final _CreateSessionDart createSession =
      _fn<_CreateSessionNative>(7).asFunction();
  late final _RunDart run = _fn<_RunNative>(9).asFunction();
  late final _CreateSessionOptionsDart createSessionOptions =
      _fn<_CreateSessionOptionsNative>(10).asFunction();
  late final _SetSessionGraphOptDart setSessionGraphOptimizationLevel =
      _fn<_SetSessionGraphOptNative>(23).asFunction();
  late final _SetIntraOpThreadsDart setIntraOpNumThreads =
      _fn<_SetIntraOpThreadsNative>(24).asFunction();
  late final _SessionGetCountDart sessionGetInputCount =
      _fn<_SessionGetCountNative>(30).asFunction();
  late final _SessionGetCountDart sessionGetOutputCount =
      _fn<_SessionGetCountNative>(31).asFunction();
  late final _SessionGetNameDart sessionGetInputName =
      _fn<_SessionGetNameNative>(36).asFunction();
  late final _SessionGetNameDart sessionGetOutputName =
      _fn<_SessionGetNameNative>(37).asFunction();
  late final _CreateTensorWithDataDart createTensorWithDataAsOrtValue =
      _fn<_CreateTensorWithDataNative>(49).asFunction();
  late final _GetTensorMutableDataDart getTensorMutableData =
      _fn<_GetTensorMutableDataNative>(51).asFunction();
  late final _GetDimensionsCountDart getDimensionsCount =
      _fn<_GetDimensionsCountNative>(61).asFunction();
  late final _GetDimensionsDart getDimensions =
      _fn<_GetDimensionsNative>(62).asFunction();
  late final _GetTensorTypeAndShapeDart getTensorTypeAndShape =
      _fn<_GetTensorTypeAndShapeNative>(65).asFunction();
  late final _CreateCpuMemoryInfoDart createCpuMemoryInfo =
      _fn<_CreateCpuMemoryInfoNative>(69).asFunction();
  late final _AllocatorFreeDart allocatorFree =
      _fn<_AllocatorFreeNative>(76).asFunction();
  late final _GetAllocatorDart getAllocatorWithDefaultOptions =
      _fn<_GetAllocatorNative>(78).asFunction();
  late final _ReleaseDart releaseEnv = _fn<_ReleaseNative>(92).asFunction();
  late final _ReleaseDart releaseStatus = _fn<_ReleaseNative>(93).asFunction();
  late final _ReleaseDart releaseMemoryInfo =
      _fn<_ReleaseNative>(94).asFunction();
  late final _ReleaseDart releaseSession = _fn<_ReleaseNative>(95).asFunction();
  late final _ReleaseDart releaseValue = _fn<_ReleaseNative>(96).asFunction();
  late final _ReleaseDart releaseTensorTypeAndShapeInfo =
      _fn<_ReleaseNative>(99).asFunction();
  late final _ReleaseDart releaseSessionOptions =
      _fn<_ReleaseNative>(100).asFunction();

  void check(ffi.Pointer<ffi.Void> status, String op) {
    if (status == ffi.nullptr) return;
    final msgPtr = getErrorMessage(status);
    final msg = msgPtr == ffi.nullptr ? 'error desconocido' : msgPtr.toDartString();
    releaseStatus(status);
    throw StateError('ONNX Runtime ($op): $msg');
  }
}

/// Sesión nativa cargada dentro del Isolate de inferencia.
class _OrtNativeSession {
  _OrtNativeSession._({
    required this.api,
    required this.env,
    required this.session,
    required this.memInfo,
    required this.inputNames,
    required this.outputName,
    required this.tokenizer,
  });

  static const int _ortApiVersion = 17;
  static const int _ortLogWarning = 2;
  static const int _ortEnableBasic = 1;
  static const int _ortArenaAllocator = 1;
  static const int _ortMemTypeDefault = 0;
  static const int _onnxTensorInt64 = 7;

  final _OrtApiTable api;
  final ffi.Pointer<ffi.Void> env;
  final ffi.Pointer<ffi.Void> session;
  final ffi.Pointer<ffi.Void> memInfo;
  final List<String> inputNames;
  final String outputName;
  final UnigramTokenizer tokenizer;

  static Future<_OrtNativeSession> open({
    required String modelPath,
    required String tokenizerPath,
    required int intraOpThreads,
    String? libraryPath,
  }) async {
    final tokenizer = await UnigramTokenizer.fromFile(tokenizerPath);
    final dylib = _openLibrary(libraryPath);
    final getApiBase = dylib
        .lookupFunction<_OrtGetApiBaseNative, _OrtGetApiBaseDart>('OrtGetApiBase');
    final apiBase = getApiBase();
    if (apiBase == ffi.nullptr) {
      throw StateError('OrtGetApiBase devolvió nullptr');
    }
    final getApi = apiBase[0].cast<ffi.NativeFunction<_GetApiNative>>().asFunction<_GetApiDart>();
    final apiPtr = getApi(_ortApiVersion);
    if (apiPtr == ffi.nullptr) {
      throw StateError('ONNX Runtime no soporta ORT_API_VERSION=$_ortApiVersion');
    }
    final api = _OrtApiTable(apiPtr);

    final envOut = calloc<ffi.Pointer<ffi.Void>>();
    final optsOut = calloc<ffi.Pointer<ffi.Void>>();
    final sessOut = calloc<ffi.Pointer<ffi.Void>>();
    final memOut = calloc<ffi.Pointer<ffi.Void>>();
    final logId = 'mednexo_embed'.toNativeUtf8();
    final modelPathPtr = modelPath.toNativeUtf8();

    ffi.Pointer<ffi.Void> env = ffi.nullptr;
    ffi.Pointer<ffi.Void> opts = ffi.nullptr;
    ffi.Pointer<ffi.Void> sess = ffi.nullptr;
    ffi.Pointer<ffi.Void> memInfo = ffi.nullptr;

    try {
      api.check(api.createEnv(_ortLogWarning, logId, envOut), 'CreateEnv');
      env = envOut.value;

      api.check(api.createSessionOptions(optsOut), 'CreateSessionOptions');
      opts = optsOut.value;

      api.check(
        api.setIntraOpNumThreads(opts, intraOpThreads),
        'SetIntraOpNumThreads',
      );
      api.check(
        api.setSessionGraphOptimizationLevel(opts, _ortEnableBasic),
        'SetSessionGraphOptimizationLevel',
      );
      api.check(
        api.createSession(env, modelPathPtr, opts, sessOut),
        'CreateSession',
      );
      sess = sessOut.value;

      api.check(
        api.createCpuMemoryInfo(_ortArenaAllocator, _ortMemTypeDefault, memOut),
        'CreateCpuMemoryInfo',
      );
      memInfo = memOut.value;

      final allocOut = calloc<ffi.Pointer<ffi.Void>>();
      final countOut = calloc<ffi.Size>();
      final nameOut = calloc<ffi.Pointer<Utf8>>();
      final inputNames = <String>[];
      var outputName = 'last_hidden_state';

      try {
        api.check(
          api.getAllocatorWithDefaultOptions(allocOut),
          'GetAllocatorWithDefaultOptions',
        );
        final allocator = allocOut.value;

        api.check(
          api.sessionGetInputCount(sess, countOut),
          'SessionGetInputCount',
        );
        final inCount = countOut.value;
        for (var i = 0; i < inCount; i++) {
          api.check(
            api.sessionGetInputName(sess, i, allocator, nameOut),
            'SessionGetInputName',
          );
          inputNames.add(nameOut.value.toDartString());
          api.check(api.allocatorFree(allocator, nameOut.value.cast()), 'AllocatorFree');
        }

        api.check(
          api.sessionGetOutputCount(sess, countOut),
          'SessionGetOutputCount',
        );
        if (countOut.value > 0) {
          api.check(
            api.sessionGetOutputName(sess, 0, allocator, nameOut),
            'SessionGetOutputName',
          );
          outputName = nameOut.value.toDartString();
          api.check(api.allocatorFree(allocator, nameOut.value.cast()), 'AllocatorFree');
        }
      } finally {
        calloc.free(allocOut);
        calloc.free(countOut);
        calloc.free(nameOut);
      }

      api.releaseSessionOptions(opts);
      opts = ffi.nullptr;

      return _OrtNativeSession._(
        api: api,
        env: env,
        session: sess,
        memInfo: memInfo,
        inputNames: inputNames,
        outputName: outputName,
        tokenizer: tokenizer,
      );
    } catch (_) {
      if (memInfo != ffi.nullptr) api.releaseMemoryInfo(memInfo);
      if (sess != ffi.nullptr) api.releaseSession(sess);
      if (opts != ffi.nullptr) api.releaseSessionOptions(opts);
      if (env != ffi.nullptr) api.releaseEnv(env);
      rethrow;
    } finally {
      calloc.free(envOut);
      calloc.free(optsOut);
      calloc.free(sessOut);
      calloc.free(memOut);
      calloc.free(logId);
      calloc.free(modelPathPtr);
    }
  }

  static ffi.DynamicLibrary _openLibrary(String? overridePath) {
    if (overridePath != null && overridePath.isNotEmpty) {
      return ffi.DynamicLibrary.open(overridePath);
    }
    if (Platform.isAndroid || Platform.isLinux) {
      return ffi.DynamicLibrary.open('libonnxruntime.so');
    }
    if (Platform.isIOS) {
      return ffi.DynamicLibrary.process();
    }
    if (Platform.isMacOS) {
      return ffi.DynamicLibrary.open('libonnxruntime.dylib');
    }
    if (Platform.isWindows) {
      return ffi.DynamicLibrary.open('onnxruntime.dll');
    }
    throw UnsupportedError('Plataforma sin soporte ONNX FFI');
  }

  List<Float32List> embedTexts(List<String> texts, {int maxLength = 256}) {
    if (texts.isEmpty) return const [];
    final batch = tokenizer.encodeBatch(texts, maxLength: maxLength);
    final batchSize = batch.inputIds.length;
    final seqLen = batch.inputIds.first.length;
    final elemCount = batchSize * seqLen;

    final idsBuf = calloc<ffi.Int64>(elemCount);
    final maskBuf = calloc<ffi.Int64>(elemCount);
    final typeBuf = calloc<ffi.Int64>(elemCount);
    final shapeBuf = calloc<ffi.Int64>(2);
    shapeBuf[0] = batchSize;
    shapeBuf[1] = seqLen;

    for (var b = 0; b < batchSize; b++) {
      final rowIds = batch.inputIds[b];
      final rowMask = batch.attentionMasks[b];
      final offset = b * seqLen;
      for (var t = 0; t < seqLen; t++) {
        idsBuf[offset + t] = rowIds[t];
        maskBuf[offset + t] = rowMask[t];
        typeBuf[offset + t] = 0;
      }
    }

    final inputNamePtrs = calloc<ffi.Pointer<Utf8>>(inputNames.length);
    final inputValues = calloc<ffi.Pointer<ffi.Void>>(inputNames.length);
    final outputNamePtrs = calloc<ffi.Pointer<Utf8>>(1);
    final outputValues = calloc<ffi.Pointer<ffi.Void>>(1);
    final allocatedNames = <ffi.Pointer<Utf8>>[];
    final createdTensors = <ffi.Pointer<ffi.Void>>[];

    try {
      final byteLen = elemCount * ffi.sizeOf<ffi.Int64>();
      for (var i = 0; i < inputNames.length; i++) {
        final name = inputNames[i];
        final namePtr = name.toNativeUtf8();
        allocatedNames.add(namePtr);
        inputNamePtrs[i] = namePtr;

        final dataPtr = switch (name) {
          'input_ids' => idsBuf.cast<ffi.Void>(),
          'attention_mask' => maskBuf.cast<ffi.Void>(),
          _ => typeBuf.cast<ffi.Void>(),
        };

        final valOut = calloc<ffi.Pointer<ffi.Void>>();
        try {
          api.check(
            api.createTensorWithDataAsOrtValue(
              memInfo,
              dataPtr,
              byteLen,
              shapeBuf,
              2,
              _onnxTensorInt64,
              valOut,
            ),
            'CreateTensorWithDataAsOrtValue($name)',
          );
          inputValues[i] = valOut.value;
          createdTensors.add(valOut.value);
        } finally {
          calloc.free(valOut);
        }
      }

      final outNamePtr = outputName.toNativeUtf8();
      allocatedNames.add(outNamePtr);
      outputNamePtrs[0] = outNamePtr;
      outputValues[0] = ffi.nullptr;

      api.check(
        api.run(
          session,
          ffi.nullptr,
          inputNamePtrs,
          inputValues,
          inputNames.length,
          outputNamePtrs,
          1,
          outputValues,
        ),
        'Run',
      );

      final outTensor = outputValues[0];
      if (outTensor == ffi.nullptr) {
        throw StateError('ONNX Run devolvió tensor de salida nulo');
      }

      final shapeInfoOut = calloc<ffi.Pointer<ffi.Void>>();
      final dimCountOut = calloc<ffi.Size>();
      final dataOut = calloc<ffi.Pointer<ffi.Void>>();
      try {
        api.check(
          api.getTensorTypeAndShape(outTensor, shapeInfoOut),
          'GetTensorTypeAndShape',
        );
        final shapeInfo = shapeInfoOut.value;
        try {
          api.check(
            api.getDimensionsCount(shapeInfo, dimCountOut),
            'GetDimensionsCount',
          );
          final rank = dimCountOut.value;
          final dims = calloc<ffi.Int64>(rank);
          try {
            api.check(api.getDimensions(shapeInfo, dims, rank), 'GetDimensions');
            api.check(
              api.getTensorMutableData(outTensor, dataOut),
              'GetTensorMutableData',
            );
            final floatPtr = dataOut.value.cast<ffi.Float>();

            if (rank == 3) {
              // [B, T, H] -> mean pooling ponderado por attention_mask + L2 norm.
              final outBatch = dims[0];
              final outSeq = dims[1];
              final hidden = dims[2];
              final totalFloats = outBatch * outSeq * hidden;
              final raw = floatPtr.asTypedList(totalFloats);
              return _meanPoolAndNormalize(
                raw: raw,
                batchSize: outBatch,
                seqLen: outSeq,
                hiddenSize: hidden,
                attentionMasks: batch.attentionMasks,
              );
            } else if (rank == 2) {
              // [B, H] -> ya pooled; solo normalizar L2.
              final outBatch = dims[0];
              final hidden = dims[1];
              final raw = floatPtr.asTypedList(outBatch * hidden);
              return [
                for (var b = 0; b < outBatch; b++)
                  _l2Normalize(
                    Float32List.fromList(
                      raw.sublist(b * hidden, (b + 1) * hidden),
                    ),
                  ),
              ];
            } else {
              throw StateError('Rango de tensor de salida inesperado: $rank');
            }
          } finally {
            calloc.free(dims);
          }
        } finally {
          api.releaseTensorTypeAndShapeInfo(shapeInfo);
        }
      } finally {
        calloc.free(shapeInfoOut);
        calloc.free(dimCountOut);
        calloc.free(dataOut);
        api.releaseValue(outTensor);
      }
    } finally {
      for (final tensor in createdTensors) {
        api.releaseValue(tensor);
      }
      for (final ptr in allocatedNames) {
        calloc.free(ptr);
      }
      calloc.free(inputNamePtrs);
      calloc.free(inputValues);
      calloc.free(outputNamePtrs);
      calloc.free(outputValues);
      calloc.free(idsBuf);
      calloc.free(maskBuf);
      calloc.free(typeBuf);
      calloc.free(shapeBuf);
    }
  }

  static List<Float32List> _meanPoolAndNormalize({
    required Float32List raw,
    required int batchSize,
    required int seqLen,
    required int hiddenSize,
    required List<List<int>> attentionMasks,
  }) {
    final results = <Float32List>[];
    for (var b = 0; b < batchSize; b++) {
      final vec = Float32List(hiddenSize);
      final mask = attentionMasks[b];
      var validTokens = 0.0;
      final batchBase = b * seqLen * hiddenSize;

      for (var t = 0; t < seqLen; t++) {
        if (mask[t] == 0) continue;
        validTokens += 1.0;
        final tokenBase = batchBase + t * hiddenSize;
        for (var h = 0; h < hiddenSize; h++) {
          vec[h] += raw[tokenBase + h];
        }
      }

      if (validTokens > 0.0) {
        final inv = 1.0 / validTokens;
        for (var h = 0; h < hiddenSize; h++) {
          vec[h] *= inv;
        }
      }
      results.add(_l2Normalize(vec));
    }
    return results;
  }

  static Float32List _l2Normalize(Float32List vec) {
    var normSq = 0.0;
    for (var i = 0; i < vec.length; i++) {
      final v = vec[i];
      normSq += v * v;
    }
    final norm = math.sqrt(normSq);
    if (norm > 1e-12) {
      final inv = 1.0 / norm;
      for (var i = 0; i < vec.length; i++) {
        vec[i] = vec[i] * inv;
      }
    }
    return vec;
  }

  void close() {
    api.releaseMemoryInfo(memInfo);
    api.releaseSession(session);
    api.releaseEnv(env);
  }
}

// --- Protocolo del worker Isolate para no bloquear el hilo de UI ---

void _workerEntry(SendPort mainPort) {
  final commandPort = ReceivePort();
  mainPort.send(commandPort.sendPort);

  _OrtNativeSession? session;

  commandPort.listen((dynamic rawMsg) async {
    if (rawMsg is! Map<String, Object?>) return;
    final reply = rawMsg['reply'] as SendPort?;
    final cmd = rawMsg['cmd'] as String?;
    try {
      switch (cmd) {
        case 'load':
          session?.close();
          session = null;
          session = await _OrtNativeSession.open(
            modelPath: rawMsg['modelPath']! as String,
            tokenizerPath: rawMsg['tokenizerPath']! as String,
            intraOpThreads: (rawMsg['intraOpThreads'] as int?) ?? 2,
            libraryPath: rawMsg['libraryPath'] as String?,
          );
          reply?.send(<String, Object?>{'ok': true});
          break;
        case 'embed':
          final active = session;
          if (active == null) {
            throw StateError('Modelo ONNX no cargado');
          }
          final texts = (rawMsg['texts']! as List).cast<String>();
          final maxLength = (rawMsg['maxLength'] as int?) ?? 256;
          final vectors = active.embedTexts(texts, maxLength: maxLength);
          reply?.send(<String, Object?>{
            'ok': true,
            'vectors': [
              for (final v in vectors) TransferableTypedData.fromList([v]),
            ],
          });
          break;
        case 'dispose':
          session?.close();
          session = null;
          reply?.send(<String, Object?>{'ok': true});
          commandPort.close();
          break;
        default:
          reply?.send(<String, Object?>{'ok': false, 'error': 'Comando $cmd'});
      }
    } catch (e) {
      reply?.send(<String, Object?>{'ok': false, 'error': '$e'});
    }
  });
}

class _FfiOnnxEmbeddingRunner implements OnnxEmbeddingRunner {
  Isolate? _isolate;
  SendPort? _workerPort;
  bool _loaded = false;
  Future<void> _serial = Future<void>.value();

  @override
  bool get isSupported =>
      Platform.isAndroid ||
      Platform.isIOS ||
      Platform.isLinux ||
      Platform.isMacOS ||
      Platform.isWindows;

  @override
  bool get isLoaded => _loaded;

  Future<void> _ensureIsolate() async {
    if (_workerPort != null) return;
    final ready = ReceivePort();
    _isolate = await Isolate.spawn(_workerEntry, ready.sendPort);
    _workerPort = await ready.first as SendPort;
    ready.close();
  }

  Future<Map<String, Object?>> _call(Map<String, Object?> payload) {
    final next = _serial.then((_) async {
      await _ensureIsolate();
      final reply = ReceivePort();
      _workerPort!.send({...payload, 'reply': reply.sendPort});
      final response = (await reply.first) as Map<String, Object?>;
      reply.close();
      if (response['ok'] != true) {
        throw StateError('${response['error'] ?? 'Error ONNX'}');
      }
      return response;
    });
    _serial = next.then((_) {}, onError: (_) {});
    return next;
  }

  @override
  Future<void> load({
    required String modelPath,
    required String tokenizerPath,
    int intraOpThreads = 2,
    String? libraryPath,
  }) async {
    await _call({
      'cmd': 'load',
      'modelPath': modelPath,
      'tokenizerPath': tokenizerPath,
      'intraOpThreads': intraOpThreads,
      'libraryPath': libraryPath,
    });
    _loaded = true;
  }

  @override
  Future<List<Float32List>> embedTexts(
    List<String> texts, {
    int maxLength = 256,
  }) async {
    if (!_loaded) {
      throw StateError('Debe cargar el modelo ONNX antes de calcular embeddings.');
    }
    if (texts.isEmpty) return const [];
    final res = await _call({
      'cmd': 'embed',
      'texts': texts,
      'maxLength': maxLength,
    });
    final rawList = (res['vectors']! as List).cast<TransferableTypedData>();
    return [
      for (final item in rawList) item.materialize().asFloat32List(),
    ];
  }

  @override
  Future<void> dispose() async {
    _loaded = false;
    if (_workerPort != null) {
      try {
        await _call({'cmd': 'dispose'});
      } catch (_) {
        // Ignorar si el worker ya cerró.
      }
    }
    _isolate?.kill(priority: Isolate.immediate);
    _isolate = null;
    _workerPort = null;
  }
}

OnnxEmbeddingRunner createPlatformOnnxEmbeddingRunner() =>
    _FfiOnnxEmbeddingRunner();
