import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart' hide Sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/api_client.dart';
import '../../api/models.dart';

/// Estado del paquete DLC offline (RAG ligero + modelo embeddings ONNX).
enum DlcStatus {
  unsupported,
  notInstalled,
  checking,
  downloading,
  verifying,
  extracting,
  installed,
  error,
}

/// Rutas resueltas en disco de un paquete DLC instalado y verificado.
class InstalledDlcPaths {
  const InstalledDlcPaths({
    required this.version,
    required this.rootDir,
    required this.ragDbPath,
    required this.modelPath,
    required this.tokenizerPath,
    required this.manifestPath,
  });

  final String version;
  final String rootDir;
  final String ragDbPath;
  final String modelPath;
  final String tokenizerPath;
  final String manifestPath;

  bool get allExist =>
      File(ragDbPath).existsSync() &&
      File(modelPath).existsSync() &&
      File(tokenizerPath).existsSync() &&
      File(manifestPath).existsSync();
}

/// Gestor de descarga, verificación criptográfica (SHA-256 + Ed25519) e
/// instalación atómica del paquete DLC Offline Plus (#57).
///
/// Reglas de seguridad (ADR 0020 / ADR 0022):
/// - Descarga únicamente desde la API propia de MedNexo (`/v1/dlc/*`); nunca
///   contacta Hugging Face ni contiene `HF_TOKEN`.
/// - Reanuda descargas interrumpidas usando `.part` + cabecera `Range`.
/// - Verifica SHA-256 de cada artefacto y firma Ed25519 del `manifest.json`
///   contra la clave pública fijada en el binario antes de activar la versión.
class DlcManager extends ChangeNotifier {
  DlcManager({
    required this.api,
    this.baseDirectoryProvider,
    String? pinnedPublicKeyPem,
  }) : _pinnedPublicKeyPem = pinnedPublicKeyPem ?? defaultPinnedPublicKeyPem;

  /// Clave pública Ed25519 canónica (`infra/rag/keys/rag_signing_public.pem`).
  static const String defaultPinnedPublicKeyPem =
      '-----BEGIN PUBLIC KEY-----\n'
      'MCowBQYDK2VwAyEAg2Yh8uJNn/H/0p2apYldkT/2yY09cfPesPirW6QZ5sI=\n'
      '-----END PUBLIC KEY-----\n';

  static const String _kPrefProEnabled = 'mednexo.dlc.pro_mode_enabled';
  static const String _kPrefInstalledVersion = 'mednexo.dlc.installed_version';

  final ApiClient api;
  final Future<Directory> Function()? baseDirectoryProvider;
  final String _pinnedPublicKeyPem;

  DlcStatus _status = kIsWeb ? DlcStatus.unsupported : DlcStatus.notInstalled;
  DlcBundle? _catalog;
  InstalledDlcPaths? _installed;
  bool _proModeEnabled = false;
  int _bytesDownloaded = 0;
  int _totalBytes = 0;
  String? _currentStepLabel;
  String? _error;
  bool _cancelRequested = false;
  bool _disposed = false;
  int _installedDiskBytes = 0;

  DlcStatus get status => _status;
  DlcBundle? get catalog => _catalog;
  InstalledDlcPaths? get installedPaths => _installed;
  bool get isSupported => !kIsWeb;
  bool get isInstalled =>
      _status == DlcStatus.installed && _installed != null;
  bool get isBusy =>
      _status == DlcStatus.checking ||
      _status == DlcStatus.downloading ||
      _status == DlcStatus.verifying ||
      _status == DlcStatus.extracting;

  /// `true` cuando el paquete está instalado y el usuario tiene el Modo Pro activo.
  bool get isProActive => isInstalled && _proModeEnabled;
  bool get proModeEnabled => _proModeEnabled;

