package store

import (
	"context"
	"time"
)

type OpsGroupedError struct {
	Fingerprint   string    `json:"fingerprint"`
	ErrorCode     string    `json:"error_code"`
	ExceptionType string    `json:"exception_type"`
	ScreenRoute   string    `json:"screen_route"`
	Count         int       `json:"count"`
	LastSeenAt    time.Time `json:"last_seen_at"`
}

type OpsActivitySummary struct {
	WindowHours      int               `json:"window_hours"`
	ActiveUsers      int               `json:"active_users"`
	EventsByPlatform map[string]int    `json:"events_by_platform"`
	GroupedErrors    []OpsGroupedError `json:"grouped_errors"`
}

// OpsDashboardSummary consulta actividad agregada y errores agrupados sin PII (#35).
func (s *Store) OpsDashboardSummary(ctx context.Context, since time.Time) (OpsActivitySummary, error) {
	summary := OpsActivitySummary{
		WindowHours:      int(time.Since(since).Hours()),
		EventsByPlatform: map[string]int{},
		GroupedErrors:    []OpsGroupedError{},
	}

	_ = s.pool.QueryRow(ctx,
		`select count(distinct user_id) from telemetry_events where received_at >= $1 and user_id is not null`,
		since,
	).Scan(&summary.ActiveUsers)

	rows, err := s.pool.Query(ctx,
		`select platform, count(*) from telemetry_events where received_at >= $1 group by platform`,
		since,
	)
	if err != nil {
		return summary, err
	}
	for rows.Next() {
		var p string
		var cnt int
		if err := rows.Scan(&p, &cnt); err == nil {
			summary.EventsByPlatform[p] = cnt
		}
	}
	rows.Close()

	errRows, err := s.pool.Query(ctx,
		`select fingerprint, error_code, exception_type, screen_route, count(*), max(occurred_at)
		 from telemetry_errors
		 where received_at >= $1
		 group by fingerprint, error_code, exception_type, screen_route
		 order by count(*) desc, max(occurred_at) desc
		 limit 25`,
		since,
	)
	if err != nil {
		return summary, err
	}
	defer errRows.Close()
	for errRows.Next() {
		var g OpsGroupedError
		if err := errRows.Scan(&g.Fingerprint, &g.ErrorCode, &g.ExceptionType, &g.ScreenRoute, &g.Count, &g.LastSeenAt); err == nil {
			summary.GroupedErrors = append(summary.GroupedErrors, g)
		}
	}
	return summary, errRows.Err()
}
