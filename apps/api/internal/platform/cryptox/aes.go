package cryptox

import (
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
)

// MappingKeyVersion identifica la versión activa de la clave de cifrado de mappings (#134).
const MappingKeyVersion byte = 1

// MappingAAD construye los datos asociados autenticados (AAD) que ligan el
// criptograma al job_id y a la versión de clave para impedir mover blobs entre jobs.
func MappingAAD(jobID string, keyVersion byte) []byte {
	return []byte(fmt.Sprintf("job:%s|kv:%d", jobID, keyVersion))
}

// Seal cifra con AES-256-GCM. Formato: nonce (12) || ciphertext || tag.
func Seal(key, plaintext []byte) ([]byte, error) {
	if len(key) != 32 {
		return nil, fmt.Errorf("la clave debe tener 32 bytes, tiene %d", len(key))
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := io.ReadFull(rand.Reader, nonce); err != nil {
		return nil, err
	}
	return gcm.Seal(nonce, nonce, plaintext, nil), nil
}

func Open(key, sealed []byte) ([]byte, error) {
	if len(key) != 32 {
		return nil, fmt.Errorf("la clave debe tener 32 bytes, tiene %d", len(key))
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	if len(sealed) < gcm.NonceSize() {
		return nil, errors.New("ciphertext demasiado corto")
	}
	nonce, body := sealed[:gcm.NonceSize()], sealed[gcm.NonceSize():]
	return gcm.Open(nil, nonce, body, nil)
}

// SealVersioned cifra con AES-256-GCM incluyendo versión de clave en el prefijo
// y AAD obligatorio. Formato: keyVersion (1) || nonce (12) || ciphertext || tag.
func SealVersioned(key []byte, keyVersion byte, plaintext, aad []byte) ([]byte, error) {
	if len(key) != 32 {
		return nil, fmt.Errorf("la clave debe tener 32 bytes, tiene %d", len(key))
	}
	if keyVersion == 0 {
		return nil, errors.New("keyVersion debe ser > 0")
	}
	if len(aad) == 0 {
		return nil, errors.New("aad obligatorio")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := io.ReadFull(rand.Reader, nonce); err != nil {
		return nil, err
	}
	prefix := make([]byte, 1+len(nonce))
	prefix[0] = keyVersion
	copy(prefix[1:], nonce)
	return gcm.Seal(prefix, nonce, plaintext, aad), nil
}

// OpenVersioned descifra un blob generado por SealVersioned validando la versión
// de clave y autenticando el AAD.
func OpenVersioned(key []byte, expectedVersion byte, sealed, aad []byte) ([]byte, error) {
	if len(key) != 32 {
		return nil, fmt.Errorf("la clave debe tener 32 bytes, tiene %d", len(key))
	}
	if expectedVersion == 0 {
		return nil, errors.New("expectedVersion debe ser > 0")
	}
	if len(aad) == 0 {
		return nil, errors.New("aad obligatorio")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		return nil, err
	}
	if len(sealed) < 1+gcm.NonceSize() {
		return nil, errors.New("ciphertext demasiado corto")
	}
	if sealed[0] != expectedVersion {
		return nil, fmt.Errorf("versión de clave incompatible: got %d, want %d", sealed[0], expectedVersion)
	}
	nonce := sealed[1 : 1+gcm.NonceSize()]
	body := sealed[1+gcm.NonceSize():]
	return gcm.Open(nil, nonce, body, aad)
}

func NewKey() ([]byte, error) {
	key := make([]byte, 32)
	if _, err := io.ReadFull(rand.Reader, key); err != nil {
		return nil, err
	}
	return key, nil
}