  int get bytesDownloaded => _bytesDownloaded;
  int get totalBytes => _totalBytes;
  double get progress =>
      _totalBytes > 0 ? (_bytesDownloaded / _totalBytes).clamp(0.0, 1.0) : 0.0;
  String? get currentStepLabel => _currentStepLabel;
  String? get error => _error;
  int get installedDiskBytes => _installedDiskBytes;

  /// Restaura estado local desde disco y preferencias sin hacer llamadas de red.
  Future<void> initialize() async {
    if (kIsWeb) {
      _status = DlcStatus.unsupported;
      _notify();
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final savedVersion = prefs.getString(_kPrefInstalledVersion);
      final savedPro = prefs.getBool(_kPrefProEnabled) ?? true;
      final baseDir = await _resolveBaseDir();

      String? candidateVersion = savedVersion;
      if (candidateVersion == null || candidateVersion.isEmpty) {
        // Detectar instalación previa en disco si las prefs se limpiaron.
        final modelsRoot = Directory(p.join(baseDir.path, 'models', 'rag'));
        if (modelsRoot.existsSync()) {
          for (final entity in modelsRoot.listSync()) {
            if (entity is Directory && !p.basename(entity.path).endsWith('.tmp')) {
              final paths = _pathsFor(baseDir, p.basename(entity.path));
              if (paths.allExist) {
                candidateVersion = paths.version;
                break;
              }
            }
          }
        }
      }

      if (candidateVersion != null && candidateVersion.isNotEmpty) {
        final paths = _pathsFor(baseDir, candidateVersion);
        if (paths.allExist) {
          _installed = paths;
          _proModeEnabled = savedPro;
          _status = DlcStatus.installed;
          _installedDiskBytes = _measureDiskBytes(Directory(paths.rootDir));
          _notify();
          return;
        }
      }

      _installed = null;
      _proModeEnabled = false;
      _status = DlcStatus.notInstalled;
      _installedDiskBytes = 0;
      _notify();
    } catch (e) {
      _status = DlcStatus.notInstalled;
      _error = 'No se pudo comprobar el paquete DLC local: $e';
      _notify();
    }
  }

  /// Consulta `GET /v1/dlc/catalog` para saber tamaño y disponibilidad.
  Future<DlcBundle?> refreshCatalog() async {
    if (kIsWeb) return null;
    try {
      final bundle = await api.dlcCatalog();
      _catalog = bundle;
      _error = null;
      _notify();
      return bundle;
    } catch (e) {
      _error = '$e';
      _notify();
      return null;
    }
  }

