import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mednexo/billing/plan_entitlements.dart';

void main() {
  final repoRoot = Directory.current.parent.parent;

  group('Matriz de monetización Light / Base / Plus / Offline Plus (#42)', () {
    test('Light es gratis 100% offline y Offline Plus es pago único solo nativo',
        () {
      expect(PlanEntitlementMatrix.light.billingModel, PlanBillingModel.free);
      expect(PlanEntitlementMatrix.light.allowsServerAi, isFalse);
      expect(PlanEntitlementMatrix.light.includesOfflineDlc, isFalse);

      expect(
        PlanEntitlementMatrix.offlinePlus.billingModel,
        PlanBillingModel.oneTimePurchase,
      );
      expect(PlanEntitlementMatrix.offlinePlus.includesOfflineDlc, isTrue);
      expect(PlanEntitlementMatrix.offlinePlus.availableOnNative, isTrue);
      expect(PlanEntitlementMatrix.offlinePlus.availableOnPwa, isFalse);
    });

    test('Base y Plus ofrecen cuotas de IA de servidor y sync ZK coherentes', () {
      expect(PlanEntitlementMatrix.base.serverAiDailyLimit, equals(20));
      expect(PlanEntitlementMatrix.base.cloudSyncQuotaMb, greaterThan(0));

      expect(
        PlanEntitlementMatrix.plus.billingModel,
        PlanBillingModel.subscription,
      );
      expect(
        PlanEntitlementMatrix.plus.serverAiDailyLimit,
        greaterThan(PlanEntitlementMatrix.base.serverAiDailyLimit),
      );
      expect(PlanEntitlementMatrix.plus.includesServerRag, isTrue);
      expect(
        PlanEntitlementMatrix.plus.cloudSyncQuotaMb,
        greaterThan(PlanEntitlementMatrix.base.cloudSyncQuotaMb),
      );
    });

    test('PWA nunca expone Offline Plus ni Light 100% offline local', () {
      final pwaPlans = PlanEntitlementMatrix.availablePlans(isWeb: true)
          .map((p) => p.tier)
          .toList();
      expect(pwaPlans, containsAll([MedNexoPlanTier.base, MedNexoPlanTier.plus]));
      expect(pwaPlans, isNot(contains(MedNexoPlanTier.offlinePlus)));
      expect(pwaPlans, isNot(contains(MedNexoPlanTier.light)));

      final nativePlans = PlanEntitlementMatrix.availablePlans(isWeb: false)
          .map((p) => p.tier)
          .toList();
      expect(nativePlans, contains(MedNexoPlanTier.offlinePlus));
      expect(nativePlans, contains(MedNexoPlanTier.light));
    });

    test('documento de decisión de monetización existe y cubre todos los criterios',
        () {
      final doc = File(
        '${repoRoot.path}/docs/product/monetization-light-plus-offline-plus.md',
      );
      expect(doc.existsSync(), isTrue);
      final content = doc.readAsStringSync();
      for (final requiredTerm in [
        'Light',
        'Plus',
        'Offline Plus',
        'PWA',
        'pago único',
        'suscripción',
        'entrevistas',
        'Riesgos',
        '#231',
        '#244',
      ]) {
        expect(content, contains(requiredTerm));
      }
    });
  });
}
