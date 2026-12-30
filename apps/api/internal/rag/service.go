package rag

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	DefaultEmbeddingDims = 384
	DefaultTopK          = 5
	MaxTopK              = 10
	MaxQueryChars        = 2000
	DefaultCacheTTL      = 5 * time.Minute
	maxCacheEntries      = 1000
)

var (
	ErrEmptyQuery   = errors.New("consulta RAG vacía")
	ErrQueryTooLong = errors.New("consulta RAG supera el límite máximo")
)

// Chunk representa un fragmento indexado de guía clínica con metadatos de cita (#228).
type Chunk struct {
	ChunkID     string    `json:"chunk_id"`
	SourceID    string    `json:"source_id"`
	SourceTitle string    `json:"source_title"`
	License     string    `json:"license"`
	Specialty   string    `json:"specialty"`
	Pathology   string    `json:"pathology,omitempty"`
	Page        int       `json:"page"`
	Content     string    `json:"content"`
	Embedding   []float32 `json:"-"`
}

// Citation representa un fragmento recuperado verificable con fuente, página y score.
type Citation struct {
	ChunkID     string  `json:"chunk_id"`
	SourceID    string  `json:"source_id"`
	SourceTitle string  `json:"source_title"`
	Specialty   string  `json:"specialty"`
	Pathology   string  `json:"pathology,omitempty"`
	Page        int     `json:"page"`
	Score       float64 `json:"score"`
	Excerpt     string  `json:"excerpt"`
}

type SearchRequest struct {
	Query          string    `json:"query"`
	QueryEmbedding []float32 `json:"-"`
	Specialty      string    `json:"specialty,omitempty"`
	Pathology      string    `json:"pathology,omitempty"`
	TopK           int       `json:"top_k,omitempty"`
	MinScore       float64   `json:"min_score,omitempty"`
}

type SearchResult struct {
	Citations []Citation `json:"citations"`
	LatencyMs int64      `json:"latency_ms"`
	Cached    bool       `json:"cached"`
}

type Repository interface {
	Ingest(ctx context.Context, chunks []Chunk) error
	Search(ctx context.Context, embedding []float32, specialty, pathology string, topK int, minScore float64) ([]Citation, error)
}

// EmbedDeterministic genera un vector L2-normalizado reproducible (hashing de tokens
// y bigramas) útil para pruebas locales y fallback sin dependencias externas.
func EmbedDeterministic(text string, dims int) []float32 {
	if dims <= 0 {
		dims = DefaultEmbeddingDims
	}
	vec := make([]float32, dims)
	tokens := tokenize(text)
	if len(tokens) == 0 {
		return vec
	}
	addTerm := func(term string, weight float64) {
		sum := sha256.Sum256([]byte(term))
		idx := (int(sum[0])<<8 | int(sum[1])) % dims
		sign := 1.0
		if sum[2]&1 == 1 {
			sign = -1.0
		}
		vec[idx] += float32(sign * weight)
	}
	for i, tok := range tokens {
		addTerm(tok, 1.0)
		if i+1 < len(tokens) {
			addTerm(tok+"_"+tokens[i+1], 0.5)
		}
	}
	var norm float64
	for _, v := range vec {
		norm += float64(v) * float64(v)
	}
	if norm > 0 {
		inv := float32(1.0 / math.Sqrt(norm))
		for i := range vec {
			vec[i] *= inv
		}
	}
	return vec
}

func tokenize(s string) []string {
	lower := strings.ToLower(s)
	replacer := strings.NewReplacer(
		"á", "a", "é", "e", "í", "i", "ó", "o", "ú", "u", "ü", "u", "ñ", "n",
	)
	lower = replacer.Replace(lower)
	var out []string
	var cur strings.Builder
	for _, r := range lower {
		if (r >= 'a' && r <= 'z') || (r >= '0' && r <= '9') {
			cur.WriteRune(r)
		} else if cur.Len() > 0 {
			if cur.Len() >= 3 {
				out = append(out, cur.String())
			}
			cur.Reset()
		}
	}
	if cur.Len() >= 3 {
		out = append(out, cur.String())
	}
	return out
}

func cosineSimilarity(a, b []float32) float64 {
	if len(a) == 0 || len(a) != len(b) {
		return 0
	}
	var dot, na, nb float64
	for i := range a {
		fa, fb := float64(a[i]), float64(b[i])
		dot += fa * fb
		na += fa * fa
		nb += fb * fb
	}
	if na == 0 || nb == 0 {
		return 0
	}
	return dot / (math.Sqrt(na) * math.Sqrt(nb))
}

