package cryptox

import (
	"crypto/hkdf"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"strings"
)

// Dominios HKDF-SHA256 separados para evitar que un mismo secreto maestro
// firme o derive claves de distintos subsistemas (#132 / SEC-11).
const (
	DomainJWTSigning      = "mednexo-jwt-signing-v1"
	DomainAuditIP         = "mednexo-audit-ip-v1"
	DomainHTTPDailyIP     = "mednexo-http-daily-ip-v1"
	DomainResetCode       = "mednexo-reset-code-v1"
	DomainMapping         = "mednexo-mapping-v1"
	DomainContentEnvelope = "mednexo-content-envelope-v1"
)

// DeriveDomainKey deriva una subclave independiente usando HKDF-SHA256 (RFC 5869)
// ligada explícitamente al dominio funcional indicado.
func DeriveDomainKey(masterSecret []byte, domain string, length int) ([]byte, error) {
	if len(masterSecret) == 0 {
		return nil, errors.New("secreto maestro vacío")
	}
	info := strings.TrimSpace(domain)
	if info == "" {
		return nil, errors.New("dominio HKDF vacío")
	}
	if length <= 0 || length > 255*sha256.Size {
		return nil, fmt.Errorf("longitud HKDF inválida: %d", length)
	}
	salt := sha256.Sum256([]byte("mednexo-hkdf-salt|" + info))
	return hkdf.Key(sha256.New, masterSecret, salt[:], info, length)
}

// WrappedContentKeyMetadata describe el sobre cifrado cliente->servidor de la
// Master Key (MK) envuelta por KEK (contraseña) o Recovery Key (#132 / Épica 7).
// El servidor solo almacena estos metadatos opacos y nunca ve MK/KEK en claro.
type WrappedContentKeyMetadata struct {
	KeyVersion   int    `json:"key_version"`
	WrapMethod   string `json:"wrap_method"` // "kek_password" | "recovery_key"
	Algorithm    string `json:"algorithm"`   // "AES-256-GCM"
	WrappedMKHex string `json:"wrapped_mk_hex"`
	IVHex        string `json:"iv_hex"`
}

// Validate verifica invariantes mínimas de un sobre de MK versionado para
// rotación compatible con `key_version` anteriores sin exponer claves en claro.
func (m WrappedContentKeyMetadata) Validate() error {
	if m.KeyVersion < 1 {
		return errors.New("key_version debe ser >= 1")
	}
	switch m.WrapMethod {
	case "kek_password", "recovery_key":
	default:
		return fmt.Errorf("wrap_method no soportado: %q", m.WrapMethod)
	}
	if m.Algorithm != "AES-256-GCM" {
		return fmt.Errorf("algoritmo no soportado: %q", m.Algorithm)
	}
	iv, err := hex.DecodeString(strings.TrimSpace(m.IVHex))
	if err != nil || len(iv) != 12 {
		return errors.New("iv_hex debe ser un nonce AES-GCM de 12 bytes en hex")
	}
	wrapped, err := hex.DecodeString(strings.TrimSpace(m.WrappedMKHex))
	// 32 bytes MK + 16 bytes tag GCM mínimo = 48 bytes
	if err != nil || len(wrapped) < 48 {
		return errors.New("wrapped_mk_hex debe contener MK cifrada + tag GCM (>= 48 bytes)")
	}
	return nil
}

// HMACKeyRing gestiona firma y verificación HMAC-SHA256 con ventana de
// convivencia para rotar secretos sin invalidar hashes activos (#132 / SEC-11).
type HMACKeyRing struct {
	active   []byte
	previous [][]byte
}

func NewHMACKeyRing(active []byte, previous ...[]byte) (*HMACKeyRing, error) {
	if len(active) < 16 {
		return nil, errors.New("clave HMAC activa demasiado corta")
	}
	prevCopy := make([][]byte, 0, len(previous))
	for _, p := range previous {
		if len(p) >= 16 {
			prevCopy = append(prevCopy, append([]byte(nil), p...))
		}
	}
	return &HMACKeyRing{
		active:   append([]byte(nil), active...),
		previous: prevCopy,
	}, nil
}

