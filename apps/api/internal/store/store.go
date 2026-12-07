package store

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/proyectoclinico/mednexo/apps/api/internal/domain"
	"github.com/proyectoclinico/mednexo/apps/api/internal/telemetry"
)

var (
	ErrNotFound      = errors.New("no encontrado")
	ErrEmailTaken    = errors.New("email ya registrado")
	ErrAccountExists = errors.New("la cuenta ya existe con otro método de acceso")
	ErrUserDisabled  = errors.New("usuario deshabilitado")
	ErrTokenInvalid  = errors.New("refresh token inválido o expirado")
	ErrTokenReuse    = errors.New("refresh token reutilizado")
	ErrResetLocked   = errors.New("demasiados intentos de recuperación de contraseña")
)

const maxPasswordResetAttempts = 5

type Store struct {
	pool *pgxpool.Pool
}

func New(pool *pgxpool.Pool) *Store { return &Store{pool: pool} }

func (s *Store) Pool() *pgxpool.Pool { return s.pool }

// ---------- usuarios ----------

func (s *Store) CreateUser(ctx context.Context, email, passwordHash string) (domain.User, error) {
	var u domain.User
	err := s.pool.QueryRow(ctx,
		`insert into users(email, password_hash) values (lower($1), $2)
		 returning id::text, email, coalesce(password_hash, ''), created_at, disabled_at`,
		email, passwordHash,
	).Scan(&u.ID, &u.Email, &u.PasswordHash, &u.CreatedAt, &u.DisabledAt)
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			return u, ErrEmailTaken
		}
		return u, err
	}
	u.HasPassword = u.PasswordHash != ""
	return u, nil
}

func (s *Store) UserByEmail(ctx context.Context, email string) (domain.User, error) {
	var u domain.User
	err := s.pool.QueryRow(ctx,
		`select id::text, email, coalesce(password_hash, ''), created_at, disabled_at from users
		 where email = lower($1)`, email,
	).Scan(&u.ID, &u.Email, &u.PasswordHash, &u.CreatedAt, &u.DisabledAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return u, ErrNotFound
	}
	if err != nil {
		return u, err
	}
	u.HasPassword = u.PasswordHash != ""
	return u, nil
}

func (s *Store) UserByID(ctx context.Context, id string) (domain.User, error) {
	var u domain.User
	err := s.pool.QueryRow(ctx,
		`select id::text, email, coalesce(password_hash, ''), created_at, disabled_at from users
		 where id = $1::uuid`, id,
	).Scan(&u.ID, &u.Email, &u.PasswordHash, &u.CreatedAt, &u.DisabledAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return u, ErrNotFound
	}
	if err != nil {
		return u, err
	}
	u.HasPassword = u.PasswordHash != ""
	return u, nil
}

// FindOrCreateOAuthUser busca una identidad (provider, subject) existente o da de
// alta usuario + identidad OAuth en una única transacción sin auto-link sobre
// cuentas ya registradas con contraseña (devuelve ErrAccountExists).
func (s *Store) FindOrCreateOAuthUser(ctx context.Context, provider, subject, email string) (domain.User, bool, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return domain.User{}, false, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var u domain.User
	err = tx.QueryRow(ctx,
		`select u.id::text, u.email, coalesce(u.password_hash, ''), u.created_at, u.disabled_at
		 from auth_identities ai
		 join users u on u.id = ai.user_id
		 where ai.provider = $1 and ai.subject = $2
		 for update of u`,
		provider, subject,
	).Scan(&u.ID, &u.Email, &u.PasswordHash, &u.CreatedAt, &u.DisabledAt)
	if err == nil {
		u.HasPassword = u.PasswordHash != ""
		if u.DisabledAt != nil {
			return u, false, ErrUserDisabled
		}
		if err := tx.Commit(ctx); err != nil {
			return domain.User{}, false, err
		}
		return u, false, nil
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return domain.User{}, false, err
	}

	// Sin auto-link: si el email ya existe en users, rechaza con ErrAccountExists.
	var existingID string
	err = tx.QueryRow(ctx,
		`select id::text from users where email = lower($1) for update`,
		email,
	).Scan(&existingID)
	if err == nil {
		return domain.User{}, false, ErrAccountExists
	}
	if !errors.Is(err, pgx.ErrNoRows) {
		return domain.User{}, false, err
	}

	err = tx.QueryRow(ctx,
		`insert into users(email, password_hash) values (lower($1), null)
		 returning id::text, email, coalesce(password_hash, ''), created_at, disabled_at`,
		email,
	).Scan(&u.ID, &u.Email, &u.PasswordHash, &u.CreatedAt, &u.DisabledAt)
	if err != nil {
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) && pgErr.Code == "23505" {
			return domain.User{}, false, ErrAccountExists
		}
		return domain.User{}, false, err
	}

	if _, err := tx.Exec(ctx,
		`insert into auth_identities(user_id, provider, subject, email)
		 values ($1::uuid, $2, $3, lower($4))`,
		u.ID, provider, subject, email,
	); err != nil {
		return domain.User{}, false, err
	}

	if err := tx.Commit(ctx); err != nil {
		return domain.User{}, false, err
	}
	u.HasPassword = false
	return u, true, nil
}

