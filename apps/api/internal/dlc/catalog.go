// Package dlc define el catálogo inmutable y fijado por revisión/SHA-256 de
// los artefactos del paquete Offline Plus (RAG ligero + modelo embeddings móvil).
//
// Las coordenadas coinciden exactamente con `infra/rag/rag.lock.json`,
// `infra/rag/keys/rag_signing_public.pem` y `services/ai/models.lock.json`.
// La app móvil nunca habla con Hugging Face ni conoce `HF_TOKEN` (ADR 0020/0022).
package dlc

import "path/filepath"

const (
	ActiveVersion = "0.1.0"
	BundleID      = "offline-plus-v0.1.0"
	MinAppVersion = "0.2.0"

	// Clave pública Ed25519 de `infra/rag/keys/rag_signing_public.pem`.
	PublicKeyEd25519PEM = "-----BEGIN PUBLIC KEY-----\nMCowBQYDK2VwAyEAg2Yh8uJNn/H/0p2apYldkT/2yY09cfPesPirW6QZ5sI=\n-----END PUBLIC KEY-----\n"
)

// Artifact describe un archivo individual descargable del paquete DLC.
type Artifact struct {
	ID                string `json:"id"`
	Filename          string `json:"filename"`
	SHA256            string `json:"sha256"`
	Bytes             int64  `json:"bytes"`
	UncompressedBytes int64  `json:"uncompressed_bytes,omitempty"`
	DownloadPath      string `json:"download_path"`
	ContentType       string `json:"content_type"`

	// Metadatos internos de resolución (nunca expuestos en JSON al cliente).
	HFRepoType    string `json:"-"` // "dataset" o "model"
	HFRepo        string `json:"-"`
	HFRevision    string `json:"-"`
	HFPath        string `json:"-"`
	RequiresToken bool   `json:"-"`
	LocalRelPath  string `json:"-"` // Relativo a DLC_LOCAL_DIR (p. ej. infra/models)
}

// Bundle describe el catálogo público servido en `GET /v1/dlc/catalog`.
type Bundle struct {
	BundleID            string     `json:"bundle_id"`
	Version             string     `json:"version"`
	MinApp              string     `json:"min_app"`
	Platforms           []string   `json:"platforms"`
	Available           bool       `json:"available"`
	PublicKeyEd25519PEM string     `json:"public_key_ed25519_pem"`
	TotalBytes          int64      `json:"total_bytes"`
	Artifacts           []Artifact `json:"artifacts"`
}

// ActiveArtifacts devuelve la lista canónica de artefactos fijados para v0.1.0.
func ActiveArtifacts() []Artifact {
	return []Artifact{
		{
			ID:            "rag_manifest",
			Filename:      "manifest.json",
			SHA256:        "108918f883a66f901ff6b8521e2d7185d600231ff153a589717b22cc7d35ba39",
			Bytes:         1124,
			DownloadPath:  "/v1/dlc/" + ActiveVersion + "/files/rag_manifest",
			ContentType:   "application/json",
			HFRepoType:    "dataset",
			HFRepo:        "Gardic/mednexo-rag",
			HFRevision:    "b7e4a28cac4c7b7e498720b77882ba5918e3d397",
			HFPath:        "v0.1.0/05_release/v0.1.0/manifest.json",
			RequiresToken: true,
			LocalRelPath:  filepath.Join("rag", "v0.1.0", "05_release", "v0.1.0", "manifest.json"),
		},
		{
			ID:                "rag_db_tarball",
			Filename:          "rag_ligero_v0.1.0.tar.gz",
			SHA256:            "0bf331a0441ca68a92af57af42d4698e0b282774849ddc365dfbaeb305df632e",
			Bytes:             38118054,
			UncompressedBytes: 75423744,
			DownloadPath:      "/v1/dlc/" + ActiveVersion + "/files/rag_db_tarball",
			ContentType:       "application/gzip",
			HFRepoType:        "dataset",
			HFRepo:            "Gardic/mednexo-rag",
			HFRevision:        "b7e4a28cac4c7b7e498720b77882ba5918e3d397",
			HFPath:            "v0.1.0/05_release/v0.1.0/rag_ligero_v0.1.0.tar.gz",
			RequiresToken:     true,
			LocalRelPath:      filepath.Join("rag", "v0.1.0", "05_release", "v0.1.0", "rag_ligero_v0.1.0.tar.gz"),
		},
		{
			ID:            "embed_model",
			Filename:      "model_qint8_avx512_vnni.onnx",
			SHA256:        "dd476dd0c2514e9b9be83aeb3853fac0763e0bdf4a71645407587d77c48a2d88",
			Bytes:         118346824,
			DownloadPath:  "/v1/dlc/" + ActiveVersion + "/files/embed_model",
			ContentType:   "application/octet-stream",
			HFRepoType:    "model",
			HFRepo:        "intfloat/multilingual-e5-small",
			HFRevision:    "614241f622f53c4eeff9890bdc4f31cfecc418b3",
			HFPath:        "onnx/model_qint8_avx512_vnni.onnx",
			RequiresToken: false,
			LocalRelPath:  filepath.Join("embeddings", "mobile", "onnx", "model_qint8_avx512_vnni.onnx"),
		},
		{
			ID:            "embed_tokenizer",
			Filename:      "tokenizer.json",
			SHA256:        "0b44a9d7b51c3c62626640cda0e2c2f70fdacdc25bbbd68038369d14ebdf4c39",
			Bytes:         17082730,
			DownloadPath:  "/v1/dlc/" + ActiveVersion + "/files/embed_tokenizer",
			ContentType:   "application/json",
			HFRepoType:    "model",
			HFRepo:        "intfloat/multilingual-e5-small",
			HFRevision:    "614241f622f53c4eeff9890bdc4f31cfecc418b3",
			HFPath:        "onnx/tokenizer.json",
			RequiresToken: false,
			LocalRelPath:  filepath.Join("embeddings", "mobile", "onnx", "tokenizer.json"),
		},
	}
}

// ActiveBundle construye el descriptor completo del paquete v0.1.0.
func ActiveBundle(available bool) Bundle {
	artifacts := ActiveArtifacts()
	var total int64
	for _, a := range artifacts {
		total += a.Bytes
	}
	return Bundle{
		BundleID:            BundleID,
		Version:             ActiveVersion,
		MinApp:              MinAppVersion,
		Platforms:           []string{"android", "ios"},
		Available:           available,
		PublicKeyEd25519PEM: PublicKeyEd25519PEM,
		TotalBytes:          total,
		Artifacts:           artifacts,
	}
}

// Lookup busca un artefacto por versión e ID dentro de la lista blanca fijada.
func Lookup(version, artifactID string) (Artifact, bool) {
	if version != ActiveVersion {
		return Artifact{}, false
	}
	for _, a := range ActiveArtifacts() {
		if a.ID == artifactID {
			return a, true
		}
	}
	return Artifact{}, false
}

// UpstreamURL construye la URL fijada por commit en Hugging Face.
func (a Artifact) UpstreamURL(baseURL string) string {
	if a.HFRepoType == "dataset" {
		return baseURL + "/datasets/" + a.HFRepo + "/resolve/" + a.HFRevision + "/" + a.HFPath
	}
	return baseURL + "/" + a.HFRepo + "/resolve/" + a.HFRevision + "/" + a.HFPath
}
