package logx

import (
	"log/slog"
	"os"
	"strings"
)

// New devuelve un logger JSON. Nunca se deben registrar cuerpos de request,
// transcripciones ni mapeos de redacción.
func New(service string) *slog.Logger {
	level := slog.LevelInfo
	switch strings.ToLower(os.Getenv("LOG_LEVEL")) {
	case "debug":
		level = slog.LevelDebug
	case "warn":
		level = slog.LevelWarn
	case "error":
		level = slog.LevelError
	}
	h := slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{Level: level})
	return slog.New(h).With("service", service)
}