// ---------- refresh tokens ----------

func (s *Store) CreateRefresh(ctx context.Context, userID, tokenHash string, expires time.Time) error {
	_, err := s.pool.Exec(ctx,
		`insert into refresh_tokens(user_id, token_hash, expires_at) values ($1::uuid, $2, $3)`,
		userID, tokenHash, expires,
	)
	return err
}

// RotateRefresh valida el token anterior, verifica que la cuenta siga activa,
// detecta reuso de tokens ya revocados y rota el token en una transacción.
func (s *Store) RotateRefresh(ctx context.Context, oldHash, newHash string, expires time.Time) (string, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var (
		userID     string
		exp        time.Time
		revoked    *time.Time
		disabledAt *time.Time
	)
	err = tx.QueryRow(ctx,
		`select rt.user_id::text, rt.expires_at, rt.revoked_at, u.disabled_at
		 from refresh_tokens rt
		 join users u on u.id = rt.user_id
		 where rt.token_hash = $1
		 for update of rt`, oldHash,
	).Scan(&userID, &exp, &revoked, &disabledAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrTokenInvalid
	}
	if err != nil {
		return "", err
	}
	if disabledAt != nil {
		return userID, ErrUserDisabled
	}
	if revoked != nil {
		// Reuso detectado: revocamos todas las sesiones activas del usuario.
		if _, err := tx.Exec(ctx,
			`update refresh_tokens set revoked_at = now() where user_id = $1::uuid and revoked_at is null`,
			userID); err != nil {
			return "", err
		}
		if err := tx.Commit(ctx); err != nil {
			return "", err
		}
		return userID, ErrTokenReuse
	}
	if time.Now().After(exp) {
		return "", ErrTokenInvalid
	}

	if _, err := tx.Exec(ctx,
		`update refresh_tokens set revoked_at = now() where token_hash = $1`, oldHash); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx,
		`insert into refresh_tokens(user_id, token_hash, expires_at) values ($1::uuid, $2, $3)`,
		userID, newHash, expires); err != nil {
		return "", err
	}
	return userID, tx.Commit(ctx)
}

func (s *Store) RevokeRefresh(ctx context.Context, hash string) error {
	_, err := s.pool.Exec(ctx,
		`update refresh_tokens set revoked_at = now() where token_hash = $1 and revoked_at is null`, hash)
	return err
}

func (s *Store) RevokeAllForUser(ctx context.Context, userID string) error {
	_, err := s.pool.Exec(ctx,
		`update refresh_tokens set revoked_at = now() where user_id = $1::uuid and revoked_at is null`, userID)
	return err
}

