#!/usr/bin/env bash
# Cargador seguro de archivos .env sin ejecutar código arbitrario (SEC-14 / #135).
#
# Sustituye `source .env`: lee línea por línea, valida nombres de clave
# estrictos (`^[A-Z_][A-Z0-9_]*$`), rechaza inyección de comandos y asigna
# valores literales sin expansión de subshells `$(...)` ni backticks.

load_safe_env() {
  local env_file="${1:-}"
  if [[ -z "$env_file" || ! -f "$env_file" ]]; then
    return 1
  fi

  local line key val
  while IFS= read -r line || [[ -n "$line" ]]; do
    # Eliminar CR de finales CRLF y espacios iniciales/finales
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*$ ]] && continue
    [[ "$line" =~ ^[[:space:]]*# ]] && continue

    # Quitar prefijo opcional 'export '
    if [[ "$line" =~ ^[[:space:]]*export[[:space:]]+(.+)$ ]]; then
      line="${BASH_REMATCH[1]}"
    fi

    if [[ "$line" != *"="* ]]; then
      echo "ERROR: línea inválida en $env_file (sin '=')" >&2
      return 1
    fi

    key="${line%%=*}"
    val="${line#*=}"

    # Recortar espacios en clave
    key="${key#"${key%%[![:space:]]*}"}"
    key="${key%"${key##*[![:space:]]}"}"

    if [[ ! "$key" =~ ^[A-Z_][A-Z0-9_]*$ ]]; then
      echo "ERROR: nombre de variable inválido en $env_file: '$key'" >&2
      return 1
    fi

    # Retirar comillas exteriores emparejadas sin evaluar contenido
    if [[ "$val" =~ ^\'(.*)\'$ ]]; then
      val="${BASH_REMATCH[1]}"
    elif [[ "$val" =~ ^\"(.*)\"$ ]]; then
      val="${BASH_REMATCH[1]}"
    fi

    # Exportar valor estrictamente literal (sin eval ni source)
    export "$key=$val"
  done < "$env_file"
}
