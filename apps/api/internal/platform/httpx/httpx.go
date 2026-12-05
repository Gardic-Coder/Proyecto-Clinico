package httpx

import (
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"log/slog"
	"math"
	"net"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/go-chi/chi/v5/middleware"
	"golang.org/x/time/rate"
)

type errorEnvelope struct {
	Error struct {
		Code      string `json:"code"`
		Message   string `json:"message"`
		RequestID string `json:"request_id,omitempty"`
	} `json:"error"`
}

func JSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

// Error responde con un mensaje genérico; el detalle va al log con el request ID.
func Error(w http.ResponseWriter, r *http.Request, status int, code, msg string) {
	var e errorEnvelope
	e.Error.Code = code
	e.Error.Message = msg
	e.Error.RequestID = middleware.GetReqID(r.Context())
	JSON(w, status, e)
}

func Internal(w http.ResponseWriter, r *http.Request, logger *slog.Logger, err error) {
	logger.Error("request failed",
		"request_id", middleware.GetReqID(r.Context()),
		"method", r.Method,
		"path", r.URL.Path,
		"error", err,
	)
	Error(w, r, http.StatusInternalServerError, "internal_error", "error interno")
}

// DecodeJSON decodifica con campos desconocidos prohibidos (límite 1 MiB):
// la API no admite identificadores que no estén en el contrato (puerta 1).
func DecodeJSON(w http.ResponseWriter, r *http.Request, dst any) error {
	return DecodeJSONLimit(w, r, dst, 1<<20)
}

// DecodeJSONLimit decodifica JSON estricto (`DisallowUnknownFields`) aplicando
// un límite explícito en bytes (por ejemplo 64 KiB en telemetría).
func DecodeJSONLimit(w http.ResponseWriter, r *http.Request, dst any, maxBytes int64) error {
	r.Body = http.MaxBytesReader(w, r.Body, maxBytes)
	dec := json.NewDecoder(r.Body)
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	if dec.More() {
		return errors.New("cuerpo JSON con datos extra")
	}
	var trailing any
	if err := dec.Decode(&trailing); !errors.Is(err, io.EOF) {
		return errors.New("cuerpo JSON con datos extra")
	}
	return nil
}

// HashDailyIP calcula un hash HMAC-SHA256 truncado (128 bits) con sal rotativa
// diaria UTC para evitar registrar IPs en claro en logs HTTP (ADR 0007 §2.3.5).
func HashDailyIP(secret []byte, now time.Time, ip string) string {
	ip = strings.TrimSpace(ip)
	if ip == "" {
		return ""
	}
	day := now.UTC().Format("2006-01-02")
	keyMaterial := make([]byte, 0, len(secret)+len("|http-ip|")+len(day))
	keyMaterial = append(keyMaterial, secret...)
	keyMaterial = append(keyMaterial, "|http-ip|"...)
	keyMaterial = append(keyMaterial, day...)
	key := sha256.Sum256(keyMaterial)

	mac := hmac.New(sha256.New, key[:])
	_, _ = mac.Write([]byte(ip))
	return hex.EncodeToString(mac.Sum(nil)[:16])
}

func Log(logger *slog.Logger) func(http.Handler) http.Handler {
	ephemeral := make([]byte, 32)
	_, _ = rand.Read(ephemeral)
	return LogWithIPSecret(logger, ephemeral)
}

// LogWithIPSecret registra metadatos técnicos de cada solicitud HTTP sin bodies,
// headers ni IPs en claro (usa ip_hash con rotación diaria UTC). No confía en
// cabeceras de reenvío: úsalo solo si la API recibe tráfico directo.
func LogWithIPSecret(logger *slog.Logger, secret []byte) func(http.Handler) http.Handler {
	return LogWithIPSecretWithProxies(logger, secret, nil)
}

// LogWithIPSecretWithProxies es como LogWithIPSecret, pero resuelve la IP real
// solo cuando la conexión inmediata viene de una red de TRUSTED_PROXIES.
func LogWithIPSecretWithProxies(logger *slog.Logger, secret []byte, trusted []*net.IPNet) func(http.Handler) http.Handler {
	keyCopy := append([]byte(nil), secret...)
	if len(keyCopy) == 0 {
		keyCopy = make([]byte, 32)
		_, _ = rand.Read(keyCopy)
	}
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			start := time.Now()
			ww := middleware.NewWrapResponseWriter(w, r.ProtoMajor)
			next.ServeHTTP(ww, r)
			logger.Info("http",
				"request_id", middleware.GetReqID(r.Context()),
				"method", r.Method,
				"path", r.URL.Path,
				"status", ww.Status(),
				"bytes", ww.BytesWritten(),
				"duration_ms", time.Since(start).Milliseconds(),
				"ip_hash", HashDailyIP(keyCopy, start, ClientIPWithProxies(r, trusted)),
			)
		})
	}
}