// UpdatePasswordAndRevokeRefresh actualiza el hash de contraseña, revoca todos los
// refresh tokens previos del usuario e inserta un nuevo refresh token en una transacción.
func (s *Store) UpdatePasswordAndRevokeRefresh(ctx context.Context, userID, newPasswordHash, newRefreshHash string, newRefreshExpires time.Time) error {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var disabledAt *time.Time
	err = tx.QueryRow(ctx,
		`select disabled_at from users where id = $1::uuid for update`, userID,
	).Scan(&disabledAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if disabledAt != nil {
		return ErrUserDisabled
	}

	if _, err := tx.Exec(ctx,
		`update users set password_hash = $2 where id = $1::uuid`, userID, newPasswordHash); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx,
		`update refresh_tokens set revoked_at = now() where user_id = $1::uuid and revoked_at is null`, userID); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx,
		`insert into refresh_tokens(user_id, token_hash, expires_at) values ($1::uuid, $2, $3)`,
		userID, newRefreshHash, newRefreshExpires); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// CreatePasswordResetToken invalida tokens de recuperación previos sin usar del
// usuario y persiste el nuevo hash con fecha de expiración.
func (s *Store) CreatePasswordResetToken(ctx context.Context, userID, tokenHash string, expires time.Time) error {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	if _, err := tx.Exec(ctx,
		`update password_reset_tokens set used_at = now() where user_id = $1::uuid and used_at is null`,
		userID); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx,
		`insert into password_reset_tokens(user_id, token_hash, expires_at) values ($1::uuid, $2, $3)`,
		userID, tokenHash, expires); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// ConsumePasswordResetAndUpdatePassword valida el hash del código temporal para
// el email dado, incrementa atómicamente los intentos fallidos y, si el código
// es correcto, marca el token como usado, actualiza password_hash y revoca todos
// los refresh_tokens del usuario en una única transacción.
//
// A los maxPasswordResetAttempts fallos se invalida el token y se devuelve
// ErrResetLocked. El bloqueo por fila (FOR UPDATE) serializa los intentos
// concurrentes, de modo que dos peticiones no pueden saltarse el contador.
func (s *Store) ConsumePasswordResetAndUpdatePassword(ctx context.Context, email, tokenHash, newPasswordHash string) (string, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var (
		tokenID     string
		userID      string
		storedHash  string
		expiresAt   time.Time
		attempts    int
		disabledAt  *time.Time
		hasPassword bool
	)
	err = tx.QueryRow(ctx,
		`select prt.id::text, u.id::text, prt.token_hash, prt.expires_at, prt.attempts,
		        u.disabled_at, (u.password_hash is not null and u.password_hash <> '')
		 from password_reset_tokens prt
		 join users u on u.id = prt.user_id
		 where lower(u.email) = lower($1) and prt.used_at is null
		 order by prt.created_at desc
		 limit 1
		 for update of prt, u`,
		email,
	).Scan(&tokenID, &userID, &storedHash, &expiresAt, &attempts, &disabledAt, &hasPassword)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrTokenInvalid
	}
	if err != nil {
		return "", err
	}
	if disabledAt != nil {
		return userID, ErrUserDisabled
	}
	if !hasPassword {
		return userID, ErrTokenInvalid
	}
	if attempts >= maxPasswordResetAttempts {
		if _, err := tx.Exec(ctx,
			`update password_reset_tokens set used_at = now() where id = $1::uuid`,
			tokenID); err != nil {
			return "", err
		}
		if err := tx.Commit(ctx); err != nil {
			return "", err
		}
		return userID, ErrResetLocked
	}

	validHash := subtle.ConstantTimeCompare([]byte(storedHash), []byte(tokenHash)) == 1
	if !validHash || time.Now().After(expiresAt) {
		var newAttempts int
		if err := tx.QueryRow(ctx,
			`update password_reset_tokens set attempts = attempts + 1
			 where id = $1::uuid returning attempts`,
			tokenID).Scan(&newAttempts); err != nil {
			return "", err
		}
		if newAttempts >= maxPasswordResetAttempts {
			if _, err := tx.Exec(ctx,
				`update password_reset_tokens set used_at = now() where id = $1::uuid`,
				tokenID); err != nil {
				return "", err
			}
			if err := tx.Commit(ctx); err != nil {
				return "", err
			}
			return userID, ErrResetLocked
		}
		if err := tx.Commit(ctx); err != nil {
			return "", err
		}
		return userID, ErrTokenInvalid
	}

	if _, err := tx.Exec(ctx,
		`update password_reset_tokens set used_at = now() where user_id = $1::uuid and used_at is null`,
		userID); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx,
		`update users set password_hash = $1 where id = $2::uuid`,
		newPasswordHash, userID); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx,
		`update refresh_tokens set revoked_at = now() where user_id = $1::uuid and revoked_at is null`,
		userID); err != nil {
		return "", err
	}
	return userID, tx.Commit(ctx)
}

