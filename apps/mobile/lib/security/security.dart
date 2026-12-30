/// Cifrado Zero-Knowledge de entidades clínicas (ADR 0018, issue #251).
///
/// Capas:
/// - [ZkKdf]: contraseña + salt → KEK versionada.
/// - [ZkMasterKeyService]: KEK envuelve/desenvuelve la MK de 256 bits.
/// - [ZkKeyStore]: custodia local del envelope (Keystore/Keychain).
/// - [ZkEntityCipher]: HKDF por entidad + AES-256-GCM con AAD y `key_version`.
/// - [ZkClinicalEntityCodec]: adapta Patient, Encounter, Note, NoteFragment,
///   Template y TemplateAnchor.
library;

export 'device_hardening.dart';
export 'tls_pinned_client.dart';
export 'tls_pinning.dart';
export 'zk_aad.dart';
export 'zk_clinical_entities.dart';
export 'zk_entity_cipher.dart';
export 'zk_entity_type.dart';
export 'zk_exceptions.dart';
export 'zk_kdf.dart';
export 'zk_key_store.dart';
export 'zk_master_key.dart';
export 'zk_nonce_tracker.dart';
export 'zk_random.dart';
export 'zk_recovery_and_rotation.dart';
export 'zk_recovery_phrase.dart';
