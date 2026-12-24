package httpapi

import (
	"bytes"
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"log/slog"
	"net/http"
	"net/http/httptest"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/proyectoclinico/mednexo/apps/api/internal/config"
	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/platform/authn"
	"github.com/proyectoclinico/mednexo/apps/api/internal/store"
)

type fakeSyncStore struct {
	mu      sync.Mutex
	nextSeq int64
	rows    map[string]domain.EncryptedEntity // userID|type|id
}

func newFakeSyncStore() *fakeSyncStore {
	return &fakeSyncStore{rows: make(map[string]domain.EncryptedEntity)}
}

func syncKey(userID, entityType, entityID string) string {
	return userID + "|" + entityType + "|" + entityID
}

func (f *fakeSyncStore) UpsertEncryptedEntity(
	_ context.Context,
	userID string,
	entity domain.EncryptedEntity,
	baseVersion int64,
	maxUserBytes int64,
	maxUserEntities int,
) (domain.EncryptedEntity, *domain.EncryptedEntity, error) {
	f.mu.Lock()
	defer f.mu.Unlock()

	k := syncKey(userID, entity.EntityType, entity.EntityID)
	cur, exists := f.rows[k]
	var curVer int64
	var prevSize int64
	if exists {
		curVer = cur.Version
		prevSize = int64(cur.SizeBytes)
	}
	if curVer != baseVersion {
		if exists {
			cp := cur
			return domain.EncryptedEntity{}, &cp, store.ErrVersionConflict
		}
		return domain.EncryptedEntity{}, nil, store.ErrVersionConflict
	}

	var totalBytes int64
	var totalCount int
	for _, r := range f.rows {
		if r.UserID == userID && r.DeletedAt == nil {
			totalBytes += int64(r.SizeBytes)
			totalCount++
		}
	}
	newTotalBytes := totalBytes - prevSize + int64(entity.SizeBytes)
	newTotalCount := totalCount
	if !exists || cur.DeletedAt != nil {
		newTotalCount++
	}
	if (maxUserBytes > 0 && newTotalBytes > maxUserBytes) || (maxUserEntities > 0 && newTotalCount > maxUserEntities) {
		return domain.EncryptedEntity{}, nil, store.ErrQuotaExceeded
	}

	f.nextSeq++
	saved := domain.EncryptedEntity{
		UserID:     userID,
		EntityType: entity.EntityType,
		EntityID:   entity.EntityID,
		Version:    curVer + 1,
		KeyVersion: entity.KeyVersion,
		Ciphertext: append([]byte(nil), entity.Ciphertext...),
		IV:         append([]byte(nil), entity.IV...),
		AuthTag:    append([]byte(nil), entity.AuthTag...),
		SizeBytes:  entity.SizeBytes,
		UpdatedAt:  time.Now().UTC(),
		DeletedAt:  nil,
		Seq:        f.nextSeq,
	}
	f.rows[k] = saved
	return saved, nil, nil
}

func (f *fakeSyncStore) GetEncryptedEntity(_ context.Context, userID, entityType, entityID string) (domain.EncryptedEntity, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	e, ok := f.rows[syncKey(userID, entityType, entityID)]
	if !ok {
		return domain.EncryptedEntity{}, store.ErrNotFound
	}
	return e, nil
}

func (f *fakeSyncStore) ListEncryptedEntities(_ context.Context, userID string, cursor int64, limit int) ([]domain.EncryptedEntity, int64, bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	var matched []domain.EncryptedEntity
	for _, e := range f.rows {
		if e.UserID == userID && e.Seq > cursor {
			matched = append(matched, e)
		}
	}
	sort.Slice(matched, func(i, j int) bool { return matched[i].Seq < matched[j].Seq })
	hasMore := false
	if len(matched) > limit {
		hasMore = true
		matched = matched[:limit]
	}
	next := cursor
	if len(matched) > 0 {
		next = matched[len(matched)-1].Seq
	}
	return matched, next, hasMore, nil
}

