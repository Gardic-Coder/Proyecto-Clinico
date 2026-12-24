/// Compra única, restore y licencia Ed25519 validable offline para Offline Plus (#244).
///
/// Coherencia con #42 y ADR 0018:
/// - Disponible únicamente en Android/iOS nativo (Google Play / App Store).
/// - En PWA (`isWeb == true`), Offline Plus no se vende ni se activa.
/// - El recibo y la licencia firmada nunca almacenan PII (usa hashes opacos).
library;

import 'dart:convert';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import '../platform/secure/secure_store.dart';
import 'plan_entitlements.dart';

const String kOfflinePlusProductId = 'mednexo.offline_plus.v1';
const String _kLicenseStorageKey = 'mednexo.offline_plus.signed_license';

enum OfflinePlusPurchaseState {
  unavailableOnWeb,
  locked,
  purchasing,
  restoring,
  unlocked,
  revoked,
  error,
}

/// Metadatos de licencia offline estrictamente sin PII.
class OfflinePlusLicensePayload {
  const OfflinePlusLicensePayload({
    required this.licenseId,
    required this.productId,
    required this.accountHash,
    required this.deviceHash,
    required this.issuedAtUtc,
    this.revoked = false,
  });

  final String licenseId;
  final String productId;
  final String accountHash;
  final String deviceHash;
  final DateTime issuedAtUtc;
  final bool revoked;

  String canonicalBytesString() => jsonEncode({
        'account_hash': accountHash,
        'device_hash': deviceHash,
        'issued_at': issuedAtUtc.toUtc().toIso8601String(),
        'license_id': licenseId,
        'product_id': productId,
        'revoked': revoked,
      });

  Map<String, dynamic> toJson() => {
        'license_id': licenseId,
        'product_id': productId,
        'account_hash': accountHash,
        'device_hash': deviceHash,
        'issued_at': issuedAtUtc.toUtc().toIso8601String(),
        'revoked': revoked,
      };

  factory OfflinePlusLicensePayload.fromJson(Map<String, dynamic> json) {
    return OfflinePlusLicensePayload(
      licenseId: json['license_id'] as String? ?? '',
      productId: json['product_id'] as String? ?? '',
      accountHash: json['account_hash'] as String? ?? '',
      deviceHash: json['device_hash'] as String? ?? '',
      issuedAtUtc: DateTime.parse(json['issued_at'] as String).toUtc(),
      revoked: json['revoked'] as bool? ?? false,
    );
  }
}

/// Sobre firmado con Ed25519 verificable sin conexión a internet (#244).
class SignedOfflineLicense {
  const SignedOfflineLicense({
    required this.payload,
    required this.signatureBase64,
  });

  final OfflinePlusLicensePayload payload;
  final String signatureBase64;

  Map<String, dynamic> toJson() => {
        'payload': payload.toJson(),
        'signature': signatureBase64,
      };

  factory SignedOfflineLicense.fromJson(Map<String, dynamic> json) {
    return SignedOfflineLicense(
      payload: OfflinePlusLicensePayload.fromJson(
        json['payload'] as Map<String, dynamic>,
      ),
      signatureBase64: json['signature'] as String? ?? '',
    );
  }

  static Future<String> hashOpaque(String domain, String rawValue) async {
    final digest = await Sha256().hash(utf8.encode('$domain|${rawValue.trim()}'));
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  static Future<SignedOfflineLicense> sign({
    required OfflinePlusLicensePayload payload,
    required SimpleKeyPair signingKeyPair,
  }) async {
    final algorithm = Ed25519();
    final sig = await algorithm.sign(
      utf8.encode(payload.canonicalBytesString()),
      keyPair: signingKeyPair,
    );
    return SignedOfflineLicense(
      payload: payload,
      signatureBase64: base64Encode(sig.bytes),
    );
  }

  Future<bool> verifyOffline({
    required SimplePublicKey publicKey,
    required String expectedAccountId,
    required String expectedDeviceId,
  }) async {
    if (payload.productId != kOfflinePlusProductId || payload.revoked) {
      return false;
    }
    final expectedAccHash = await hashOpaque('mednexo-acc', expectedAccountId);
    final expectedDevHash = await hashOpaque('mednexo-dev', expectedDeviceId);
    if (payload.accountHash != expectedAccHash ||
        payload.deviceHash != expectedDevHash) {
      return false;
    }
    try {
      final sigBytes = base64Decode(signatureBase64);
      final algorithm = Ed25519();
      return algorithm.verify(
        utf8.encode(payload.canonicalBytesString()),
        signature: Signature(sigBytes, publicKey: publicKey),
      );
    } catch (_) {
      return false;
    }
  }
}

/// Adaptador desacoplado de la tienda nativa (Google Play / App Store) y verificación.
abstract interface class OfflinePlusStoreBackend {
  Future<SignedOfflineLicense> purchase({
    required String accountId,
    required String deviceId,
  });

  Future<SignedOfflineLicense?> restore({
    required String accountId,
    required String deviceId,
  });

