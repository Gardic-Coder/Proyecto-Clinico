import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart' hide Sha256;
import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/dlc/dlc_manager.dart';
import 'package:mednexo/ai/field_mapping.dart';
import 'package:mednexo/ai/rag/clinical_anchors.dart';
import 'package:mednexo/ai/rag/offline_rag_engine.dart';
import 'package:mednexo/api/api_client.dart';
import 'package:mednexo/templates/models/field_definition.dart';
import 'package:mednexo/templates/models/field_type.dart';
import 'package:mednexo/templates/models/note_fragment.dart';
import 'package:mednexo/templates/models/note_models.dart';
import 'package:mednexo/templates/models/section_definition.dart';
import 'package:mednexo/templates/models/template_models.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

String _spkiPemFromRawEd25519(List<int> rawPubKey) {
  // ASN.1 SPKI prefix de 12 bytes para Ed25519 OID 1.3.101.112.
  final header = <int>[
    0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x03, 0x21, 0x00,
  ];
  final der = Uint8List.fromList([...header, ...rawPubKey]);
  return '-----BEGIN PUBLIC KEY-----\n${base64Encode(der)}\n-----END PUBLIC KEY-----\n';
}

Future<String> _sha256Hex(List<int> bytes) async {
  final h = await Sha256().hash(bytes);
  return h.bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('DlcManager verificación criptográfica y descarga reanudable', () {
    test('verifica firma Ed25519 válida y rechaza manifiesto alterado', () async {
      final ed = Ed25519();
      final keyPair = await ed.newKeyPair();
      final pub = await keyPair.extractPublicKey();
      final pem = _spkiPemFromRawEd25519(pub.bytes);

      final payload = <String, dynamic>{
        'schema': 1,
        'version': '0.1.0',
        'counts': {'cie10_rows': 10, 'chunks_mobile': 5},
      };
      final canonical = DlcManager.canonicalJsonEncode(payload);
      final sig = await ed.sign(utf8.encode(canonical), keyPair: keyPair);

      final signedManifest = jsonEncode({
        ...payload,
        'signature_ed25519': base64Encode(sig.bytes),
      });
      expect(
        await DlcManager.verifyManifestEd25519(
          manifestJson: signedManifest,
          publicKeyPem: pem,
        ),
        isTrue,
      );

      final tamperedManifest = jsonEncode({
        ...payload,
        'version': '0.1.1',
        'signature_ed25519': base64Encode(sig.bytes),
      });
      expect(
        await DlcManager.verifyManifestEd25519(
          manifestJson: tamperedManifest,
          publicKeyPem: pem,
        ),
        isFalse,
      );
    });

    test('verifica la firma Ed25519 real del manifest.json del repositorio', () async {
      const realManifestPath =
          '/home/gardic/Documentos/GitHub/Proyecto/Proyecto-Clinico/infra/models/rag/v0.1.0/05_release/v0.1.0/manifest.json';
      if (!File(realManifestPath).existsSync()) return;

      final raw = await File(realManifestPath).readAsString();
      final valid = await DlcManager.verifyManifestEd25519(
        manifestJson: raw,
        publicKeyPem: DlcManager.defaultPinnedPublicKeyPem,
      );
      expect(valid, isTrue);
    });

    test('descarga con Range, verifica SHA-256 + Ed25519, extrae tar.gz y desinstala', () async {
      final tmpBase = await Directory.systemTemp.createTemp('mednexo_dlc_test_');
      addTearDown(() async {
        if (tmpBase.existsSync()) await tmpBase.delete(recursive: true);
      });

      // Preparar 4 artefactos sintéticos + firma Ed25519 real.
      final ed = Ed25519();
      final kp = await ed.newKeyPair();
      final pub = await kp.extractPublicKey();
      final pem = _spkiPemFromRawEd25519(pub.bytes);

      final fakeDbBytes = utf8.encode('SQLite format 3\x00mock-rag-db-payload');
      final tarArchive = Archive()
        ..addFile(ArchiveFile('rag_ligero.db', fakeDbBytes.length, fakeDbBytes));
      final tarBytes = TarEncoder().encode(tarArchive);
      final tarGzBytes = gzip.encode(tarBytes);

      final fakeModelBytes = List<int>.generate(256, (i) => i % 251);
      final fakeTokBytes = utf8.encode('{"model":{"type":"Unigram","vocab":[]}}');

      final tarGzSha = await _sha256Hex(tarGzBytes);
      final modelSha = await _sha256Hex(fakeModelBytes);
      final tokSha = await _sha256Hex(fakeTokBytes);

      final manifestBody = <String, dynamic>{
        'schema': 1,
        'version': '0.1.0',
        'artifacts': {
          'rag_ligero_tarball': {
            'filename': 'rag_ligero_v0.1.0.tar.gz',
            'sha256': tarGzSha,
            'bytes': tarGzBytes.length,
          },
        },
      };
      final canonical = DlcManager.canonicalJsonEncode(manifestBody);
      final sig = await ed.sign(utf8.encode(canonical), keyPair: kp);
      final manifestBytes = utf8.encode(
        jsonEncode({...manifestBody, 'signature_ed25519': base64Encode(sig.bytes)}),
      );
      final manifestSha = await _sha256Hex(manifestBytes);

      final filesById = <String, List<int>>{
        'rag_manifest': manifestBytes,
        'rag_db_tarball': tarGzBytes,
        'embed_model': fakeModelBytes,
        'embed_tokenizer': fakeTokBytes,
      };

      // Pre-sembrar un archivo .part parcial para verificar reanudación Range.
      final stagingDir = Directory(p.join(tmpBase.path, 'models', 'rag', '0.1.0.staging'));
      await stagingDir.create(recursive: true);
      await File(p.join(stagingDir.path, 'model_qint8_avx512_vnni.onnx.part'))
          .writeAsBytes(fakeModelBytes.sublist(0, 64));

      var sawRangeHeader = false;
      final mockClient = MockClient.streaming((request, bodyStream) async {
        if (request.url.path == '/v1/dlc/catalog') {
          final body = jsonEncode({
            'bundle_id': 'offline-plus-v0.1.0',
            'version': '0.1.0',
            'min_app': '0.2.0',
            'platforms': ['android', 'ios'],
            'available': true,
            'public_key_ed25519_pem': pem,
            'total_bytes': manifestBytes.length +
                tarGzBytes.length +
                fakeModelBytes.length +
                fakeTokBytes.length,
            'artifacts': [
              {
                'id': 'rag_manifest',
                'filename': 'manifest.json',
                'sha256': manifestSha,
                'bytes': manifestBytes.length,
                'download_path': '/v1/dlc/0.1.0/files/rag_manifest',
                'content_type': 'application/json',
              },
              {
                'id': 'rag_db_tarball',
                'filename': 'rag_ligero_v0.1.0.tar.gz',
                'sha256': tarGzSha,
                'bytes': tarGzBytes.length,
                'download_path': '/v1/dlc/0.1.0/files/rag_db_tarball',
                'content_type': 'application/gzip',
              },
              {
                'id': 'embed_model',
                'filename': 'model_qint8_avx512_vnni.onnx',
                'sha256': modelSha,
                'bytes': fakeModelBytes.length,
                'download_path': '/v1/dlc/0.1.0/files/embed_model',
                'content_type': 'application/octet-stream',
              },
              {
                'id': 'embed_tokenizer',
                'filename': 'tokenizer.json',
                'sha256': tokSha,
                'bytes': fakeTokBytes.length,
                'download_path': '/v1/dlc/0.1.0/files/embed_tokenizer',
                'content_type': 'application/json',
              },
            ],
          });
          return http.StreamedResponse(
            Stream.value(utf8.encode(body)),
            200,
            headers: {'content-type': 'application/json'},
          );
        }

        final id = request.url.pathSegments.last;
        final payload = filesById[id];
        if (payload == null) {
          return http.StreamedResponse(const Stream.empty(), 404);
        }

        final range = request.headers['Range'];
        if (range != null && range.startsWith('bytes=')) {
          sawRangeHeader = true;
          final start = int.parse(range.substring(6).split('-').first);
          final slice = payload.sublist(start);
          return http.StreamedResponse(
            Stream.value(slice),
            206,
            contentLength: slice.length,
          );
        }
        return http.StreamedResponse(
          Stream.value(payload),
          200,
          contentLength: payload.length,
        );
      });

      final api = ApiClient(
        httpClient: mockClient,
        baseUrl: 'https://mednexo-api.gardic-coder.dev',
      )..restore(accessToken: 'jwt-test', refreshToken: 'refresh-test');

      final manager = DlcManager(
        api: api,
        baseDirectoryProvider: () async => tmpBase,
        pinnedPublicKeyPem: pem,
      );

      final ok = await manager.downloadAndInstall();
      expect(ok, isTrue, reason: 'error: ${manager.error}');
      expect(sawRangeHeader, isTrue);
      expect(manager.status, DlcStatus.installed);
      expect(manager.isProActive, isTrue);
      expect(manager.installedPaths?.allExist, isTrue);
      expect(
        await File(manager.installedPaths!.ragDbPath).readAsBytes(),
        fakeDbBytes,
      );

      // Re-inicialización en frío restaura estado instalado.
      final manager2 = DlcManager(
        api: api,
        baseDirectoryProvider: () async => tmpBase,
        pinnedPublicKeyPem: pem,
      );
      await manager2.initialize();
      expect(manager2.isInstalled, isTrue);
      expect(manager2.isProActive, isTrue);

      // Desinstalación limpia disco y vuelve a Modo Lite.
      await manager2.uninstall();
      expect(manager2.isInstalled, isFalse);
      expect(manager2.isProActive, isFalse);
      expect(File(manager.installedPaths!.ragDbPath).existsSync(), isFalse);
    });
  });

  group('UserVocabularyStore sin PII', () {
    test('redacta PII antes de guardar ejemplos del médico', () async {
      final store = UserVocabularyStore();
      await store.recordCorrection(
        templateId: 'soap',
        fieldKey: 'motivo_consulta',
        rawFragmentText: 'Paciente Juan Pérez V-12.345.678 refiere disnea progresiva',
      );
      final examples = store.examplesFor('soap', 'motivo_consulta');
      expect(examples.length, 1);
      expect(examples.first, isNot(contains('12.345.678')));
      expect(examples.first.toLowerCase(), contains('disnea'));
    });
  });

  group('OfflineRagEngine integración real (si existen artefactos locales)', () {
    const baseDir = '/home/gardic/Documentos/GitHub/Proyecto/Proyecto-Clinico/infra/models';
    const modelPath = '$baseDir/embeddings/mobile/onnx/model_qint8_avx512_vnni.onnx';
    const tokPath = '$baseDir/embeddings/mobile/onnx/tokenizer.json';
    const ragDbPath = '$baseDir/rag/v0.1.0/05_release/v0.1.0/rag_ligero.db';
    const manifestPath = '$baseDir/rag/v0.1.0/05_release/v0.1.0/manifest.json';
    const ortLibPath =
        '/home/gardic/.pub-cache/hosted/pub.dev/sherpa_onnx_linux-2.0.3/linux/x64/libonnxruntime.so';

    final hasArtifacts = Platform.isLinux &&
        File(modelPath).existsSync() &&
        File(tokPath).existsSync() &&
        File(ragDbPath).existsSync() &&
        File(manifestPath).existsSync() &&
        File(ortLibPath).existsSync();

    test(
      'mapeo semántico, CIE-10, historial relacionado y RAG con citas/abstención',
      () async {
        // Montar un directorio DLC temporal con symlinks a los artefactos reales.
        final tmpBase = await Directory.systemTemp.createTemp('mednexo_rag_live_');
        addTearDown(() async {
          if (tmpBase.existsSync()) await tmpBase.delete(recursive: true);
        });
        final verDir = Directory(p.join(tmpBase.path, 'models', 'rag', '0.1.0'));
        await verDir.create(recursive: true);
        await Link(p.join(verDir.path, 'rag_ligero.db')).create(ragDbPath);
        await Link(p.join(verDir.path, 'model_qint8_avx512_vnni.onnx')).create(modelPath);
        await Link(p.join(verDir.path, 'tokenizer.json')).create(tokPath);
        await Link(p.join(verDir.path, 'manifest.json')).create(manifestPath);

        final api = ApiClient(baseUrl: 'https://mednexo-api.gardic-coder.dev');
        final dlc = DlcManager(
          api: api,
          baseDirectoryProvider: () async => tmpBase,
        );
        await dlc.initialize();
        expect(dlc.isProActive, isTrue);

        final engine = OfflineRagEngine(
          dlcManager: dlc,
          onnxLibraryPath: ortLibPath,
        );
        addTearDown(engine.unload);

        // 1) Mapeo semántico de prosa clínica sin encabezados explícitos.
        final now = DateTime.now().toUtc();
        final template = TemplateVersion(
          id: 'tv-soap-1',
          templateId: 'soap',
          version: 1,
          contractVersion: 1,
          title: 'Nota SOAP',
          sections: const [
            SectionDefinition(key: 's', title: 'Subjetivo', order: 0),
            SectionDefinition(key: 'o', title: 'Objetivo', order: 1),
            SectionDefinition(key: 'a', title: 'Análisis', order: 2),
            SectionDefinition(key: 'p', title: 'Plan', order: 3),
          ],
          fields: const [
            FieldDefinition(
              key: 'motivo_consulta',
              sectionKey: 's',
              label: 'Motivo de consulta',
              type: FieldType.multiline,
              order: 0,
            ),
            FieldDefinition(
              key: 'hallazgos',
              sectionKey: 'o',
              label: 'Examen físico y hallazgos',
              type: FieldType.multiline,
              order: 1,
            ),
            FieldDefinition(
              key: 'impresion_diagnostica',
              sectionKey: 'a',
              label: 'Impresión diagnóstica',
              type: FieldType.multiline,
              order: 2,
            ),
            FieldDefinition(
              key: 'indicaciones',
              sectionKey: 'p',
              label: 'Plan y tratamiento',
              type: FieldType.multiline,
              order: 3,
            ),
          ],
          createdAt: now,
        );

        final fragments = [
          NoteFragment(
            id: 'f1',
            noteId: 'n1',
            text: 'Se indica amoxicilina 500 mg cada 8 horas por 7 días vía oral',
            startOffset: 0,
            endOffset: 62,
            source: NoteFragmentSource.ocr,
            orderIndex: 0,
            createdAt: now,
            updatedAt: now,
          ),
          NoteFragment(
            id: 'f2',
            noteId: 'n1',
            text: 'Ruidos cardíacos rítmicos sin soplos, murmullo vesicular conservado',
            startOffset: 63,
            endOffset: 130,
            source: NoteFragmentSource.ocr,
            orderIndex: 1,
            createdAt: now,
            updatedAt: now,
          ),
        ];

        final mapResult = await engine.activeFieldMapBackend().map(
              FieldMapRequest(fragments: fragments, template: template),
            );
        expect(mapResult.backendId, 'semantic-e5-small-v1');
        expect(mapResult.byField['indicaciones']?.fragmentId, 'f1');
        expect(mapResult.byField['hallazgos']?.fragmentId, 'f2');

        // 2) Sugerencias CIE-10 con filtrado de negaciones.
        final cie = await engine.suggestCie10(
          'Niega diabetes. Neumonía adquirida en la comunidad con fiebre y tos productiva.',
        );
        expect(cie, isNotEmpty);
        expect(
          cie.any((s) => s.code.startsWith('J1') || s.description.toLowerCase().contains('neumon')),
          isTrue,
          reason: 'CIE-10 devueltos: ${cie.map((e) => "${e.code}:${e.description}").toList()}',
        );

        // 3) Historial relacionado del mismo paciente.
        final pastNotes = [
          Note(
            id: 'p1',
            patientId: 'pat-1',
            templateId: 'soap',
            templateVersion: 1,
            contractVersion: 1,
            title: 'Control respiratorio',
            status: NoteStatus.finalized,
            values: const [
              NoteFieldValue(
                fieldKey: 'impresion_diagnostica',
                fieldType: FieldType.multiline,
                value: 'Neumonía basal derecha comunitaria con tos y fiebre',
              ),
            ],
            createdAt: now,
            updatedAt: now,
          ),
          Note(
            id: 'p2',
            patientId: 'pat-1',
            templateId: 'soap',
            templateVersion: 1,
            contractVersion: 1,
            title: 'Traumatología',
            status: NoteStatus.finalized,
            values: const [
              NoteFieldValue(
                fieldKey: 'impresion_diagnostica',
                fieldType: FieldType.multiline,
                value: 'Esguince de tobillo derecho grado I tras caída deportiva',
              ),
            ],
            createdAt: now,
            updatedAt: now,
          ),
          Note(
            id: 'p3',
            patientId: 'pat-1',
            templateId: 'soap',
            templateVersion: 1,
            contractVersion: 1,
            title: 'Dermatología',
            status: NoteStatus.finalized,
            values: const [
              NoteFieldValue(
                fieldKey: 'impresion_diagnostica',
                fieldType: FieldType.multiline,
                value: 'Dermatitis de contacto en antebrazo izquierdo',
              ),
            ],
            createdAt: now,
            updatedAt: now,
          ),
        ];

        final related = await engine.findRelatedPatientNotes(
          queryText: 'Persiste tos productiva y consolidación pulmonar derecha, control de neumonía',
          pastNotes: pastNotes,
        );
        expect(related, isNotEmpty);
        expect(related.first.note.id, 'p1');

        // 4) RAG clínico híbrido: evidencia real vs abstención fuera de dominio.
        final clinicalAnswer = await engine.queryClinicalRag(
          'tratamiento antibiótico empírico de neumonía adquirida en la comunidad',
        );
        expect(clinicalAnswer.abstained, isFalse);
        expect(clinicalAnswer.citations, isNotEmpty);

        final offDomain = await engine.queryClinicalRag(
          'receta de torta de chocolate con mantequilla y azúcar',
        );
        expect(offDomain.abstained, isTrue);
      },
      skip: !hasArtifacts,
    );
  });
}