func (f *fakeSyncStore) DeleteEncryptedEntity(_ context.Context, userID, entityType, entityID string, baseVersion int64) (domain.EncryptedEntity, *domain.EncryptedEntity, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	k := syncKey(userID, entityType, entityID)
	cur, ok := f.rows[k]
	if !ok {
		return domain.EncryptedEntity{}, nil, store.ErrNotFound
	}
	if baseVersion >= 0 && cur.Version != baseVersion {
		cp := cur
		return domain.EncryptedEntity{}, &cp, store.ErrVersionConflict
	}
	f.nextSeq++
	now := time.Now().UTC()
	cur.Version++
	cur.Ciphertext = nil
	cur.SizeBytes = 0
	cur.UpdatedAt = now
	cur.DeletedAt = &now
	cur.Seq = f.nextSeq
	f.rows[k] = cur
	return cur, nil, nil
}

func encryptClientBlob(t *testing.T, key []byte, plaintext string) (ctB64, ivB64, tagB64 string) {
	t.Helper()
	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatalf("aes: %v", err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatalf("gcm: %v", err)
	}
	iv := make([]byte, 12)
	_, _ = rand.Read(iv)
	sealed := gcm.Seal(nil, iv, []byte(plaintext), nil)
	ct := sealed[:len(sealed)-16]
	tag := sealed[len(sealed)-16:]
	return base64.StdEncoding.EncodeToString(ct),
		base64.StdEncoding.EncodeToString(iv),
		base64.StdEncoding.EncodeToString(tag)
}

func decryptClientBlob(t *testing.T, key []byte, w syncEntityWire) string {
	t.Helper()
	ct, _ := base64.StdEncoding.DecodeString(w.Ciphertext)
	iv, _ := base64.StdEncoding.DecodeString(w.IV)
	tag, _ := base64.StdEncoding.DecodeString(w.AuthTag)
	block, _ := aes.NewCipher(key)
	gcm, _ := cipher.NewGCM(block)
	combined := append(append([]byte(nil), ct...), tag...)
	plain, err := gcm.Open(nil, iv, combined, nil)
	if err != nil {
		t.Fatalf("decryptClientBlob: %v", err)
	}
	return string(plain)
}