// NewDomainHMACKeyRing deriva claves HKDF para `domain` a partir del secreto
// activo y los secretos previos dentro de la ventana de rotación.
func NewDomainHMACKeyRing(domain string, activeMaster []byte, previousMasters ...[]byte) (*HMACKeyRing, error) {
	activeKey, err := DeriveDomainKey(activeMaster, domain, 32)
	if err != nil {
		return nil, err
	}
	prevKeys := make([][]byte, 0, len(previousMasters))
	for _, pm := range previousMasters {
		if len(pm) == 0 {
			continue
		}
		pk, err := DeriveDomainKey(pm, domain, 32)
		if err != nil {
			return nil, err
		}
		prevKeys = append(prevKeys, pk)
	}
	return NewHMACKeyRing(activeKey, prevKeys...)
}

// SignHex devuelve el digest HMAC-SHA256 en hexadecimal firmado con la clave activa.
func (r *HMACKeyRing) SignHex(message []byte) string {
	return hmacHex(r.active, message)
}

// VerifyHex comprueba si `candidateHex` coincide con la clave activa o con
// alguna clave previa dentro de la ventana de rotación (tiempo constante).
func (r *HMACKeyRing) VerifyHex(message []byte, candidateHex string) bool {
	cand, err := hex.DecodeString(candidateHex)
	if err != nil || len(cand) != sha256.Size {
		return false
	}
	if hmac.Equal(hmacSum(r.active, message), cand) {
		return true
	}
	for _, prev := range r.previous {
		if hmac.Equal(hmacSum(prev, message), cand) {
			return true
		}
	}
	return false
}

func hmacSum(key, msg []byte) []byte {
	mac := hmac.New(sha256.New, key)
	_, _ = mac.Write(msg)
	return mac.Sum(nil)
}

func hmacHex(key, msg []byte) string {
	return hex.EncodeToString(hmacSum(key, msg))
}

// MappingKeyRing soporta rotación versionada de MAPPING_KEY con convivencia
// de lectura (descifra según sealed[0] y cifra siempre con activeVersion, #132).
type MappingKeyRing struct {
	activeVersion byte
	keys          map[byte][]byte
}

func NewMappingKeyRing(activeVersion byte, activeKey []byte, previous map[byte][]byte) (*MappingKeyRing, error) {
	if activeVersion == 0 {
		return nil, errors.New("activeVersion debe ser > 0")
	}
	if len(activeKey) != 32 {
		return nil, fmt.Errorf("clave MappingKey activa debe tener 32 bytes, tiene %d", len(activeKey))
	}
	keys := make(map[byte][]byte, 1+len(previous))
	keys[activeVersion] = append([]byte(nil), activeKey...)
	for ver, k := range previous {
		if ver == 0 || ver == activeVersion || len(k) != 32 {
			continue
		}
		keys[ver] = append([]byte(nil), k...)
	}
	return &MappingKeyRing{
		activeVersion: activeVersion,
		keys:          keys,
	}, nil
}

func (r *MappingKeyRing) ActiveVersion() byte { return r.activeVersion }

// Seal cifra con la versión activa ligando el AAD a `jobID` y `activeVersion`.
func (r *MappingKeyRing) Seal(jobID string, plaintext []byte) ([]byte, error) {
	return SealVersioned(r.keys[r.activeVersion], r.activeVersion, plaintext, MappingAAD(jobID, r.activeVersion))
}

// Open lee la versión prefijada en `sealed[0]` y descifra con la clave
// correspondiente dentro de la ventana de rotación.
func (r *MappingKeyRing) Open(jobID string, sealed []byte) ([]byte, error) {
	if len(sealed) < 1 {
		return nil, errors.New("ciphertext vacío")
	}
	ver := sealed[0]
	key, ok := r.keys[ver]
	if !ok {
		return nil, fmt.Errorf("versión de MappingKey desconocida o retirada: %d", ver)
	}
	return OpenVersioned(key, ver, sealed, MappingAAD(jobID, ver))
}

// Reencrypt migra un criptograma de una versión previa a la versión activa.
func (r *MappingKeyRing) Reencrypt(jobID string, sealed []byte) ([]byte, error) {
	plain, err := r.Open(jobID, sealed)
	if err != nil {
		return nil, err
	}
	return r.Seal(jobID, plain)
}