  /// Activa o desactiva el Modo Pro local (solo si el paquete ya está instalado).
  Future<void> setProModeEnabled(bool enabled) async {
    if (!isInstalled && enabled) return;
    _proModeEnabled = enabled;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_kPrefProEnabled, enabled);
    } catch (_) {
      // Silencioso en entornos sin SharedPreferences.
    }
    _notify();
  }

  void cancelDownload() {
    _cancelRequested = true;
    _notify();
  }

  /// Descarga, verifica (SHA-256 + Ed25519) e instala el paquete DLC completo.
  ///
  /// Al terminar con éxito activa automáticamente el Modo Pro local.
  Future<bool> downloadAndInstall() async {
    if (kIsWeb || isBusy) return false;
    _cancelRequested = false;
    _error = null;
    _status = DlcStatus.checking;
    _currentStepLabel = 'Consultando catálogo del paquete Pro...';
    _bytesDownloaded = 0;
    _totalBytes = 0;
    _notify();

    try {
      final bundle = await api.dlcCatalog();
      _catalog = bundle;
      if (!bundle.available) {
        throw StateError(
          'El servidor todavía no tiene configurado HF_TOKEN para distribuir el paquete DLC.',
        );
      }

      final manifestArt = bundle.artifactById('rag_manifest');
      final tarballArt = bundle.artifactById('rag_db_tarball');
      final modelArt = bundle.artifactById('embed_model');
      final tokArt = bundle.artifactById('embed_tokenizer');
      if (manifestArt == null ||
          tarballArt == null ||
          modelArt == null ||
          tokArt == null) {
        throw StateError('Catálogo DLC incompleto en el servidor.');
      }

      final ordered = [manifestArt, tokArt, tarballArt, modelArt];
      _totalBytes = bundle.totalBytes > 0
          ? bundle.totalBytes
          : ordered.fold<int>(0, (acc, a) => acc + a.bytes);

      final baseDir = await _resolveBaseDir();
      final stagingDir = Directory(
        p.join(baseDir.path, 'models', 'rag', '${bundle.version}.staging'),
      );
      await stagingDir.create(recursive: true);

      // Calcular bytes ya presentes en `.part` o archivos completos para reanudación.
      var completedBytes = 0;
      for (final art in ordered) {
        final finalFile = File(p.join(stagingDir.path, art.filename));
        final partFile = File(p.join(stagingDir.path, '${art.filename}.part'));
        if (finalFile.existsSync()) {
          completedBytes += finalFile.lengthSync();
        } else if (partFile.existsSync()) {
          completedBytes += partFile.lengthSync();
        }
      }
      _bytesDownloaded = completedBytes.clamp(0, _totalBytes);
      _status = DlcStatus.downloading;
      _notify();

      // 1) Descarga reanudable + SHA-256 por artefacto.
      var priorBytes = 0;
      for (final art in ordered) {
        _checkCancelled();
        final finalFile = File(p.join(stagingDir.path, art.filename));
        final partFile = File(p.join(stagingDir.path, '${art.filename}.part'));

        // Si ya fue descargado en un intento previo y su hash coincide, saltar.
        if (finalFile.existsSync()) {
          final existingHash = await sha256File(finalFile);
          if (existingHash == art.sha256.toLowerCase()) {
            priorBytes += finalFile.lengthSync();
            _bytesDownloaded = priorBytes.clamp(0, _totalBytes);
            _notify();
            continue;
          }
          await finalFile.delete();
        }

        _currentStepLabel = 'Descargando ${_friendlyName(art.id)}...';
        _notify();

        await _downloadArtifactResumable(
          artifact: art,
          partFile: partFile,
          onProgress: (artBytes) {
            _bytesDownloaded = (priorBytes + artBytes).clamp(0, _totalBytes);
            _notify();
          },
        );
        _checkCancelled();

        _status = DlcStatus.verifying;
        _currentStepLabel = 'Verificando integridad de ${_friendlyName(art.id)}...';
        _notify();

        final actualHash = await sha256File(partFile);
        if (actualHash != art.sha256.toLowerCase()) {
          await partFile.delete();
          throw StateError(
            'Error de integridad SHA-256 en ${art.filename}. Reintenta la descarga.',
          );
        }

        await partFile.rename(finalFile.path);
        priorBytes += finalFile.lengthSync();
        _bytesDownloaded = priorBytes.clamp(0, _totalBytes);
        _status = DlcStatus.downloading;
        _notify();
      }

      // 2) Verificación criptográfica Ed25519 del manifest.json + cruce de SHA-256.
      _checkCancelled();
      _status = DlcStatus.verifying;
      _currentStepLabel = 'Verificando firma Ed25519 del paquete clínico...';
      _notify();

      final manifestFile = File(p.join(stagingDir.path, manifestArt.filename));
      final manifestRaw = await manifestFile.readAsString();
      final signatureOk = await verifyManifestEd25519(
        manifestJson: manifestRaw,
        publicKeyPem: _pinnedPublicKeyPem,
      );
      if (!signatureOk) {
        throw StateError(
          'Firma Ed25519 inválida en manifest.json. Instalación abortada.',
        );
      }

      final manifestMap = jsonDecode(manifestRaw) as Map<String, dynamic>;
      final manifestTarSha = ((manifestMap['artifacts']
              as Map<String, dynamic>?)?['rag_ligero_tarball']
          as Map<String, dynamic>?)?['sha256'] as String?;
      if (manifestTarSha != null &&
          manifestTarSha.toLowerCase() != tarballArt.sha256.toLowerCase()) {
        throw StateError(
          'El SHA-256 del RAG no coincide con el manifest firmado.',
        );
      }

      // 3) Extracción en streaming (bajo consumo de RAM) e instalación atómica.
      _checkCancelled();
      _status = DlcStatus.extracting;
      _currentStepLabel = 'Descomprimiendo base clínica (75 MB)...';
      _notify();

      final installTmpDir = Directory(
        p.join(baseDir.path, 'models', 'rag', '${bundle.version}.tmp'),
      );
      if (installTmpDir.existsSync()) {
        await installTmpDir.delete(recursive: true);
      }
      await installTmpDir.create(recursive: true);

      final tarballFile = File(p.join(stagingDir.path, tarballArt.filename));
      final dbOutFile = File(p.join(installTmpDir.path, 'rag_ligero.db'));
      await _extractRagDbStreaming(tarballFile, dbOutFile);

      // Mover los artefactos finales al directorio temporal listo para activar.
      await manifestFile.rename(p.join(installTmpDir.path, 'manifest.json'));
      await File(p.join(stagingDir.path, modelArt.filename))
          .rename(p.join(installTmpDir.path, modelArt.filename));
      await File(p.join(stagingDir.path, tokArt.filename))
          .rename(p.join(installTmpDir.path, tokArt.filename));

      // Eliminar tarball comprimido y staging para liberar ~38 MB de disco.
      if (stagingDir.existsSync()) {
        await stagingDir.delete(recursive: true);
      }

      final targetDir = Directory(
        p.join(baseDir.path, 'models', 'rag', bundle.version),
      );
      if (targetDir.existsSync()) {
        await targetDir.delete(recursive: true);
      }
      await installTmpDir.rename(targetDir.path);

      final paths = _pathsFor(baseDir, bundle.version);
      if (!paths.allExist) {
        throw StateError('Faltan archivos tras la extracción del paquete DLC.');
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kPrefInstalledVersion, bundle.version);
      await prefs.setBool(_kPrefProEnabled, true);

      _installed = paths;
      _proModeEnabled = true;
      _status = DlcStatus.installed;
      _currentStepLabel = null;
      _installedDiskBytes = _measureDiskBytes(targetDir);
      _notify();
      return true;
    } on _DownloadCancelled {
      _status = _installed != null ? DlcStatus.installed : DlcStatus.notInstalled;
      _currentStepLabel = null;
      _error = null;
      _notify();
      return false;
    } catch (e) {
      _status = DlcStatus.error;
      _currentStepLabel = null;
      _error = '$e';
      _notify();
      return false;
    }
  }

  /// Desinstala el paquete DLC del dispositivo y vuelve al Modo Lite.
  Future<void> uninstall() async {
    if (kIsWeb || isBusy) return;
    try {
      final baseDir = await _resolveBaseDir();
      final ragRoot = Directory(p.join(baseDir.path, 'models', 'rag'));
      if (ragRoot.existsSync()) {
        await ragRoot.delete(recursive: true);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kPrefInstalledVersion);
      await prefs.setBool(_kPrefProEnabled, false);
    } catch (_) {
      // Continuar limpieza de estado en memoria.
    }
    _installed = null;
    _proModeEnabled = false;
    _status = DlcStatus.notInstalled;
    _bytesDownloaded = 0;
    _totalBytes = 0;
    _installedDiskBytes = 0;
    _error = null;
    _notify();
  }

  Future<void> _downloadArtifactResumable({
    required DlcArtifact artifact,
    required File partFile,
    required void Function(int bytes) onProgress,
  }) async {
    var existingBytes = partFile.existsSync() ? partFile.lengthSync() : 0;
    if (artifact.bytes > 0 && existingBytes > artifact.bytes) {
      await partFile.delete();
      existingBytes = 0;
    }
    if (artifact.bytes > 0 && existingBytes == artifact.bytes) {
      onProgress(existingBytes);
      return;
    }

    final response = await api.openDlcArtifactStream(
      artifact.downloadPath,
      rangeStart: existingBytes,
    );

    if (response.statusCode == 416) {
      await response.stream.drain<void>();
      if (partFile.existsSync()) await partFile.delete();
      return _downloadArtifactResumable(
        artifact: artifact,
        partFile: partFile,
        onProgress: onProgress,
      );
    }

    if (response.statusCode != 200 && response.statusCode != 206) {
      final errBody = await response.stream.bytesToString();
      throw StateError(
        'Error HTTP ${response.statusCode} al descargar ${artifact.filename}'
        '${errBody.isNotEmpty ? ': $errBody' : ''}',
      );
    }

    final append = response.statusCode == 206 && existingBytes > 0;
    var received = append ? existingBytes : 0;
    final sink = partFile.openWrite(
      mode: append ? FileMode.append : FileMode.write,
    );

    try {
      await for (final chunk in response.stream) {
        if (_cancelRequested) {
          throw const _DownloadCancelled();
        }
        sink.add(chunk);
        received += chunk.length;
        onProgress(received);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
  }

  Future<void> _extractRagDbStreaming(File tarGzFile, File outDbFile) async {
    final tarFile = File('${tarGzFile.path}.tar');
    try {
      // Paso 1: Gunzip en streaming directo a disco (pico RAM < 2 MB).
      final tarSink = tarFile.openWrite();
      try {
        await for (final chunk in tarGzFile.openRead().transform(gzip.decoder)) {
          _checkCancelled();
          tarSink.add(chunk);
        }
        await tarSink.flush();
      } finally {
        await tarSink.close();
      }

      // Paso 2: Extraer entrada `rag_ligero.db` desde el `.tar` sin cargar todo en RAM.
      final input = InputFileStream(tarFile.path);
      try {
        final archive = TarDecoder().decodeStream(input);
        var extracted = false;
        for (final entry in archive) {
          if (!entry.isFile) continue;
          final baseName = p.basename(entry.name);
          if (baseName == 'rag_ligero.db' || baseName.endsWith('.db')) {
            final output = OutputFileStream(outDbFile.path);
            try {
              entry.writeContent(output);
            } finally {
              output.closeSync();
            }
            extracted = true;
            break;
          }
        }
        if (!extracted) {
          throw StateError(
            'El paquete comprimido no contiene rag_ligero.db.',
          );
        }
      } finally {
        input.closeSync();
      }
    } finally {
      if (tarFile.existsSync()) {
        await tarFile.delete();
      }
    }
  }

  Future<Directory> _resolveBaseDir() async {
    if (baseDirectoryProvider != null) {
      return baseDirectoryProvider!();
    }
    return getApplicationSupportDirectory();
  }

  InstalledDlcPaths _pathsFor(Directory baseDir, String version) {
    final root = p.join(baseDir.path, 'models', 'rag', version);
    return InstalledDlcPaths(
      version: version,
      rootDir: root,
      ragDbPath: p.join(root, 'rag_ligero.db'),
      modelPath: p.join(root, 'model_qint8_avx512_vnni.onnx'),
      tokenizerPath: p.join(root, 'tokenizer.json'),
      manifestPath: p.join(root, 'manifest.json'),
    );
  }

  static int _measureDiskBytes(Directory dir) {
    if (!dir.existsSync()) return 0;
    var total = 0;
    for (final entity in dir.listSync(recursive: true)) {
      if (entity is File) {
        total += entity.lengthSync();
      }
    }
    return total;
  }

  static String _friendlyName(String artifactId) => switch (artifactId) {
        'rag_manifest' => 'manifiesto firmado',
        'rag_db_tarball' => 'base clínica RAG y CIE-10 (38 MB)',
        'embed_model' => 'modelo neuronal e5-small (118 MB)',
        'embed_tokenizer' => 'vocabulario multilingüe (17 MB)',
        _ => artifactId,
      };

  void _checkCancelled() {
    if (_cancelRequested) throw const _DownloadCancelled();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  // --- Utilidades criptográficas puras y testeables ---

  /// Calcula el digest SHA-256 en hex minúsculas leyendo en streaming.
  static Future<String> sha256File(File file) async {
    final sink = Sha256().newHashSink();
    await for (final chunk in file.openRead()) {
      sink.add(chunk);
    }
    sink.close();
    final hash = await sink.hash();
    return _bytesToHex(hash.bytes);
  }

  /// Verifica la firma `signature_ed25519` de un `manifest.json` contra una
  /// clave pública SPKI PEM Ed25519 (`infra/rag/keys/rag_signing_public.pem`).
  static Future<bool> verifyManifestEd25519({
    required String manifestJson,
    required String publicKeyPem,
  }) async {
    final decoded = jsonDecode(manifestJson);
    if (decoded is! Map<String, dynamic>) return false;
    final sigB64 = decoded['signature_ed25519'];
    if (sigB64 is! String || sigB64.trim().isEmpty) return false;

    final payloadMap = Map<String, dynamic>.from(decoded)
      ..remove('signature_ed25519');
    final canonical = canonicalJsonEncode(payloadMap);

    final rawPubKey = extractEd25519RawPublicKeyFromPem(publicKeyPem);
    final sigBytes = base64Decode(sigB64.trim());
    if (sigBytes.length != 64 || rawPubKey.length != 32) return false;

    final algorithm = Ed25519();
    final publicKey = SimplePublicKey(rawPubKey, type: KeyPairType.ed25519);
    return algorithm.verify(
      utf8.encode(canonical),
      signature: Signature(sigBytes, publicKey: publicKey),
    );
  }

  /// Serializa JSON canónico con claves ordenadas recursivamente y separadores
  /// compactos (equivalente a `json.dumps(obj, sort_keys=True, separators=(',', ':'), ensure_ascii=False)`).
  static String canonicalJsonEncode(Object? value) {
    if (value is Map) {
      final keys = value.keys.map((k) => k.toString()).toList()..sort();
      final buf = StringBuffer('{');
      for (var i = 0; i < keys.length; i++) {
        if (i > 0) buf.write(',');
        final k = keys[i];
        buf.write(jsonEncode(k));
        buf.write(':');
        buf.write(canonicalJsonEncode(value[k]));
      }
      buf.write('}');
      return buf.toString();
    }
    if (value is List) {
      final buf = StringBuffer('[');
      for (var i = 0; i < value.length; i++) {
        if (i > 0) buf.write(',');
        buf.write(canonicalJsonEncode(value[i]));
      }
      buf.write(']');
      return buf.toString();
    }
    return jsonEncode(value);
  }

  /// Extrae los 32 bytes crudos de la clave pública Ed25519 de un PEM SPKI.
  static Uint8List extractEd25519RawPublicKeyFromPem(String pem) {
    final body = pem
        .split('\n')
        .where((line) => !line.trim().startsWith('-----'))
        .join()
        .replaceAll(RegExp(r'\s+'), '');
    final der = base64Decode(body);
    if (der.length < 32) {
      throw const FormatException('Clave pública Ed25519 PEM inválida');
    }
    // SPKI DER para Ed25519 tiene 12 bytes de cabecera ASN.1 + 32 bytes de clave.
    return Uint8List.fromList(der.sublist(der.length - 32));
  }

  static String _bytesToHex(List<int> bytes) {
    final buf = StringBuffer();
    for (final b in bytes) {
      buf.write(b.toRadixString(16).padLeft(2, '0'));
    }
    return buf.toString();
  }
}

class _DownloadCancelled implements Exception {
  const _DownloadCancelled();
}