func TestSyncBlobsRoundTripConflictIDORQuotaPaginationAndTombstone(t *testing.T) {
	cfg := config.Config{
		Environment: config.EnvProduction,
		JWTSecret:   []byte("test-sync-blobs-secret-32-bytes-minimum!"),
		AccessTTL:   15 * time.Minute,
		RefreshTTL:  7 * 24 * time.Hour,
	}
	var logBuf bytes.Buffer
	logger := slog.New(slog.NewJSONHandler(&logBuf, nil))
	fakeAuth := newFakeAuthStore()
	fakeSync := newFakeSyncStore()

	userA := domain.User{ID: "00000000-0000-0000-0000-0000000000a1", Email: "dr.a@mednexo.local", CreatedAt: time.Now().UTC()}
	userB := domain.User{ID: "00000000-0000-0000-0000-0000000000b2", Email: "dr.b@mednexo.local", CreatedAt: time.Now().UTC()}
	fakeAuth.seedUser(userA)
	fakeAuth.seedUser(userB)

	srv := New(cfg, logger, nil, nil, nil, nil)
	srv.authStore = fakeAuth
	srv.syncStore = fakeSync
	srv.syncMaxBytes = 4096 // cuota pequeña para probar 413 quota_exceeded
	srv.syncMaxEntities = 20
	srv.syncRateLimit = nil
	h := srv.Router()

	tokA, _ := authn.Issue(cfg.JWTSecret, userA.ID, 15*time.Minute)
	tokB, _ := authn.Issue(cfg.JWTSecret, userB.ID, 15*time.Minute)

	// Clave de contenido 100% cliente (el servidor nunca la ve).
	clientMK := bytes.Repeat([]byte{0x42}, 32)
	syntheticPlaintext := `{"title":"Evolución Sintética","content":"Paciente sintético estable sin PHI real"}`
	ct1, iv1, tag1 := encryptClientBlob(t, clientMK, syntheticPlaintext)

	// 1. Rechaza campos en claro desconocidos (puerta 1 / DisallowUnknownFields).
	badRec := doJSON(h, http.MethodPut, "/v1/sync/entities/note/note-001", tokA, map[string]any{
		"base_version": 0,
		"key_version":  1,
		"ciphertext":   ct1,
		"iv":           iv1,
		"auth_tag":     tag1,
		"title":        "texto prohibido",
	})
	if badRec.Code != http.StatusBadRequest {
		t.Fatalf("campo en claro 'title' debía rechazarse 400, got %d (%s)", badRec.Code, badRec.Body.String())
	}

	// 2. Subida inicial (base_version=0) -> 200 OK, version=1, Cache-Control: no-store.
	put1 := doJSON(h, http.MethodPut, "/v1/sync/entities/note/note-001", tokA, map[string]any{
		"base_version": 0,
		"key_version":  1,
		"ciphertext":   ct1,
		"iv":           iv1,
		"auth_tag":     tag1,
	})
	if put1.Code != http.StatusOK {
		t.Fatalf("PUT inicial esperado 200, got %d (%s)", put1.Code, put1.Body.String())
	}
	if !strings.Contains(put1.Header().Get("Cache-Control"), "no-store") {
		t.Fatalf("faltó Cache-Control: no-store, got %q", put1.Header().Get("Cache-Control"))
	}
	var w1 syncEntityWire
	_ = json.Unmarshal(put1.Body.Bytes(), &w1)
	if w1.Version != 1 || w1.EntityType != "note" || w1.EntityID != "note-001" {
		t.Fatalf("respuesta PUT inesperada: %+v", w1)
	}

	// 3. Descarga por Usuario A y descifrado exclusivo en cliente.
	getA := doJSON(h, http.MethodGet, "/v1/sync/entities/note/note-001", tokA, nil)
	if getA.Code != http.StatusOK {
		t.Fatalf("GET usuario A esperado 200, got %d", getA.Code)
	}
	var gotW syncEntityWire
	_ = json.Unmarshal(getA.Body.Bytes(), &gotW)
	if decrypted := decryptClientBlob(t, clientMK, gotW); decrypted != syntheticPlaintext {
		t.Fatalf("descifrado cliente no coincide: got %q", decrypted)
	}

	// 4. Dos escrituras concurrentes con base_version=1 -> primera gana (v2), segunda recibe 409 Conflict sin perder la primera.
	ct2, iv2, tag2 := encryptClientBlob(t, clientMK, `{"content":"escritura ganadora v2"}`)
	ctRace, ivRace, tagRace := encryptClientBlob(t, clientMK, `{"content":"escritura perdedora"}`)
	putWin := doJSON(h, http.MethodPut, "/v1/sync/entities/note/note-001", tokA, map[string]any{
		"base_version": 1, "key_version": 1, "ciphertext": ct2, "iv": iv2, "auth_tag": tag2,
	})
	if putWin.Code != http.StatusOK {
		t.Fatalf("primera escritura v1->v2 esperada 200, got %d", putWin.Code)
	}
	putConflict := doJSON(h, http.MethodPut, "/v1/sync/entities/note/note-001", tokA, map[string]any{
		"base_version": 1, "key_version": 1, "ciphertext": ctRace, "iv": ivRace, "auth_tag": tagRace,
	})
	if putConflict.Code != http.StatusConflict {
		t.Fatalf("segunda escritura con mismo base_version debía responder 409, got %d (%s)", putConflict.Code, putConflict.Body.String())
	}
	var conflictBody struct {
		Remote syncEntityWire `json:"remote"`
	}
	_ = json.Unmarshal(putConflict.Body.Bytes(), &conflictBody)
	if conflictBody.Remote.Version != 2 || decryptClientBlob(t, clientMK, conflictBody.Remote) != `{"content":"escritura ganadora v2"}` {
		t.Fatalf("conflicto 409 debía conservar y devolver v2 ganadora: %+v", conflictBody.Remote)
	}

	// 5. Aislamiento IDOR: Usuario B no puede leer, listar ni borrar entidades de Usuario A.
	if r := doJSON(h, http.MethodGet, "/v1/sync/entities/note/note-001", tokB, nil); r.Code != http.StatusNotFound {
		t.Fatalf("IDOR GET usuario B debía responder 404, got %d", r.Code)
	}
	if r := doJSON(h, http.MethodDelete, "/v1/sync/entities/note/note-001", tokB, nil); r.Code != http.StatusNotFound {
		t.Fatalf("IDOR DELETE usuario B debía responder 404, got %d", r.Code)
	}
	listB := doJSON(h, http.MethodGet, "/v1/sync/entities?cursor=0&limit=50", tokB, nil)
	if listB.Code != http.StatusOK || !strings.Contains(listB.Body.String(), `"items":[]`) {
		t.Fatalf("listado usuario B debía estar vacío, got %d (%s)", listB.Code, listB.Body.String())
	}

	// 6. Paginación por cursor: subir 2 entidades adicionales y paginar con limit=2.
	for _, id := range []string{"pat-001", "enc-001"} {
		typ := "patient"
		if strings.HasPrefix(id, "enc") {
			typ = "encounter"
		}
		ct, iv, tag := encryptClientBlob(t, clientMK, `{"id":"`+id+`"}`)
		rec := doJSON(h, http.MethodPut, "/v1/sync/entities/"+typ+"/"+id, tokA, map[string]any{
			"base_version": 0, "key_version": 1, "ciphertext": ct, "iv": iv, "auth_tag": tag,
		})
		if rec.Code != http.StatusOK {
			t.Fatalf("PUT %s esperado 200, got %d", id, rec.Code)
		}
	}
	page1 := doJSON(h, http.MethodGet, "/v1/sync/entities?cursor=0&limit=2", tokA, nil)
	var p1 struct {
		Items      []syncEntityWire `json:"items"`
		NextCursor string           `json:"next_cursor"`
		HasMore    bool             `json:"has_more"`
	}
	_ = json.Unmarshal(page1.Body.Bytes(), &p1)
	if len(p1.Items) != 2 || !p1.HasMore {
		t.Fatalf("página 1 esperada 2 items + has_more=true, got %d has_more=%v", len(p1.Items), p1.HasMore)
	}
	page2 := doJSON(h, http.MethodGet, "/v1/sync/entities?cursor="+p1.NextCursor+"&limit=2", tokA, nil)
	var p2 struct {
		Items   []syncEntityWire `json:"items"`
		HasMore bool             `json:"has_more"`
	}
	_ = json.Unmarshal(page2.Body.Bytes(), &p2)
	if len(p2.Items) != 1 || p2.HasMore {
		t.Fatalf("página 2 esperada 1 item + has_more=false, got %d has_more=%v", len(p2.Items), p2.HasMore)
	}

	// 7. Cuota por usuario excedida -> 413 quota_exceeded.
	hugeCT, hugeIV, hugeTag := encryptClientBlob(t, clientMK, strings.Repeat("x", 5000))
	quotaRec := doJSON(h, http.MethodPut, "/v1/sync/entities/fragment/frag-huge", tokA, map[string]any{
		"base_version": 0, "key_version": 1, "ciphertext": hugeCT, "iv": hugeIV, "auth_tag": hugeTag,
	})
	if quotaRec.Code != http.StatusRequestEntityTooLarge || !strings.Contains(quotaRec.Body.String(), "quota_exceeded") {
		t.Fatalf("exceso de cuota debía responder 413 quota_exceeded, got %d (%s)", quotaRec.Code, quotaRec.Body.String())
	}

	// 8. DELETE crea tombstone (deleted_at != nil, size_bytes == 0, version incrementada).
	delReq := httptest.NewRequest(http.MethodDelete, "/v1/sync/entities/note/note-001", nil)
	delReq.Header.Set("Authorization", "Bearer "+tokA)
	delReq.Header.Set("If-Match", `"2"`)
	delRec := httptest.NewRecorder()
	h.ServeHTTP(delRec, delReq)
	if delRec.Code != http.StatusOK {
		t.Fatalf("DELETE tombstone esperado 200, got %d (%s)", delRec.Code, delRec.Body.String())
	}
	var tomb syncEntityWire
	_ = json.Unmarshal(delRec.Body.Bytes(), &tomb)
	if tomb.DeletedAt == nil || tomb.SizeBytes != 0 || tomb.Version != 3 {
		t.Fatalf("tombstone inválido: %+v", tomb)
	}

	// 9. Cero ciphertext ni contenido clínico filtrado en logs o auditoría.
	for _, secret := range []string{ct1, ct2, "Evolución Sintética", "escritura ganadora"} {
		if strings.Contains(logBuf.String(), secret) {
			t.Fatalf("slog filtró ciphertext o texto clínico: %s", logBuf.String())
		}
		for _, ev := range fakeAuth.audits {
			raw, _ := json.Marshal(ev.detail)
			if strings.Contains(string(raw), secret) {
				t.Fatalf("audit_log filtró ciphertext o texto clínico: %s", string(raw))
			}
		}
	}
}
