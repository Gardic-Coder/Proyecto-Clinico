/// Matriz tipada de planes, cuotas y disponibilidad por plataforma (#42).
///
/// Fuente única de verdad en la app alineada con:
/// - `docs/product/monetization-light-plus-offline-plus.md`
/// - ADR 0019 (IA de servidor, TEE y cuotas)
/// - ADR 0018 (PWA sin DLC / nube ZK obligatoria)
library;

/// Niveles comerciales definidos para MedNexo.
enum MedNexoPlanTier {
  /// Gratis, 100 % offline en apps nativas (sin IA de servidor).
  light('light', 'Light'),

  /// Cuenta gratuita con cuota diaria limitada de IA de servidor y sync ZK base.
  base('base', 'Base'),

  /// Suscripción mensual/anual con fair use de IA de servidor, RAG pesado y sync ZK ampliada.
  plus('plus', 'Plus'),

  /// Pago único (DLC) con embeddings + RAG ligero 100 % offline. Solo Android/iOS nativo.
  offlinePlus('offline_plus', 'Offline Plus');

  const MedNexoPlanTier(this.wireName, this.displayName);

  final String wireName;
  final String displayName;

  static MedNexoPlanTier? tryParse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final normalized = raw.trim().toLowerCase();
    for (final tier in values) {
      if (tier.wireName == normalized) return tier;
    }
    return null;
  }
}

/// Modelo de cobro asociado al nivel.
enum PlanBillingModel {
  free,
  subscription,
  oneTimePurchase,
}

/// Especificación inmutable de límites y capacidades por nivel de producto.
class PlanEntitlementSpec {
  const PlanEntitlementSpec({
    required this.tier,
    required this.billingModel,
    required this.serverAiDailyLimit,
    required this.includesServerRag,
    required this.includesOfflineDlc,
    required this.cloudSyncQuotaMb,
    required this.cloudSyncMaxBlobs,
    required this.availableOnNative,
    required this.availableOnPwa,
  });

  final MedNexoPlanTier tier;
  final PlanBillingModel billingModel;
  final int serverAiDailyLimit;
  final bool includesServerRag;
  final bool includesOfflineDlc;
  final int cloudSyncQuotaMb;
  final int cloudSyncMaxBlobs;
  final bool availableOnNative;
  final bool availableOnPwa;

  bool get allowsServerAi => serverAiDailyLimit > 0;

  bool isAvailableFor({required bool isWeb}) =>
      isWeb ? availableOnPwa : availableOnNative;
}

/// Catálogo oficial de entitlements y reglas de disponibilidad por plataforma.
abstract final class PlanEntitlementMatrix {
  static const PlanEntitlementSpec light = PlanEntitlementSpec(
    tier: MedNexoPlanTier.light,
    billingModel: PlanBillingModel.free,
    serverAiDailyLimit: 0,
    includesServerRag: false,
    includesOfflineDlc: false,
    cloudSyncQuotaMb: 0,
    cloudSyncMaxBlobs: 0,
    availableOnNative: true,
    availableOnPwa: false,
  );

  static const PlanEntitlementSpec base = PlanEntitlementSpec(
    tier: MedNexoPlanTier.base,
    billingModel: PlanBillingModel.free,
    serverAiDailyLimit: 20,
    includesServerRag: false,
    includesOfflineDlc: false,
    cloudSyncQuotaMb: 25,
    cloudSyncMaxBlobs: 500,
    availableOnNative: true,
    availableOnPwa: true,
  );

  static const PlanEntitlementSpec plus = PlanEntitlementSpec(
    tier: MedNexoPlanTier.plus,
    billingModel: PlanBillingModel.subscription,
    serverAiDailyLimit: 300,
    includesServerRag: true,
    includesOfflineDlc: false,
    cloudSyncQuotaMb: 500,
    cloudSyncMaxBlobs: 10000,
    availableOnNative: true,
    availableOnPwa: true,
  );

  static const PlanEntitlementSpec offlinePlus = PlanEntitlementSpec(
    tier: MedNexoPlanTier.offlinePlus,
    billingModel: PlanBillingModel.oneTimePurchase,
    serverAiDailyLimit: 0,
    includesServerRag: false,
    includesOfflineDlc: true,
    cloudSyncQuotaMb: 25,
    cloudSyncMaxBlobs: 500,
    availableOnNative: true,
    availableOnPwa: false,
  );

  static const List<PlanEntitlementSpec> all = <PlanEntitlementSpec>[
    light,
    base,
    plus,
    offlinePlus,
  ];

  static PlanEntitlementSpec of(MedNexoPlanTier tier) => switch (tier) {
        MedNexoPlanTier.light => light,
        MedNexoPlanTier.base => base,
        MedNexoPlanTier.plus => plus,
        MedNexoPlanTier.offlinePlus => offlinePlus,
      };

  static List<PlanEntitlementSpec> availablePlans({required bool isWeb}) {
    return all
        .where((spec) => spec.isAvailableFor(isWeb: isWeb))
        .toList(growable: false);
  }
}