// DeleteUser elimina definitivamente una cuenta y sus registros asociados en cascada
// (refresh_tokens, futuras auth_identities y jobs si existen), anonimiza el actor_id
// previo en audit_log y registra un evento mínimo sin PII de borrado.
func (s *Store) DeleteUser(ctx context.Context, userID, ipHash, authType string, collectJobObjects bool) ([]string, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	var exists int
	err = tx.QueryRow(ctx, `select 1 from users where id = $1::uuid for update`, userID).Scan(&exists)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	if err != nil {
		return nil, err
	}

	var keys []string
	if collectJobObjects {
		rows, err := tx.Query(ctx, `select object_key from jobs where user_id = $1::uuid`, userID)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var k string
			if err := rows.Scan(&k); err != nil {
				rows.Close()
				return nil, err
			}
			if k != "" {
				keys = append(keys, k)
			}
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return nil, err
		}
	}

	if _, err := tx.Exec(ctx,
		`update audit_log set actor_id = null where actor_id = $1::uuid`, userID); err != nil {
		return nil, err
	}
	if _, err := tx.Exec(ctx, `delete from users where id = $1::uuid`, userID); err != nil {
		return nil, err
	}

	detail, _ := json.Marshal(map[string]any{"auth_type": authType})
	if _, err := tx.Exec(ctx,
		`insert into audit_log(actor_id, action, resource, ip_hash, detail)
		 values (null, 'user.account_deleted', 'user', nullif($1,''), $2::jsonb)`,
		ipHash, string(detail)); err != nil {
		return nil, err
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return keys, nil
}

// ---------- jobs ----------

const jobColumns = `id::text, user_id::text, kind, status, ext, content_type,
	size_bytes, object_key, options, result, coalesce(error, ''), coalesce(model_name, ''),
	coalesce(model_version, ''), coalesce(latency_ms, 0), created_at, updated_at, expires_at`

func scanJob(row pgx.Row) (domain.Job, error) {
	var (
		j         domain.Job
		kind      string
		status    string
		options   []byte
		result    []byte
		modelName string
		modelVer  string
		latency   int
	)
	err := row.Scan(
		&j.ID, &j.UserID, &kind, &status, &j.Ext, &j.ContentType,
		&j.SizeBytes, &j.ObjectKey, &options, &result, &j.Error, &modelName,
		&modelVer, &latency, &j.CreatedAt, &j.UpdatedAt, &j.ExpiresAt,
	)
	if err != nil {
		return j, err
	}
	j.Kind = domain.JobKind(kind)
	j.Status = domain.JobStatus(status)
	j.Options = json.RawMessage(options)
	j.Result = json.RawMessage(result)
	j.ModelName = modelName
	j.ModelVersion = modelVer
	j.LatencyMS = latency
	return j, nil
}

func (s *Store) CreateJob(ctx context.Context, j domain.Job) error {
	options := j.Options
	if len(options) == 0 {
		options = []byte("{}")
	}
	_, err := s.pool.Exec(ctx,
		`insert into jobs(id, user_id, kind, status, ext, content_type, size_bytes, object_key, options, expires_at)
		 values ($1::uuid, $2::uuid, $3, $4, $5, $6, $7, $8, $9::jsonb, $10)`,
		j.ID, j.UserID, string(j.Kind), string(j.Status), j.Ext,
		j.ContentType, j.SizeBytes, j.ObjectKey, string(options), j.ExpiresAt,
	)
	return err
}

