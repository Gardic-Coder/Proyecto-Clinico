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
	"net"
	"net/http"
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
// headers ni IPs en claro (usa ip_hash con rotación diaria UTC).
func LogWithIPSecret(logger *slog.Logger, secret []byte) func(http.Handler) http.Handler {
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
				"ip_hash", HashDailyIP(keyCopy, start, ClientIP(r)),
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

func RateLimit(rps float64, burst int) func(http.Handler) http.Handler {
	var mu sync.Mutex
	limiters := map[string]*rate.Limiter{}
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			ip := ClientIP(r)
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
			if !l.Allow() {
				Error(w, r, http.StatusTooManyRequests, "rate_limited", "demasiadas solicitudes")
				return
			}
			next.ServeHTTP(w, r)
		})
	}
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

func ClientIP(r *http.Request) string {
	// Detrás de Cloudflare Tunnel, CF-Connecting-IP transporta la IP real del cliente.
	if ip := strings.TrimSpace(r.Header.Get("CF-Connecting-IP")); ip != "" {
		return ip
	}
	if ip := strings.TrimSpace(r.Header.Get("X-Real-IP")); ip != "" {
		return ip
	}
	if ip := r.Header.Get("X-Forwarded-For"); ip != "" {
		return strings.TrimSpace(strings.Split(ip, ",")[0])
	}
	host, _, err := net.SplitHostPort(r.RemoteAddr)
	if err != nil {
		return r.RemoteAddr
	}
	return host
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