// MemoryRepository implementa búsqueda vectorial top-k con filtros en memoria para tests.
type MemoryRepository struct {
	mu     sync.RWMutex
	chunks map[string]Chunk
}

func NewMemoryRepository() *MemoryRepository {
	return &MemoryRepository{chunks: make(map[string]Chunk)}
}

func (r *MemoryRepository) Ingest(_ context.Context, chunks []Chunk) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	for _, ch := range chunks {
		if strings.TrimSpace(ch.ChunkID) == "" || strings.TrimSpace(ch.Content) == "" {
			return errors.New("chunk_id y content son obligatorios")
		}
		if len(ch.Embedding) == 0 {
			ch.Embedding = EmbedDeterministic(ch.Specialty+" "+ch.Pathology+" "+ch.Content, DefaultEmbeddingDims)
		}
		ch.Specialty = strings.ToLower(strings.TrimSpace(ch.Specialty))
		ch.Pathology = strings.ToLower(strings.TrimSpace(ch.Pathology))
		r.chunks[ch.ChunkID] = ch
	}
	return nil
}

func (r *MemoryRepository) Search(_ context.Context, embedding []float32, specialty, pathology string, topK int, minScore float64) ([]Citation, error) {
	spec := strings.ToLower(strings.TrimSpace(specialty))
	path := strings.ToLower(strings.TrimSpace(pathology))

	r.mu.RLock()
	defer r.mu.RUnlock()

	results := make([]Citation, 0, topK)
	for _, ch := range r.chunks {
		if spec != "" && ch.Specialty != spec {
			continue
		}
		if path != "" && ch.Pathology != path {
			continue
		}
		score := cosineSimilarity(embedding, ch.Embedding)
		if score < minScore {
			continue
		}
		results = append(results, Citation{
			ChunkID:     ch.ChunkID,
			SourceID:    ch.SourceID,
			SourceTitle: ch.SourceTitle,
			Specialty:   ch.Specialty,
			Pathology:   ch.Pathology,
			Page:        ch.Page,
			Score:       score,
			Excerpt:     truncateExcerpt(ch.Content, 360),
		})
	}
	sort.Slice(results, func(i, j int) bool {
		if results[i].Score == results[j].Score {
			return results[i].ChunkID < results[j].ChunkID
		}
		return results[i].Score > results[j].Score
	})
	if len(results) > topK {
		results = results[:topK]
	}
	return results, nil
}

// PostgresRepository ejecuta ingesta y búsqueda coseno sobre pgvector (`rag_chunks`, #228).
type PostgresRepository struct {
	pool *pgxpool.Pool
}

func NewPostgresRepository(pool *pgxpool.Pool) *PostgresRepository {
	return &PostgresRepository{pool: pool}
}

func formatVectorLiteral(v []float32) string {
	var b strings.Builder
	b.WriteByte('[')
	for i, f := range v {
		if i > 0 {
			b.WriteByte(',')
		}
		b.WriteString(strconv.FormatFloat(float64(f), 'f', 6, 32))
	}
	b.WriteByte(']')
	return b.String()
}

func (r *PostgresRepository) Ingest(ctx context.Context, chunks []Chunk) error {
	for _, ch := range chunks {
		if len(ch.Embedding) == 0 {
			ch.Embedding = EmbedDeterministic(ch.Specialty+" "+ch.Pathology+" "+ch.Content, DefaultEmbeddingDims)
		}
		_, err := r.pool.Exec(ctx,
			`insert into rag_chunks(
				chunk_id, source_id, source_title, license, specialty, pathology, page, content, embedding, updated_at
			) values ($1, $2, $3, $4, lower($5), lower($6), $7, $8, $9::vector, now())
			on conflict (chunk_id) do update set
				source_id = excluded.source_id,
				source_title = excluded.source_title,
				license = excluded.license,
				specialty = excluded.specialty,
				pathology = excluded.pathology,
				page = excluded.page,
				content = excluded.content,
				embedding = excluded.embedding,
				updated_at = now()`,
			ch.ChunkID, ch.SourceID, ch.SourceTitle, ch.License,
			ch.Specialty, ch.Pathology, ch.Page, ch.Content, formatVectorLiteral(ch.Embedding),
		)
		if err != nil {
			return err
		}
	}
	return nil
}

