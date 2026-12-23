/// Contratos neutrales de plataforma para la UI compartida.
///
/// Todo lo exportado aquí debe poder compilarse en web e importarse sin
/// arrastrar Drift, `dart:io`, plugins nativos ni `sqlite3`.
library;

export 'ai/ai_backend_factory.dart';
export 'ai/ai_backends.dart';
export 'ai/capability_registry.dart';
export 'media/media_factory.dart';
export 'media/platform_media.dart';
export 'platform_backend.dart';
export 'platform_backend_factory.dart';
export 'platform_capabilities.dart';
export 'platform_info.dart';
export 'secure/secure_store.dart';
export 'secure/secure_store_factory.dart';
export 'storage/clinical_storage.dart';
export 'storage/database_factory.dart';
export 'storage/file_store.dart';
export 'storage/storage_factory.dart';
export 'storage/web_encrypted_cache.dart';
