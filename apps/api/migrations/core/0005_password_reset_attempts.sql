-- Migración core 0005: contador de intentos fallidos por token de recuperación (#123).
-- El incremento es atómico (UPDATE ... SET attempts = attempts + 1) y el token
-- se invalida al llegar a 5 intentos. Solo se guarda el HMAC del código.

alter table password_reset_tokens
    add column if not exists attempts integer not null default 0;