func (s *Store) JobByID(ctx context.Context, id string) (domain.Job, error) {
	j, err := scanJob(s.pool.QueryRow(ctx,
		`select `+jobColumns+` from jobs where id = $1::uuid`, id))
	if errors.Is(err, pgx.ErrNoRows) {
		return j, ErrNotFound
	}
	return j, err
}

func (s *Store) JobByIDForUser(ctx context.Context, id, userID string) (domain.Job, error) {
	j, err := scanJob(s.pool.QueryRow(ctx,
		`select `+jobColumns+` from jobs where id = $1::uuid and user_id = $2::uuid`, id, userID))
	if errors.Is(err, pgx.ErrNoRows) {
		return j, ErrNotFound
	}
	return j, err
}

func (s *Store) SetJobStatus(ctx context.Context, id string, status domain.JobStatus, errMsg string) error {
	_, err := s.pool.Exec(ctx,
		`update jobs set status = $2, error = nullif($3, ''), updated_at = now() where id = $1::uuid`,
		id, string(status), errMsg)
	return err
}

func (s *Store) FinishJob(ctx context.Context, id string, result []byte, modelName, modelVersion string, latencyMS int) error {
	_, err := s.pool.Exec(ctx,
		`update jobs set status = 'done', result = $2::jsonb, error = null,
		 model_name = $3, model_version = $4, latency_ms = $5, updated_at = now()
		 where id = $1::uuid`,
		id, string(result), modelName, modelVersion, latencyMS)
	return err
}

func (s *Store) DeleteJob(ctx context.Context, id, userID string) (string, error) {
	var key string
	err := s.pool.QueryRow(ctx,
		`delete from jobs where id = $1::uuid and user_id = $2::uuid returning object_key`,
		id, userID).Scan(&key)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", ErrNotFound
	}
	return key, err
}

func (s *Store) SaveMapping(ctx context.Context, jobID string, ciphertext []byte, expires time.Time) error {
	_, err := s.pool.Exec(ctx,
		`insert into job_mappings(job_id, ciphertext, expires_at) values ($1::uuid, $2, $3)
		 on conflict (job_id) do update set ciphertext = excluded.ciphertext, expires_at = excluded.expires_at`,
		jobID, ciphertext, expires)
	return err
}

func (s *Store) Mapping(ctx context.Context, jobID string) ([]byte, error) {
	var ct []byte
	err := s.pool.QueryRow(ctx,
		`select ciphertext from job_mappings where job_id = $1::uuid and expires_at > now()`,
		jobID).Scan(&ct)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrNotFound
	}
	return ct, err
}

func (s *Store) InsertDeidEvent(ctx context.Context, jobID, mode string, entities []byte, total, latencyMS int) error {
	if len(entities) == 0 {
		entities = []byte("[]")
	}
	_, err := s.pool.Exec(ctx,
		`insert into deid_events(job_id, mode, entities, total, latency_ms) values ($1::uuid, $2, $3::jsonb, $4, $5)`,
		jobID, mode, string(entities), total, latencyMS)
	return err
}