func (r *PostgresRepository) Search(ctx context.Context, embedding []float32, specialty, pathology string, topK int, minScore float64) ([]Citation, error) {
	vecLit := formatVectorLiteral(embedding)
	rows, err := r.pool.Query(ctx,
		`select chunk_id, source_id, source_title, specialty, pathology, page, content,
		        1 - (embedding <=> $1::vector) as score
		 from rag_chunks
		 where ($2 = '' or specialty = lower($2))
		   and ($3 = '' or pathology = lower($3))
		   and (1 - (embedding <=> $1::vector)) >= $4
		 order by embedding <=> $1::vector asc
		 limit $5`,
		vecLit, strings.TrimSpace(specialty), strings.TrimSpace(pathology), minScore, topK,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []Citation
	for rows.Next() {
		var c Citation
		var content string
		if err := rows.Scan(&c.ChunkID, &c.SourceID, &c.SourceTitle, &c.Specialty, &c.Pathology, &c.Page, &content, &c.Score); err != nil {
			return nil, err
		}
		c.Excerpt = truncateExcerpt(content, 360)
		out = append(out, c)
	}
	return out, rows.Err()
}

type cacheEntry struct {
	citations []Citation
	expiresAt time.Time
}

// Service añade validación de límites, embeddings y caché efímera TTL (sin persistir consultas).
type Service struct {
	repo     Repository
	cacheTTL time.Duration
	now      func() time.Time

	mu    sync.Mutex
	cache map[string]cacheEntry
}

func NewService(repo Repository, cacheTTL time.Duration) *Service {
	if cacheTTL <= 0 {
		cacheTTL = DefaultCacheTTL
	}
	return &Service{
		repo:     repo,
		cacheTTL: cacheTTL,
		now:      time.Now,
		cache:    make(map[string]cacheEntry),
	}
}

func (s *Service) Ingest(ctx context.Context, chunks []Chunk) error {
	s.mu.Lock()
	s.cache = make(map[string]cacheEntry)
	s.mu.Unlock()
	return s.repo.Ingest(ctx, chunks)
}

func cacheKey(req SearchRequest, topK int) string {
	raw := fmt.Sprintf("%s|%s|%s|%d|%.3f",
		strings.ToLower(strings.TrimSpace(req.Query)),
		strings.ToLower(strings.TrimSpace(req.Specialty)),
		strings.ToLower(strings.TrimSpace(req.Pathology)),
		topK,
		req.MinScore,
	)
	sum := sha256.Sum256([]byte(raw))
	return hex.EncodeToString(sum[:])
}

func (s *Service) Search(ctx context.Context, req SearchRequest) (SearchResult, error) {
	query := strings.TrimSpace(req.Query)
	if query == "" {
		return SearchResult{}, ErrEmptyQuery
	}
	if len(query) > MaxQueryChars {
		return SearchResult{}, ErrQueryTooLong
	}
	topK := req.TopK
	if topK <= 0 {
		topK = DefaultTopK
	}
	if topK > MaxTopK {
		topK = MaxTopK
	}

	start := s.now()
	key := cacheKey(req, topK)
	s.mu.Lock()
	if entry, ok := s.cache[key]; ok && s.now().Before(entry.expiresAt) {
		copied := append([]Citation(nil), entry.citations...)
		s.mu.Unlock()
		return SearchResult{
			Citations: copied,
			LatencyMs: s.now().Sub(start).Milliseconds(),
			Cached:    true,
		}, nil
	}
	s.mu.Unlock()

	vec := req.QueryEmbedding
	if len(vec) == 0 {
		vec = EmbedDeterministic(req.Specialty+" "+req.Pathology+" "+query, DefaultEmbeddingDims)
	}
	citations, err := s.repo.Search(ctx, vec, req.Specialty, req.Pathology, topK, req.MinScore)
	if err != nil {
		return SearchResult{}, err
	}

	s.mu.Lock()
	if len(s.cache) >= maxCacheEntries {
		s.cache = make(map[string]cacheEntry)
	}
	s.cache[key] = cacheEntry{
		citations: append([]Citation(nil), citations...),
		expiresAt: s.now().Add(s.cacheTTL),
	}
	s.mu.Unlock()

	return SearchResult{
		Citations: citations,
		LatencyMs: s.now().Sub(start).Milliseconds(),
		Cached:    false,
	}, nil
}

func truncateExcerpt(s string, maxChars int) string {
	trimmed := strings.TrimSpace(s)
	if len(trimmed) <= maxChars {
		return trimmed
	}
	return strings.TrimSpace(trimmed[:maxChars]) + "..."
}
