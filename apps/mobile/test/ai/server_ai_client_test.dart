import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mednexo/ai/server_ai_client.dart';
import 'package:mednexo/billing/plan_entitlements.dart';

void main() {
  final repoRoot = Directory.current.parent.parent;

  group('Contrato OpenAPI v1 de IA de servidor (#234)', () {
    test('server-ai.v1.yaml define OpenAPI 3.1, endpoints, auth PWA/nativo y errores',
        () {
      final specFile =
          File('${repoRoot.path}/packages/contracts/openapi/server-ai.v1.yaml');
      expect(specFile.existsSync(), isTrue);
      final yaml = specFile.readAsStringSync();

      for (final token in [
        'openapi: 3.1.0',
        '/v1/ai/map:',
        '/v1/ai/rag/query:',
        '/v1/ai/quota:',
        '/v1/sync/blobs:',
        'bearerAuth:',
        'cookieAuth:',
        'X-CSRF-Token',
        'X-API-Contract-Version',
        'pii_detected',
        'quota_exceeded',
        'tee_unavailable',
        'kill_switch_active',
        'no-store, private',
      ]) {
        expect(yaml, contains(token), reason: 'Falta "$token" en OpenAPI');
      }
    });
  });

  group('ServerAiClient multiplataforma (#234)', () {
    test('mapFields, queryRag y getQuota envían contrato v1 y Bearer en nativo',
        () async {
      final seenHeaders = <Map<String, String>>[];
      final client = ServerAiClient(
        authMode: ServerAiAuthMode.bearerToken,
        accessTokenProvider: () => 'jwt-native-123',
        httpClient: MockClient((req) async {
          seenHeaders.add(Map<String, String>.from(req.headers));
          if (req.url.path == '/v1/ai/map') {
            return http.Response(
              jsonEncode({
                'request_id': 'req-1',
                'model': 'tee-llama-3',
                'tee_verified': true,
                'suggestions': [
                  {
                    'field_key': 'motivo',
                    'value': 'Cefalea frontal',
                    'confidence': 0.92,
                    'span_start': 0,
                    'span_end': 15,
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/v1/ai/rag/query') {
            return http.Response(
              jsonEncode({
                'request_id': 'req-2',
                'answer': 'Confirmar TA en dos tomas separadas [1].',
                'abstained': false,
                'model': 'tee-rag-1',
                'tee_verified': true,
                'citations': [
                  {
                    'chunk_id': 'sha256:abc',
                    'source_id': 'who-hta-2024',
                    'title': 'WHO Hypertension Guideline',
                    'page': 12,
                    'license': 'CC-BY-4.0',
                  },
                ],
              }),
              200,
            );
          }
          if (req.url.path == '/v1/ai/quota') {
            return http.Response(
              jsonEncode({
                'plan': 'plus',
                'daily_limit': 300,
                'used_today': 14,
                'remaining': 286,
                'reset_at': '2026-12-24T00:00:00Z',
                'server_ai_enabled': true,
                'kill_switch_active': false,
                'tee_available': true,
              }),
              200,
            );
          }
          return http.Response('{}', 404);
        }),
      );
      addTearDown(client.close);

      final mapped = await client.mapFields(
        const ServerAiMapRequest(
          pseudonymizedText: 'Paciente [PACIENTE_1] con cefalea frontal.',
          templateFields: [
            ServerAiTemplateField(
              fieldKey: 'motivo',
              label: 'Motivo de consulta',
              type: 'text',
            ),
          ],
          requestId: 'req-1',
        ),
      );
      expect(mapped.teeVerified, isTrue);
      expect(mapped.suggestions.single.fieldKey, equals('motivo'));

      final rag = await client.queryRag(
        const ServerAiRagRequest(
          pseudonymizedQuestion: '¿Criterios diagnósticos de HTA en adultos?',
          requestId: 'req-2',
        ),
      );
      expect(rag.abstained, isFalse);
      expect(rag.citations.single.sourceId, equals('who-hta-2024'));

      final quota = await client.getQuota();
      expect(quota.plan, MedNexoPlanTier.plus);
      expect(quota.remaining, equals(286));
      expect(quota.canCallServerAi, isTrue);

      for (final h in seenHeaders) {
        expect(h['Authorization'], equals('Bearer jwt-native-123'));
        expect(h['X-API-Contract-Version'], equals('1'));
      }
    });

    test('PWA usa modo cookie HttpOnly + X-CSRF-Token sin header Bearer',
        () async {
      late Map<String, String> capturedHeaders;
      final client = ServerAiClient(
        authMode: ServerAiAuthMode.webCookieWithCsrf,
        csrfTokenProvider: () => 'csrf-pwa-token-99',
        httpClient: MockClient((req) async {
          capturedHeaders = Map<String, String>.from(req.headers);
          return http.Response(
            jsonEncode({
              'request_id': 'req-pwa',
              'suggestions': const <Object>[],
              'model': 'tee-1',
              'tee_verified': true,
            }),
            200,
          );
        }),
      );
      addTearDown(client.close);

      await client.mapFields(
        const ServerAiMapRequest(
          pseudonymizedText: 'Consulta [PACIENTE_1]',
          templateFields: [],
          requestId: 'req-pwa',
        ),
      );

      expect(capturedHeaders['X-CSRF-Token'], equals('csrf-pwa-token-99'));
      expect(capturedHeaders.containsKey('Authorization'), isFalse);
    });

    test('distingue errores de red, cuota (429), PII/validación (400), TEE (503) y servidor',
        () async {
      Future<ServerAiException> captureError(
        Future<http.Response> Function(http.Request) handler,
      ) async {
        final c = ServerAiClient(httpClient: MockClient(handler));
        addTearDown(c.close);
        try {
          await c.getQuota();
          fail('Se esperaba ServerAiException');
        } on ServerAiException catch (e) {
          return e;
        }
      }

      // Red
      final netErr = await captureError(
        (_) async => throw http.ClientException('offline'),
      );
      expect(netErr.kind, ServerAiErrorKind.network);
      expect(netErr.shouldFallbackToLocal, isTrue);

      // Cuota 429 con Retry-After
      final quotaErr = await captureError(
        (_) async => http.Response(
          jsonEncode({'code': 'quota_exceeded', 'message': 'Límite diario'}),
          429,
          headers: {'retry-after': '120'},
        ),
      );
      expect(quotaErr.kind, ServerAiErrorKind.quotaExceeded);
      expect(quotaErr.retryAfter, equals(const Duration(seconds: 120)));
      expect(quotaErr.shouldFallbackToLocal, isTrue);

      // PII detectada (400 fail-closed, sin fallback silencioso)
      final piiErr = await captureError(
        (_) async => http.Response(
          jsonEncode({'code': 'pii_detected', 'message': 'PII detectada'}),
          400,
        ),
      );
      expect(piiErr.kind, ServerAiErrorKind.piiDetected);
      expect(piiErr.shouldFallbackToLocal, isFalse);

      // TEE no disponible (503)
      final teeErr = await captureError(
        (_) async => http.Response(
          jsonEncode({'code': 'tee_unavailable', 'message': 'Sin TEE'}),
          503,
        ),
      );
      expect(teeErr.kind, ServerAiErrorKind.teeUnavailable);
      expect(teeErr.shouldFallbackToLocal, isTrue);

      // Servidor 500
      final srvErr = await captureError(
        (_) async => http.Response(
          jsonEncode({'code': 'server_error', 'message': 'Error interno'}),
          500,
        ),
      );
      expect(srvErr.kind, ServerAiErrorKind.serverError);
      expect(srvErr.shouldFallbackToLocal, isTrue);
    });

    test('executeWithLocalFallback cae automáticamente a local sin red o con 429/503',
        () async {
      final client = ServerAiClient(
        httpClient: MockClient(
          (_) async => http.Response(
            jsonEncode({'code': 'tee_unavailable', 'message': 'Sin TEE'}),
            503,
          ),
        ),
      );
      addTearDown(client.close);

      final outcome = await client.executeWithLocalFallback<String>(
        remoteCall: () async {
          final resp = await client.queryRag(
            const ServerAiRagRequest(
              pseudonymizedQuestion: 'Dosis paracetamol',
              requestId: 'req-fb',
            ),
          );
          return resp.answer;
        },
        localFallback: (_) async => 'Resultado heurístico/DLC local',
      );

      expect(outcome.usedFallback, isTrue);
      expect(outcome.fallbackReason, ServerAiErrorKind.teeUnavailable);
      expect(outcome.value, equals('Resultado heurístico/DLC local'));
    });
  });
}
