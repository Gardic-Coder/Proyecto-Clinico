// Package ratelimit implementa contadores de ventana fija para limitar
// intentos de autenticación entre réplicas.
//
// El backend por defecto es Postgres porque el despliegue MVP ya comparte esa
// base entre procesos y no requiere infraestructura adicional. Redis se evalúa
// como mejora futura en el ADR 0013.
package ratelimit

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"strings"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

// Result describe el estado de un bucket tras incrementarlo o consultarlo.
type Result struct {
	// Count es el número de eventos registrados dentro de la ventana activa.
	Count int
	// ExpiresAt indica cuándo se reinicia la ventana.
	ExpiresAt time.Time
}

// Counter es el almacén compartido de contadores. Las claves se hashean con
// HMAC antes de persistirse para no guardar correos, IPs ni tokens en claro.
type Counter interface {
	// Increment suma un evento al bucket y reinicia la ventana si expiró.
	Increment(ctx context.Context, bucket string, window time.Duration) (Result, error)
	// Peek consulta el bucket sin modificarlo. Un bucket inexistente o expirado
	// devuelve Count 0.
	Peek(ctx context.Context, bucket string) (Result, error)
	// Reset elimina el bucket, por ejemplo tras un login correcto.
	Reset(ctx context.Context, bucket string) error
	// Cleanup borra buckets expirados hace más de una hora.
	Cleanup(ctx context.Context) error
}

// Limiter aplica un máximo de eventos por ventana sobre un Counter.
//
// Es fail-open de forma deliberada: si el backend de contadores falla, la
// autenticación sigue funcionando. Postgres ya es una dependencia dura del
// login, así que añadir una segunda caída por el limitador no aporta seguridad.
type Limiter struct {
	counter Counter
	scope   string
	max     int
	window  time.Duration
}

// NewLimiter construye un limitador sobre counter. Un max menor que 1 se eleva
// a 1 para no bloquear todas las peticiones por error de configuración.
func NewLimiter(counter Counter, scope string, max int, window time.Duration) *Limiter {
	if max < 1 {
		max = 1
	}
	if window < time.Second {
		window = time.Second
	}
	return &Limiter{
		counter: counter,
		scope:   strings.TrimSpace(scope),
		max:     max,
		window:  window,
	}
}

// Allow indica si la clave puede continuar. Cuando está bloqueada devuelve el
// tiempo restante para reintentar (siempre >= 1s).
func (l *Limiter) Allow(ctx context.Context, key string) (time.Duration, bool) {
	if l == nil || l.counter == nil {
		return 0, true
	}
	res, err := l.counter.Peek(ctx, l.bucket(key))
	if err != nil {
		return 0, true
	}
	if res.Count < l.max {
		return 0, true
	}
	retry := time.Until(res.ExpiresAt)
	if retry < time.Second {
		retry = time.Second
	}
	return retry, false
}

// Fail registra un evento (normalmente un intento fallido o una solicitud).
func (l *Limiter) Fail(ctx context.Context, key string) {
	if l == nil || l.counter == nil {
		return
	}
	_, _ = l.counter.Increment(ctx, l.bucket(key), l.window)
}

// Reset descarta el estado de una clave tras un intento correcto.
func (l *Limiter) Reset(ctx context.Context, key string) {
	if l == nil || l.counter == nil {
		return
	}
	_ = l.counter.Reset(ctx, l.bucket(key))
}

func (l *Limiter) bucket(key string) string {
	return l.scope + "|" + strings.ToLower(strings.TrimSpace(key))
}

// MemoryCounter es una implementación local pensada para pruebas y para
// servidores sin Postgres (por ejemplo pruebas unitarias de handlers).
type MemoryCounter struct {
	mu     sync.Mutex
	secret []byte
	now    func() time.Time
	rows   map[string]memoryRow
}

type memoryRow struct {
	count     int
	expiresAt time.Time
}

// NewMemoryCounter crea un contador en memoria. Las claves se hashean con
// secret para que el comportamiento sea equivalente al backend Postgres.
func NewMemoryCounter(secret []byte) *MemoryCounter {
	return &MemoryCounter{
		secret: append([]byte(nil), secret...),
		now:    time.Now,
		rows:   map[string]memoryRow{},
	}
}

func (m *MemoryCounter) Increment(_ context.Context, bucket string, window time.Duration) (Result, error) {
	m.mu.Lock()
	defer m.mu.Unlock()

	now := m.now()
	hashed := m.hash(bucket)
	row, ok := m.rows[hashed]
	if !ok || !now.Before(row.expiresAt) {
		row = memoryRow{expiresAt: now.Add(window)}
	}
	row.count++
	m.rows[hashed] = row
	m.pruneLocked(now)
	return Result{Count: row.count, ExpiresAt: row.expiresAt}, nil
}

