/// Barril de almacenamiento con aislamiento web (#266 — Parte 2 de #248).
///
/// En Android/iOS/desktop exporta las implementaciones Drift/SQLCipher; en
/// Flutter Web exporta únicamente los contratos neutrales de plataforma para
/// no arrastrar `dart:io`, `sqlite3` ni `flutter_secure_storage` al grafo web.
library;

export 'storage_native.dart'
    if (dart.library.js_interop) '../platform/storage/clinical_storage.dart';
