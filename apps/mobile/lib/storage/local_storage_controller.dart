import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../calculators/registry/asset_calculator_source.dart';
import '../../calculators/registry/calculator_registry.dart';
import '../../templates/models/template_models.dart';
import '../../templates/registry/asset_template_source.dart';
import '../../templates/registry/template_registry.dart';
import '../platform/storage/clinical_storage.dart';
import 'dek_manager.dart';
import 'mednexo_database.dart';
import 'migrations/database_migrations.dart';
import 'repositories/drift_calculator_store.dart';
import 'repositories/drift_encounter_repository.dart';
import 'repositories/drift_note_draft_store.dart';
import 'repositories/drift_note_fragment_repository.dart';
import 'repositories/drift_note_repository.dart';
import 'repositories/drift_patient_repository.dart';
import 'repositories/drift_template_store.dart';
import '../platform/secure/keystore_secure_store.dart';
import 'storage_exceptions.dart';
import 'temp_file_cleaner.dart';
import 'user_data_wipe_service.dart';
export '../platform/storage/clinical_storage.dart' show StorageStatus;

/// Controlador raíz del ciclo de vida de la base de datos cifrada, los stores
/// Drift y los registros de plantillas/calculadoras.
class LocalStorageController extends ChangeNotifier implements ClinicalStorage {
  LocalStorageController({
    Future<Directory> Function()? directoryProvider,
    Future<Directory> Function()? documentsDirectoryProvider,
    Future<Directory> Function()? cacheDirectoryProvider,
    TempFileCleaner? tempFileCleaner,
    SecureKeyValueStore? secureStore,
    OfficialTemplateSource? officialTemplateSource,
    OfficialCalculatorSource? officialCalculatorSource,
    this.databaseFileName = defaultDatabaseFileName,
    this.schemaVersion = kCurrentDbSchemaVersion,
    this.migrationPlan = DatabaseMigrationPlan.production,
  })  : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory,
        _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory,
        _cacheDirectoryProvider =
            cacheDirectoryProvider ?? getTemporaryDirectory,
        _tempFileCleaner = tempFileCleaner ??
            NativeTempFileCleaner(
              cacheDirectoryProvider: cacheDirectoryProvider,
              documentsDirectoryProvider: documentsDirectoryProvider,
            ),
        _secureStore = secureStore ?? FlutterSecureKeyValueStore(),
        _officialTemplateSource =
            officialTemplateSource ?? AssetTemplateSource(),
        _officialCalculatorSource =
            officialCalculatorSource ?? AssetCalculatorSource();

  static const String defaultDatabaseFileName = 'mednexo_clinical.db';

  final Future<Directory> Function() _directoryProvider;
  final Future<Directory> Function() _documentsDirectoryProvider;
  final Future<Directory> Function() _cacheDirectoryProvider;
  final TempFileCleaner _tempFileCleaner;
  final SecureKeyValueStore _secureStore;
  final OfficialTemplateSource _officialTemplateSource;
  final OfficialCalculatorSource _officialCalculatorSource;
  final String databaseFileName;
  final int schemaVersion;
  final DatabaseMigrationPlan migrationPlan;

  StorageStatus _status = StorageStatus.uninitialized;
  String? _errorMessage;
  DatabaseDecryptionException? _decryptionError;
  File? _databaseFile;

  MedNexoDatabase? _database;
  DriftTemplateStore? _templateStore;
  DriftCalculatorStore? _calculatorStore;
  DriftNoteRepository? _noteRepository;
  DriftNoteDraftStore? _noteDraftStore;
  DriftNoteFragmentRepository? _noteFragmentRepository;
  DriftPatientRepository? _patientRepository;
  DriftEncounterRepository? _encounterRepository;
  TemplateRegistry? _templateRegistry;
  CalculatorRegistry? _calculatorRegistry;

  @override
  StorageStatus get status => _status;
  @override
  String? get errorMessage => _errorMessage;
  DatabaseDecryptionException? get decryptionError => _decryptionError;
  File? get databaseFile => _databaseFile;

  @override
  String? get databaseFilePath => _databaseFile?.path;

  @override
  bool get isReady => _status == StorageStatus.ready;
  @override
  bool get hasDecryptionError => _status == StorageStatus.decryptionError;

  MedNexoDatabase? get database => _database;
  DriftTemplateStore? get templateStore => _templateStore;
  DriftCalculatorStore? get calculatorStore => _calculatorStore;
  @override
  DriftNoteRepository? get noteRepository => _noteRepository;
  @override
  DriftNoteDraftStore? get noteDraftStore => _noteDraftStore;
  DriftNoteFragmentRepository? get noteFragmentRepository =>
      _noteFragmentRepository;
  @override
  DriftPatientRepository? get patientRepository => _patientRepository;

  @override
  DriftEncounterRepository? get encounterRepository => _encounterRepository;
  @override
  TemplateRegistry? get templateRegistry => _templateRegistry;
  @override
  CalculatorRegistry? get calculatorRegistry => _calculatorRegistry;

  @override
  Future<TemplateVersion?> getTemplateVersion(
    String templateId,
    int version,
  ) async =>
      _templateStore?.getTemplateVersion(templateId, version);

