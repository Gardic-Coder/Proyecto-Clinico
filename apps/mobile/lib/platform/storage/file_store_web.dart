import 'file_store.dart';

/// Stub web de [FileStore] sin `dart:io` ni `path_provider` (#266).
///
/// Usa almacenamiento efímero en memoria hasta que #250 conecte IndexedDB/OPFS
/// cifrado respaldado por la nube Zero-Knowledge.
class WebFileStore extends InMemoryFileStore {
  WebFileStore()
      : super(
          fallbackReason:
              'Storage web pendiente de #250 (IndexedDB/OPFS cifrado + nube ZK).',
        );
}