  /// Consulta estado de reembolso/revocación cuando hay red.
  Future<bool> isLicenseRevoked({required String licenseId});
}

class OfflinePlusPurchaseController extends ChangeNotifier {
  OfflinePlusPurchaseController({
    required this.backend,
    required this.secureStore,
    required this.publicKey,
    this.isWeb = kIsWeb,
  }) : _state = (isWeb ||
                !PlanEntitlementMatrix.offlinePlus.isAvailableFor(isWeb: isWeb))
            ? OfflinePlusPurchaseState.unavailableOnWeb
            : OfflinePlusPurchaseState.locked;

  final OfflinePlusStoreBackend backend;
  final SecretKeyValueStore secureStore;
  final SimplePublicKey publicKey;
  final bool isWeb;

  OfflinePlusPurchaseState _state;
  SignedOfflineLicense? _license;
  String? _errorMessage;

  OfflinePlusPurchaseState get state => _state;
  SignedOfflineLicense? get license => _license;
  String? get errorMessage => _errorMessage;
  bool get isAvailable =>
      !isWeb && PlanEntitlementMatrix.offlinePlus.isAvailableFor(isWeb: isWeb);
  bool get isDlcUnlocked => _state == OfflinePlusPurchaseState.unlocked;

  /// Valida la licencia persistida 100 % offline usando únicamente Ed25519 local.
  Future<bool> loadAndVerifyOffline({
    required String accountId,
    required String deviceId,
  }) async {
    if (!isAvailable) {
      _state = OfflinePlusPurchaseState.unavailableOnWeb;
      notifyListeners();
      return false;
    }
    final raw = await secureStore.read(_kLicenseStorageKey);
    if (raw == null || raw.trim().isEmpty) {
      _license = null;
      _state = OfflinePlusPurchaseState.locked;
      notifyListeners();
      return false;
    }
    try {
      final parsed = SignedOfflineLicense.fromJson(
        jsonDecode(raw) as Map<String, dynamic>,
      );
      final valid = await parsed.verifyOffline(
        publicKey: publicKey,
        expectedAccountId: accountId,
        expectedDeviceId: deviceId,
      );
      if (!valid) {
        _license = null;
        _state = parsed.payload.revoked
            ? OfflinePlusPurchaseState.revoked
            : OfflinePlusPurchaseState.locked;
        notifyListeners();
        return false;
      }
      _license = parsed;
      _state = OfflinePlusPurchaseState.unlocked;
      notifyListeners();
      return true;
    } catch (_) {
      _license = null;
      _state = OfflinePlusPurchaseState.locked;
      notifyListeners();
      return false;
    }
  }

  Future<bool> purchase({
    required String accountId,
    required String deviceId,
  }) async {
    if (!isAvailable) {
      throw UnsupportedError(
        'Offline Plus solo está disponible en Android/iOS nativo; en PWA usa Plus.',
      );
    }
    _errorMessage = null;
    _state = OfflinePlusPurchaseState.purchasing;
    notifyListeners();
    try {
      final signed = await backend.purchase(
        accountId: accountId,
        deviceId: deviceId,
      );
      return await _activateSignedLicense(
        signed,
        accountId: accountId,
        deviceId: deviceId,
      );
    } catch (e) {
      _errorMessage = 'No se pudo completar la compra.';
      _state = OfflinePlusPurchaseState.error;
      notifyListeners();
      return false;
    }
  }

  Future<bool> restore({
    required String accountId,
    required String deviceId,
  }) async {
    if (!isAvailable) {
      throw UnsupportedError(
        'Offline Plus solo está disponible en Android/iOS nativo; en PWA usa Plus.',
      );
    }
    _errorMessage = null;
    _state = OfflinePlusPurchaseState.restoring;
    notifyListeners();
    try {
      final signed = await backend.restore(
        accountId: accountId,
        deviceId: deviceId,
      );
      if (signed == null) {
        _license = null;
        _state = OfflinePlusPurchaseState.locked;
        notifyListeners();
        return false;
      }
      return await _activateSignedLicense(
        signed,
        accountId: accountId,
        deviceId: deviceId,
      );
    } catch (_) {
      _errorMessage = 'No se pudo restaurar la compra.';
      _state = OfflinePlusPurchaseState.error;
      notifyListeners();
      return false;
    }
  }

  /// Verifica revocación/refund en línea y bloquea el DLC de forma segura sin borrar notas.
  Future<void> syncRevocationStatus() async {
    if (!isAvailable || _license == null) return;
    final revoked = await backend.isLicenseRevoked(
      licenseId: _license!.payload.licenseId,
    );
    if (revoked) {
      await secureStore.delete(_kLicenseStorageKey);
      _license = null;
      _state = OfflinePlusPurchaseState.revoked;
      notifyListeners();
    }
  }

  Future<bool> _activateSignedLicense(
    SignedOfflineLicense signed, {
    required String accountId,
    required String deviceId,
  }) async {
    final valid = await signed.verifyOffline(
      publicKey: publicKey,
      expectedAccountId: accountId,
      expectedDeviceId: deviceId,
    );
    if (!valid) {
      _license = null;
      _state = OfflinePlusPurchaseState.locked;
      notifyListeners();
      return false;
    }
    await secureStore.write(_kLicenseStorageKey, jsonEncode(signed.toJson()));
    _license = signed;
    _state = OfflinePlusPurchaseState.unlocked;
    notifyListeners();
    return true;
  }
}