  /// Inicializa la DEK en Keystore, abre la BD SQLCipher v4 y carga registros.
  @override
  Future<void> initialize() async {
    if (_status == StorageStatus.ready ||
        _status == StorageStatus.initializing) {
      return;
    }

    _status = StorageStatus.initializing;
    _errorMessage = null;
    _decryptionError = null;
    notifyListeners();

    File? resolvedFile;
    MedNexoDatabase? openedDb;
    try {
      final supportDir = await _directoryProvider();
      resolvedFile = File(p.join(supportDir.path, databaseFileName));
      _databaseFile = resolvedFile;

      final fileExists = await resolvedFile.exists();
      final dekManager = DekManager(secureStore: _secureStore);
      final dekHex = await dekManager.getOrCreateDek(
        databaseFileExists: fileExists,
      );

      openedDb = await MedNexoDatabase.openFile(
        resolvedFile,
        dekHex: dekHex,
        schemaVersion: schemaVersion,
        migrationPlan: migrationPlan,
      );

      final tplStore = DriftTemplateStore(openedDb);
      final calcStore = DriftCalculatorStore(openedDb);
      final noteRepo = DriftNoteRepository(openedDb);
      final draftStore = DriftNoteDraftStore(openedDb);
      final fragmentRepo = DriftNoteFragmentRepository(openedDb);
      final patientRepo = DriftPatientRepository(openedDb);
      final encounterRepo = DriftEncounterRepository(openedDb);

      final tplRegistry = TemplateRegistry(
        officialSource: _officialTemplateSource,
        userStore: tplStore,
      );
      await tplRegistry.loadAll();
      await tplStore.syncSeedTemplates(tplRegistry.seeds);

      final calcRegistry = CalculatorRegistry(
        officialSource: _officialCalculatorSource,
        userStore: calcStore,
      );
      await calcRegistry.loadAll();

      _database = openedDb;
      _templateStore = tplStore;
      _calculatorStore = calcStore;
      _noteRepository = noteRepo;
      _noteDraftStore = draftStore;
      _noteFragmentRepository = fragmentRepo;
      _patientRepository = patientRepo;
      _encounterRepository = encounterRepo;
      _templateRegistry = tplRegistry;
      _calculatorRegistry = calcRegistry;
      _status = StorageStatus.ready;
    } on DatabaseDecryptionException catch (e) {
      await _safeClose(openedDb);
      _decryptionError = e;
      _errorMessage = e.message;
      _status = StorageStatus.decryptionError;
    } on SecureStorageException catch (e) {
      await _safeClose(openedDb);
      final exists = resolvedFile != null && await resolvedFile.exists();
      if (exists) {
        _decryptionError = DatabaseDecryptionException(
          'No se pudo acceder a la clave de cifrado en Android Keystore.',
          reason: DecryptionFailureReason.missingKeyForExistingDatabase,
          cause: e,
        );
        _status = StorageStatus.decryptionError;
      } else {
        _status = StorageStatus.error;
      }
      _errorMessage = e.message;
    } catch (e) {
      await _safeClose(openedDb);
      _errorMessage = 'No se pudo inicializar el almacenamiento local: $e';
      _status = StorageStatus.error;
    } finally {
      notifyListeners();
    }
  }

  /// Ejecuta el borrado total irreversible (*crypto-shredding*, ADR 0005 §2.4.4
  /// y #40):
  /// 1. Cierra la BD local de forma segura y elimina `.db`, `-wal`, `-shm` y
  ///    backups de migración (incluyendo el slot de autoguardado).
  /// 2. Destruye la DEK, claves ZK y licencias locales en Keystore.
  /// 3. Elimina modelos ONNX/Whisper, RAG ligero, índice CIE-10 y documentos
  ///    importados/exportados.
  /// 4. Limpia archivos temporales, buffers PII en memoria y preferencias
  ///    clínicas locales.
  @override
  Future<void> wipeAllLocalData({bool reinitialize = false}) async {
    await wipeAllLocalDataWithReport(reinitialize: reinitialize);
  }

  /// Igual que [wipeAllLocalData], devolviendo un [UserDataWipeReport] con el
  /// detalle por fase para verificación o reintento ante fallo parcial (#40).
  Future<UserDataWipeReport> wipeAllLocalDataWithReport({
    bool reinitialize = false,
    String? userId,
    Future<void> Function()? onPurgeCloudBlobs,
  }) async {
    final wipeService = UserDataWipeService(
      secureStore: _secureStore,
      supportDirectoryProvider: _directoryProvider,
      documentsDirectoryProvider: _documentsDirectoryProvider,
      cacheDirectoryProvider: _cacheDirectoryProvider,
      tempFileCleaner: _tempFileCleaner,
      databaseFileName: databaseFileName,
    );

    final report = await wipeService.wipeAll(
      closeDatabase: close,
      userId: userId,
      onPurgeCloudBlobs: onPurgeCloudBlobs,
    );

    _errorMessage = null;
    _decryptionError = null;
    _status = StorageStatus.uninitialized;
    notifyListeners();

    if (reinitialize) {
      await initialize();
    }
    return report;
  }

  /// Realiza checkpoint WAL y cierra la conexión activa sin borrar datos.
  @override
  Future<void> close() async {
    final db = _database;
    _database = null;
    _templateStore = null;
    _calculatorStore = null;
    _noteRepository = null;
    _noteDraftStore = null;
    _noteFragmentRepository = null;
    _patientRepository = null;
    _encounterRepository = null;
    _templateRegistry = null;
    _calculatorRegistry = null;
    await _safeClose(db);
  }

  Future<void> _safeClose(MedNexoDatabase? db) async {
    if (db == null) return;
    try {
      await db.checkpointWal();
    } catch (_) {
      // Ignora fallo de checkpoint si la conexión ya estaba cerrada o en error.
    }
    try {
      await db.close();
    } catch (_) {}
  }

  @override
  void dispose() {
    close();
    super.dispose();
  }
}