// PurgeExpiredMappings elimina explícitamente mappings vencidos sin depender
// únicamente del borrado en cascada de jobs (#134).
func (s *Store) PurgeExpiredMappings(ctx context.Context) (int64, error) {
	tag, err := s.pool.Exec(ctx, `delete from job_mappings where expires_at <= now()`)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

// PurgeExpired elimina explícitamente job_mappings vencidos, deid_events y jobs
// expirados (incluyendo jobs.result), y devuelve las claves de objeto a borrar.
func (s *Store) PurgeExpired(ctx context.Context) ([]string, error) {
	if _, err := s.PurgeExpiredMappings(ctx); err != nil {
		return nil, err
	}
	if _, err := s.pool.Exec(ctx,
		`delete from deid_events where job_id in (select id from jobs where expires_at <= now())`,
	); err != nil {
		return nil, err
	}
	rows, err := s.pool.Query(ctx, `delete from jobs where expires_at <= now() returning object_key`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var keys []string
	for rows.Next() {
		var k string
		if err := rows.Scan(&k); err != nil {
			return nil, err
		}
		keys = append(keys, k)
	}
	return keys, rows.Err()
}

func (s *Store) Audit(ctx context.Context, actorID, action, resource, ipHash string, detail map[string]any) {
	payload := []byte("{}")
	if len(detail) > 0 {
		if encoded, err := json.Marshal(detail); err == nil {
			payload = encoded
		}
	}
	_, _ = s.pool.Exec(ctx,
		`insert into audit_log(actor_id, action, resource, ip_hash, detail)
		 values (nullif($1,'')::uuid, $2, $3, nullif($4,''), $5::jsonb)`,
		actorID, action, resource, ipHash, string(payload))
}

// ---------- telemetría PII-free (#12 / ADR 0007) ----------

// InsertTelemetryEvents persiste un lote validado de eventos de forma atómica e
// idempotente (ON CONFLICT DO NOTHING) devolviendo cuántas filas son nuevas.
func (s *Store) InsertTelemetryEvents(ctx context.Context, userID string, events []telemetry.ValidatedEvent) (int, error) {
	tx, err := s.pool.Begin(ctx)
	if err != nil {
		return 0, err
	}
	defer func() { _ = tx.Rollback(ctx) }()

	inserted := 0
	for _, ev := range events {
		props := ev.Properties
		if len(props) == 0 {
			props = []byte("{}")
		}
		tag, err := tx.Exec(ctx,
			`insert into telemetry_events (
				event_id, user_id, event_name, occurred_at,
				app_version, build_number, platform, os_major, ram_bucket, properties
			) values ($1::uuid, nullif($2,'')::uuid, $3, $4, $5, $6, $7, $8, $9, $10::jsonb)
			on conflict (event_id) do nothing`,
			ev.EventID, userID, ev.EventName, ev.OccurredAt,
			ev.AppVersion, ev.BuildNumber, ev.Platform, ev.OSMajor, ev.RAMBucket, string(props),
		)
		if err != nil {
			return 0, err
		}
		inserted += int(tag.RowsAffected())
	}

	if err := tx.Commit(ctx); err != nil {
		return 0, err
	}
	return inserted, nil
}

// InsertTelemetryError persiste un reporte técnico de error sanitizado de forma
// idempotente (ON CONFLICT DO NOTHING).
func (s *Store) InsertTelemetryError(ctx context.Context, userID string, report telemetry.ValidatedErrorReport) (bool, error) {
	tag, err := s.pool.Exec(ctx,
		`insert into telemetry_errors (
			error_id, user_id, occurred_at, app_version, build_number,
			os_version, device_model, screen_route, error_code,
			exception_type, stack_trace, fingerprint
		) values ($1::uuid, nullif($2,'')::uuid, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
		on conflict (error_id) do nothing`,
		report.ErrorID, userID, report.OccurredAt, report.AppVersion, report.BuildNumber,
		report.OSVersion, report.DeviceModel, report.ScreenRoute, report.ErrorCode,
		report.ExceptionType, report.StackTrace, report.Fingerprint,
	)
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() > 0, nil
}

// PurgeExpiredTelemetry elimina eventos y reportes de error vencidos según las
// ventanas de retención del ADR 0007 §2.3.6 (90 días eventos / 60 días errores).
func (s *Store) PurgeExpiredTelemetry(ctx context.Context, eventsMaxAge, errorsMaxAge time.Duration) (int64, int64, error) {
	now := time.Now().UTC()
	evTag, err := s.pool.Exec(ctx,
		`delete from telemetry_events where received_at < $1`,
		now.Add(-eventsMaxAge),
	)
	if err != nil {
		return 0, 0, err
	}
	errTag, err := s.pool.Exec(ctx,
		`delete from telemetry_errors where received_at < $1`,
		now.Add(-errorsMaxAge),
	)
	if err != nil {
		return evTag.RowsAffected(), 0, err
	}
	return evTag.RowsAffected(), errTag.RowsAffected(), nil
}
