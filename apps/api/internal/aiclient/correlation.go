package aiclient

import "context"

type correlationIDKey struct{}

// WithCorrelationID adjunta el identificador de correlación a las llamadas al
// servicio de IA. Se envía como X-Correlation-ID y se recupera en los errores.
func WithCorrelationID(ctx context.Context, correlationID string) context.Context {
	if correlationID == "" {
		return ctx
	}
	return context.WithValue(ctx, correlationIDKey{}, correlationID)
}

// CorrelationIDFromContext devuelve el identificador de correlación o "".
func CorrelationIDFromContext(ctx context.Context) string {
	id, _ := ctx.Value(correlationIDKey{}).(string)
	return id
}