func (m *MemoryCounter) Peek(_ context.Context, bucket string) (Result, error) {
	m.mu.Lock()
	defer m.mu.Unlock()

	row, ok := m.rows[m.hash(bucket)]
	if !ok || !m.now().Before(row.expiresAt) {
		return Result{}, nil
	}
	return Result{Count: row.count, ExpiresAt: row.expiresAt}, nil
}

func (m *MemoryCounter) Reset(_ context.Context, bucket string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.rows, m.hash(bucket))
	return nil
}

func (m *MemoryCounter) Cleanup(_ context.Context) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.pruneLocked(m.now())
	return nil
}

func (m *MemoryCounter) pruneLocked(now time.Time) {
	if len(m.rows) <= 10000 {
		return
	}
	for key, row := range m.rows {
		if !now.Before(row.expiresAt) {
			delete(m.rows, key)
		}
	}
}

func (m *MemoryCounter) hash(bucket string) string {
	return hashBucket(m.secret, bucket)
}

// PostgresCounter persiste los contadores en la tabla rate_limit_counters, de
// modo que todas las réplicas de la API comparten los mismos límites.
type PostgresCounter struct {
	pool   *pgxpool.Pool
	secret []byte

	mu          sync.Mutex
	lastCleanup time.Time
}

// NewPostgresCounter crea el contador compartido. pool debe apuntar a la base
// donde se aplicaron las migraciones core (tabla rate_limit_counters).
func NewPostgresCounter(pool *pgxpool.Pool, secret []byte) *PostgresCounter {
	return &PostgresCounter{
		pool:   pool,
		secret: append([]byte(nil), secret...),
	}
}

func (c *PostgresCounter) Increment(ctx context.Context, bucket string, window time.Duration) (Result, error) {
	if c.pool == nil {
		return Result{}, errors.New("ratelimit: pool de Postgres nulo")
	}
	seconds := int(window / time.Second)
	if seconds < 1 {
		seconds = 1
	}

	var res Result
	err := c.pool.QueryRow(ctx,
		`insert into rate_limit_counters (bucket, window_start, count, expires_at)
		 values ($1, now(), 1, now() + make_interval(secs => $2))
		 on conflict (bucket) do update set
		   count = case when rate_limit_counters.expires_at <= now() then 1 else rate_limit_counters.count + 1 end,
		   window_start = case when rate_limit_counters.expires_at <= now() then now() else rate_limit_counters.window_start end,
		   expires_at = case when rate_limit_counters.expires_at <= now() then now() + make_interval(secs => $2) else rate_limit_counters.expires_at end
		 returning count, expires_at`,
		c.hash(bucket), seconds,
	).Scan(&res.Count, &res.ExpiresAt)
	if err != nil {
		return Result{}, err
	}
	c.maybeCleanup(ctx)
	return res, nil
}

func (c *PostgresCounter) Peek(ctx context.Context, bucket string) (Result, error) {
	if c.pool == nil {
		return Result{}, errors.New("ratelimit: pool de Postgres nulo")
	}
	var res Result
	err := c.pool.QueryRow(ctx,
		`select count, expires_at from rate_limit_counters
		 where bucket = $1 and expires_at > now()`,
		c.hash(bucket),
	).Scan(&res.Count, &res.ExpiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return Result{}, nil
	}
	return res, err
}

func (c *PostgresCounter) Reset(ctx context.Context, bucket string) error {
	if c.pool == nil {
		return errors.New("ratelimit: pool de Postgres nulo")
	}
	_, err := c.pool.Exec(ctx, `delete from rate_limit_counters where bucket = $1`, c.hash(bucket))
	return err
}

func (c *PostgresCounter) Cleanup(ctx context.Context) error {
	if c.pool == nil {
		return errors.New("ratelimit: pool de Postgres nulo")
	}
	_, err := c.pool.Exec(ctx,
		`delete from rate_limit_counters where expires_at < now() - interval '1 hour'`)
	return err
}

// maybeCleanup ejecuta la limpieza como máximo cada 10 minutos para no añadir
// un DELETE a cada incremento.
func (c *PostgresCounter) maybeCleanup(ctx context.Context) {
	c.mu.Lock()
	due := time.Since(c.lastCleanup) >= 10*time.Minute
	if due {
		c.lastCleanup = time.Now()
	}
	c.mu.Unlock()
	if due {
		_ = c.Cleanup(ctx)
	}
}

func (c *PostgresCounter) hash(bucket string) string {
	return hashBucket(c.secret, bucket)
}

func hashBucket(secret []byte, bucket string) string {
	if bucket == "" {
		return ""
	}
	key := sha256.Sum256(append(append([]byte(nil), secret...), "|rate-limit"...))
	mac := hmac.New(sha256.New, key[:])
	_, _ = mac.Write([]byte(bucket))
	return hex.EncodeToString(mac.Sum(nil))
}