func Recover(logger *slog.Logger) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			defer func() {
				if rec := recover(); rec != nil {
					if rec == http.ErrAbortHandler {
						panic(rec)
					}
					logger.Error("panic", "request_id", middleware.GetReqID(r.Context()), "panic", rec)
					Error(w, r, http.StatusInternalServerError, "internal_error", "error interno")
				}
			}()
			next.ServeHTTP(w, r)
		})
	}
}

func CORS(origins []string) func(http.Handler) http.Handler {
	allowAll := len(origins) == 0 || origins[0] == "*"
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			origin := r.Header.Get("Origin")
			if allowAll && origin != "" {
				w.Header().Set("Access-Control-Allow-Origin", "*")
			} else if origin != "" && contains(origins, origin) {
				w.Header().Set("Access-Control-Allow-Origin", origin)
				w.Header().Set("Vary", "Origin")
			}
			w.Header().Set("Access-Control-Allow-Headers", "Authorization, Content-Type, Idempotency-Key")
			w.Header().Set("Access-Control-Allow-Methods", "GET, POST, DELETE, OPTIONS")
			if r.Method == http.MethodOptions {
				w.WriteHeader(http.StatusNoContent)
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// RateLimit limita por IP sin confiar en cabeceras de reenvío.
func RateLimit(rps float64, burst int) func(http.Handler) http.Handler {
	return RateLimitWithProxies(rps, burst, nil)
}

// RateLimitWithProxies limita por la IP resuelta por ClientIPWithProxies y
// devuelve Retry-After cuando se supera el límite.
func RateLimitWithProxies(rps float64, burst int, trusted []*net.IPNet) func(http.Handler) http.Handler {
	var mu sync.Mutex
	limiters := map[string]*rate.Limiter{}
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			ip := ClientIPWithProxies(r, trusted)
			mu.Lock()
			l, ok := limiters[ip]
			if !ok {
				if len(limiters) > 10000 {
					limiters = map[string]*rate.Limiter{}
				}
				l = rate.NewLimiter(rate.Limit(rps), burst)
				limiters[ip] = l
			}
			mu.Unlock()

			reservation := l.Reserve()
			if !reservation.OK() {
				SetRetryAfter(w, time.Second)
				Error(w, r, http.StatusTooManyRequests, "rate_limited", "demasiadas solicitudes")
				return
			}
			if delay := reservation.Delay(); delay > 0 {
				reservation.Cancel()
				SetRetryAfter(w, delay)
				Error(w, r, http.StatusTooManyRequests, "rate_limited", "demasiadas solicitudes")
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

// SetRetryAfter escribe Retry-After en segundos, con un mínimo de 1.
func SetRetryAfter(w http.ResponseWriter, d time.Duration) {
	seconds := int(math.Ceil(d.Seconds()))
	if seconds < 1 {
		seconds = 1
	}
	w.Header().Set("Retry-After", strconv.Itoa(seconds))
}

type attemptEntry struct {
	failures    int
	windowStart time.Time
	lockedUntil time.Time
}

// AttemptLimiter bloquea temporalmente una clave tras N fallos dentro de una
// ventana. Se usa para limitar por cuenta (login y solicitud de reset), no solo
// por IP. Es en memoria y por proceso; para varias réplicas hace falta Redis.
type AttemptLimiter struct {
	mu      sync.Mutex
	max     int
	window  time.Duration
	lockout time.Duration
	entries map[string]*attemptEntry
	now     func() time.Time
}

func NewAttemptLimiter(max int, window, lockout time.Duration) *AttemptLimiter {
	if max < 1 {
		max = 1
	}
	return &AttemptLimiter{
		max:     max,
		window:  window,
		lockout: lockout,
		entries: map[string]*attemptEntry{},
		now:     time.Now,
	}
}

// Allow indica si la clave puede intentarlo. Si está bloqueada devuelve el
// tiempo restante para reintentar.
func (l *AttemptLimiter) Allow(key string) (time.Duration, bool) {
	if l == nil {
		return 0, true
	}
	l.mu.Lock()
	defer l.mu.Unlock()

	now := l.now()
	entry, ok := l.entries[key]
	if !ok {
		return 0, true
	}
	if !entry.lockedUntil.IsZero() {
		if now.Before(entry.lockedUntil) {
			return entry.lockedUntil.Sub(now), false
		}
		delete(l.entries, key)
		return 0, true
	}
	if now.Sub(entry.windowStart) > l.window {
		delete(l.entries, key)
	}
	return 0, true
}

// Fail registra un fallo y bloquea la clave al alcanzar el máximo.
func (l *AttemptLimiter) Fail(key string) {
	if l == nil {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()

	now := l.now()
	entry, ok := l.entries[key]
	if ok && !entry.lockedUntil.IsZero() {
		if now.Before(entry.lockedUntil) {
			return
		}
		// Lockout expirado: reinicia la ventana antes de contar el fallo.
		entry.lockedUntil = time.Time{}
		entry.failures = 0
		entry.windowStart = now
	}
	if !ok || now.Sub(entry.windowStart) > l.window {
		if len(l.entries) > 10000 {
			l.entries = map[string]*attemptEntry{}
		}
		entry = &attemptEntry{windowStart: now}
		l.entries[key] = entry
	}
	entry.failures++
	if entry.failures >= l.max {
		entry.lockedUntil = now.Add(l.lockout)
	}
}

// Reset limpia el estado de una clave tras un intento correcto.
func (l *AttemptLimiter) Reset(key string) {
	if l == nil {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	delete(l.entries, key)
}

// SecurityHeaders añade cabeceras defensivas estándar a todas las respuestas HTTP.
func SecurityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Referrer-Policy", "no-referrer")
		next.ServeHTTP(w, r)
	})
}

// ClientIP devuelve la IP de la conexión inmediata y nunca confía en cabeceras
// de reenvío. Para despliegues detrás de un proxy usa ClientIPWithProxies.
func ClientIP(r *http.Request) string {
	return ClientIPWithProxies(r, nil)
}

// ClientIPWithProxies acepta CF-Connecting-IP, X-Real-IP o X-Forwarded-For
// solo si la conexión inmediata (RemoteAddr) pertenece a trusted. En caso
// contrario devuelve RemoteAddr, de modo que un cliente no puede falsificar su
// IP ni envenenar el rate limiting o audit_log.ip_hash.
func ClientIPWithProxies(r *http.Request, trusted []*net.IPNet) string {
	peer := remoteIP(r.RemoteAddr)
	if !ipInNetworks(peer, trusted) {
		return peer
	}

	if ip := normalizeIP(r.Header.Get("CF-Connecting-IP")); ip != "" {
		return ip
	}
	if ip := normalizeIP(r.Header.Get("X-Real-IP")); ip != "" {
		return ip
	}
	if ip := clientFromForwardedFor(r.Header.Get("X-Forwarded-For"), trusted); ip != "" {
		return ip
	}
	return peer
}

func remoteIP(remoteAddr string) string {
	host, _, err := net.SplitHostPort(strings.TrimSpace(remoteAddr))
	if err != nil {
		return strings.Trim(strings.TrimSpace(remoteAddr), "[]")
	}
	return host
}

func normalizeIP(raw string) string {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return ""
	}
	if host, _, err := net.SplitHostPort(raw); err == nil {
		raw = host
	}
	raw = strings.Trim(raw, "[]")
	if zone := strings.LastIndex(raw, "%"); zone > 0 {
		raw = raw[:zone]
	}
	ip := net.ParseIP(raw)
	if ip == nil {
		return ""
	}
	return ip.String()
}

func clientFromForwardedFor(header string, trusted []*net.IPNet) string {
	parts := strings.Split(header, ",")
	leftmost := ""
	for i := len(parts) - 1; i >= 0; i-- {
		ip := normalizeIP(parts[i])
		if ip == "" {
			continue
		}
		if leftmost == "" {
			leftmost = ip
		}
		if !ipInNetworks(ip, trusted) {
			return ip
		}
	}
	// Si todos los saltos son proxies de confianza, el cliente es el primero.
	return leftmost
}

func ipInNetworks(raw string, networks []*net.IPNet) bool {
	if len(networks) == 0 {
		return false
	}
	ip := net.ParseIP(raw)
	if ip == nil {
		return false
	}
	for _, network := range networks {
		if network != nil && network.Contains(ip) {
			return true
		}
	}
	return false
}

func DecodeOptional[T any](r *http.Request, dst *T) error {
	if r.Body == nil || r.ContentLength == 0 {
		return nil
	}
	dec := json.NewDecoder(io.LimitReader(r.Body, 1<<20))
	return dec.Decode(dst)
}

func contains(list []string, v string) bool {
	for _, s := range list {
		if s == v {
			return true
		}
	}
	return false
}
