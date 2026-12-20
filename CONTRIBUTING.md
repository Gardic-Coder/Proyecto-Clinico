# Guía de contribución

MedNexo lo mantenemos entre cinco personas con carriles bien delimitados. Esta guía explica **cómo
trabajamos**: ramas, commits, PRs, review y releases. Si algo no está aquí, pregunta en el issue o en
la revisión del PR; si es una regla nueva, se añade a este documento en ese mismo PR.

- Tablero del MVP: <https://github.com/users/Gardic-Coder/projects/1>
- Backlog y estado por ola: issue [#44](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/44)

## Índice

1. [Carriles y ownership](#1-carriles-y-ownership)
2. [Requisitos del entorno](#2-requisitos-del-entorno)
3. [Poner el proyecto en marcha](#3-poner-el-proyecto-en-marcha)
4. [Flujo de ramas](#4-flujo-de-ramas)
5. [Commits](#5-commits)
6. [Pull requests](#6-pull-requests)
7. [Review](#7-review)
8. [Issues y tablero](#8-issues-y-tablero)
9. [Releases](#9-releases)
10. [Privacidad y datos (no negociable)](#10-privacidad-y-datos-no-negociable)
11. [Administración del repositorio](#11-administración-del-repositorio)
12. [Problemas frecuentes](#12-problemas-frecuentes)

---

## 1. Carriles y ownership

Cada issue y cada PR lleva **exactamente un** label de carril. El carril decide quién revisa, no quién
puede tocar el código: cualquiera puede proponer cambios en cualquier parte, pero el owner del carril
es el responsable final de que eso no rompa su área.

| Carril | Responsabilidad | Rutas principales | Owner |
|---|---|---|---|
| `lane/lead` | Arquitectura, contrato, documentación, producto, repo y CI | `docs/`, `.github/`, `packages/contracts/`, `README.md`, `Makefile` | @Gardic-Coder |
| `lane/backend` | API Go, auth, telemetría, infraestructura y despliegue | `apps/api/`, `infra/`, `scripts/` | @Gardic-Coder |
| `lane/app` | UI/UX Flutter, navegación, pantallas, cliente HTTP | `apps/mobile/` | @Gardic-Coder |
| `lane/storage` | Persistencia local cifrada, PDF, import/export | `apps/mobile/lib/storage/`, `apps/mobile/lib/db/` | @Gardic-Coder |
| `lane/ai` | IA on-device, servicio de IA (OCR/ASR/DeID) y motor de calculadoras | `services/ai/`, `bench/`, `apps/mobile/lib/ai/` | @Gardic-Coder |

> Los owners son provisionales hasta que cada carril tenga su persona asignada. El cambio es una línea
> en [`.github/CODEOWNERS`](.github/CODEOWNERS).

Otros labels que usa el backlog:

- `type/*`: `feature`, `infra`, `quality`, `design`, `product`, `docs`, `refactor`, `decision`.
- `size/*`: `S` (≤ 6 h), `M` (7–16 h), `L` (> 16 h, se parte antes de empezar).
- `priority/*`: `p0` (bloquea el MVP), `p1` (necesario para la demo), `p2` (puede esperar).

## 2. Requisitos del entorno

| Herramienta | Versión | Nota |
|---|---|---|
| Go | 1.27.4 | Lo fija `apps/api/go.mod`; `GOTOOLCHAIN=auto` lo descarga solo. |
| Python | 3.13 | `services/ai/pyproject.toml` exige `>=3.13,<3.14`. |
| Flutter / Dart | 3.44.6 / Dart 3.12 | Misma versión que el workflow de release. |
| Docker + Compose v2 | reciente | Para Postgres, Redis, MinIO y los servicios de IA. |
| `make` | cualquiera | Todos los atajos viven en el `Makefile`. |
| `gh` (opcional) | 2.x | Cómodo para issues, PRs y releases. |

Android: para compilar la APK necesitas JDK 17 y el SDK de Android (`compileSdk 36`).

## 3. Poner el proyecto en marcha

```bash
git clone https://github.com/Gardic-Coder/Proyecto-Clinico.git
cd Proyecto-Clinico
git switch develop

make dev                      # crea .env, levanta API + Postgres (MVP) y siembra usuarios dev
make check                    # checks base de CI en local (Go, compose, scripts, JSON y opcionales)
make security                 # escaneos de supply chain (pins, secretos, deps, SAST)
```

Atajos útiles:

```bash
make help          # lista todos los targets
make seed          # siembra usuarios dev (idempotente) y corre smoke check MVP
make up            # stack MVP (API + Postgres, sin IA de servidor)
make up-ai         # stack completo con IA de servidor (OCR + ASR)
make up-ocr        # solo OCR (~1.5 GB de RAM menos)
make up-asr        # solo ASR (DeID corre aquí)
make test-go       # Go: vet + tests (-race)
make test-ai       # Python: pytest
make test-flutter  # Flutter: analyze + tests
make lint          # go vet + ruff
make locks         # regenera requirements*.lock con hashes (Docker)
make fmt           # go fmt + ruff format
make e2e           # flujo E2E completo (requiere make up-ai)
make down          # baja el stack
```

Los tests de Go y de Flutter **no necesitan** servicios externos. Los de Python descargan modelos la
primera vez y el DeID usa `es_core_news_md`; si lo necesitas en local:

```bash
cd services/ai
python -m pip install --require-hashes --no-deps -r requirements-dev.lock
python -m app.tools.install_spacy   # modelo verificado por SHA-256
```

No edites `requirements*.lock` a mano: se generan con `make locks`. Si cambias
`requirements.txt`, incluye el lock regenerado en el mismo PR. Dependabot
actualiza las dependencias directas y tú regeneras el lock.

## 4. Flujo de ramas

Dos ramas de larga vida:

- **`master`**: rama estable. Solo recibe PRs desde `develop`. Cada merge dispara la compilación y el
  release de la APK.
- **`develop`**: integración continua del equipo. **Todo el trabajo entra aquí primero.**

```
master   ●──────────────●──────────────●   (solo releases)
          \            / \            /
develop    ●──●──●──●──●───●──●──●───●     (integración)
              \    /        \   /
rama        feat/12-...    fix/34-...
```

Reglas:

1. Crea siempre tu rama desde `develop` actualizado:
   ```bash
   git switch develop
   git pull --ff-only origin develop
   git switch -c feat/15-bd-local-cifrada
   ```
2. Mantén la rama al día con **rebase**, no con merge de `develop` dentro de tu rama:
   ```bash
   git fetch origin
   git rebase origin/develop
   ```
   Si la rama ya está publicada y hay conflicto, usa `git push --force-with-lease` (nunca `--force`).
3. Abre el PR **contra `develop`**. Los PRs contra `master` solo los abre el release captain.
4. Una vez mergeado, borra la rama (GitHub lo hace solo si está configurado).

### Nombres de rama

```
<tipo>/<nº-issue>-<slug-en-kebab-case>
```

| Tipo | Uso | Ejemplo |
|---|---|---|
| `feat` | Funcionalidad nueva | `feat/15-bd-local-cifrada` |
| `fix` | Corrección de bug | `fix/34-deid-telefono-dictado` |
| `refactor` | Cambio interno sin cambiar comportamiento | `refactor/4-shell-routing` |
| `test` | Solo tests o QA | `test/26-e2e-flujo-clinico` |
| `docs` | Documentación y ADRs | `docs/3-adr-local-first` |
| `chore` | Tooling, dependencias, repo | `chore/2-plantillas-contribucion` |
| `spike` | Investigación con timebox | `spike/8-elegir-bd-cifrada` |
| `hotfix` | Urgente sobre `master` | `hotfix/45-crash-login` |

Slug corto, en minúsculas y con guiones. Sin acentos ni `/` extra.

### Hotfix

Un bug crítico en producción sale de `master`, no de `develop`:

```bash
git switch master && git pull --ff-only origin master
git switch -c hotfix/45-crash-login
# ... fix + tests ...
```

PR a `master` con label `priority/p0`. Al mergear, **cherry-pick inmediato a `develop`** para no
perder el fix en la siguiente release.

## 5. Commits

Usamos [Conventional Commits](https://www.conventionalcommits.org/es/v1.0.0/). El título del PR y los
commits alimentan el versionado automático de la APK, así que no es decorativo.

```
<tipo>(<scope>): <resumen en imperativo, minúscula, sin punto final>

[Cuerpo opcional: qué y por qué, no cómo]

[BREAKING CHANGE: descripción del cambio incompatible]
```

Tipos permitidos:

| Tipo | Cuándo |
|---|---|
| `feat` | Funcionalidad nueva → **bump MINOR** |
| `fix` | Corrección de bug → bump PATCH |
| `refactor` | Reestructuración sin cambiar comportamiento |
| `perf` | Mejora de rendimiento |
| `test` | Tests, fixtures o QA |
| `docs` | Documentación, ADR, README |
| `chore` | Dependencias, tooling, repo |
| `ci` | Workflows y automatización |

Scopes del monorepo (uno o varios, separados por coma: `feat(api,worker): ...`):

`api`, `worker`, `auth`, `ai`, `deid`, `ocr`, `asr`, `app`, `storage`, `templates`, `calculators`,
`infra`, `ci`, `bench`, `docs`, `repo`.

Ejemplos reales del repo:

```
feat(api): auth recortado, cambio de contraseña y borrado de cuenta
fix(deid): evitar falsos positivos en tablas OCR
chore(ci,mobile): migrar Actions a Node 24 y actualizar file_picker
feat(api)!: eliminar /v1/jobs y el almacenamiento de artefactos
```

Reglas:

- Un commit = un cambio coherente. Si el mensaje necesita "y", probablemente son dos commits.
- Imperativo en español o inglés, pero **consistente dentro del PR** (el historial ya mezcla ambos;
  no añadas más ruido).
- El merge a `develop` es **squash**: lo que queda en el historial es el título del PR. Ese título
  debe cumplir el formato.
- `BREAKING CHANGE` o `!:` suben MAJOR. Úsalo solo si de verdad rompe contrato, API o datos.

## 6. Pull requests

### Antes de abrir el PR

- [ ] La rama está rebasada sobre `origin/develop`.
- [ ] `make test-go`, `make test-ai` y `make test-flutter` pasan en local (o al menos los del área
      que tocas).
- [ ] `make lint` limpio en lo que tocas.
- [ ] El PR es **pequeño**: si toca más de un carril o supera ~400 líneas de diff, parte el issue.
- [ ] No hay secretos, tokens, rutas absolutas locales ni datos reales de pacientes.

### Al abrirlo

- Usa la plantilla. El título sigue el formato de commit: `feat(storage): CRUD de notas`.
- Enlaza el issue con `Closes #N` para que se cierre al mergear.
- Añade los labels: **1 `type/*`, 1 `lane/*`, 1 `size/*`, 1 `priority/*`**.
- Marca el PR como **draft** si aún no está listo para review; el CI **no** corre automáticamente en drafts ni en pushes intermedios.
- Describe **cómo probarlo** con comandos concretos, no "tests pasan".

### Checks obligatorios y workflows manuales (modo ahorro de minutos)

Para conservar la cuota mensual de GitHub Actions, **todos los workflows automáticos están apagados** y funcionan bajo demanda:

1. **Verificación pre-merge ([`.github/workflows/ci.yml`](.github/workflows/ci.yml))** — **no corre automáticamente** en `push`, apertura de PR ni commits intermedios (`synchronize`), ni en PRs de Dependabot.
   - Ejecuta primero los tests/linters en local y, **solo cuando el PR esté listo para mergear**, añade una de estas etiquetas al PR para disparar `ci/required`:
     - **`run-ci`**: corre los checks esenciales según las rutas tocadas (`api`, `ai`, `mobile`, `infra`, `secrets` y `ci/required`). Omite los jobs pesados (`mobile-release`, `api-security`, `ai-security`, `security`).
     - **`run-ci-full`**: corre el CI completo, incluyendo escaneos de seguridad (Docker/Trivy/gitleaks/bandit/pip-audit) y el smoke test de APK release con R8. Recomendado antes de mergear a `master` o en cambios de seguridad/Android.
   - Si subes nuevos commits después de etiquetar, quita y vuelve a añadir la etiqueta cuando termines para re-ejecutar `ci/required` una sola vez.
   - También se puede lanzar manualmente desde **Actions → CI → Run workflow** (`workflow_dispatch`, opción `full: false | true`).

   > **Nota para mantenedores y agentes:** las etiquetas `run-ci` y `run-ci-full` deben existir en el repositorio (**Issues → Labels**). Si aún no están creadas, créalas antes de usarlas (por UI o con `gh label create run-ci --color 0e8a16 --description "Dispara CI esencial en PR"` y `gh label create run-ci-full --color d93f0b --description "Dispara CI completo (seguridad + APK R8) en PR"`).

| Job | Qué ejecuta | Cuándo corre |
|---|---|---|
| `API Go` | `go vet ./...` + `go test -race ./...` + fuzz | Con `run-ci` / `run-ci-full` si cambia `apps/api/**` |
| `Servicio IA` | `ruff check` + `pytest` | Con `run-ci` / `run-ci-full` si cambia `services/ai/**` |
| `App Flutter` | `flutter analyze` + `flutter test` | Con `run-ci` / `run-ci-full` si cambia `apps/mobile/**` |
| `Infra y Scripts` | Validación Compose, shell y schemas JSON | Con `run-ci` / `run-ci-full` si cambia `infra/**` o `scripts/**` |
| `Secretos de ejemplo` | `scripts/check-secrets.sh` | Siempre con `run-ci` / `run-ci-full` |
| `Seguridad API Go` / `Seguridad IA` / `Seguridad de supply chain` / `APK release (R8)` | Escaneos Docker/Trivy/gitleaks/govulncheck/bandit y build R8 | **Solo** con `run-ci-full` (o `workflow_dispatch` con `full=true`) |
| `ci/required` | Agrega los anteriores. **Es el único check requerido para mergear.** | Siempre con `run-ci` / `run-ci-full` |

Los jobs se activan por rutas: un PR que solo toca `docs/` no instala Flutter ni Python. `ci/required`
corre siempre que se dispara el workflow, así que nunca se queda un PR esperando un check que no aplica.

2. **Compilación de APK y Releases ([`.github/workflows/build-apk.yml`](.github/workflows/build-apk.yml))** — **100 % manual** (`workflow_dispatch`).
   - Ejecutar desde **Actions → Build & Release Android APK → Run workflow**:
     - Sobre `develop`: compila APK debug (`arm64-v8a`) y lo sube como artifact.
     - Sobre `master`: calcula versión SemVer (según el input `bump`), compila y firma el APK release y publica el GitHub Release.
3. **Publicación de imagen Docker de la API ([`.github/workflows/publish-api.yml`](.github/workflows/publish-api.yml))** — **100 % manual** (`workflow_dispatch`).
   - Ejecutar desde **Actions → Publish API Container (GHCR) → Run workflow** eligiendo la rama (`develop` o `master`) cuando se necesite publicar una nueva imagen en GHCR.
4. **Dependabot ([`.github/dependabot.yml`](.github/dependabot.yml))** — pausado temporalmente con `open-pull-requests-limit: 0` en todos los ecosistemas.

Si el CI falla por algo ajeno a tu cambio, avísalo en el PR antes de tocar nada.

### Mergear

- **Squash and merge** únicamente (merge commit y rebase están deshabilitados).
- El título del squash es el título del PR: revísalo antes de confirmar.
- Requisitos: CI verde, 1 aprobación, conversaciones resueltas y CODEOWNERS del carril aprobado.
- Borra la rama al mergear. Quien abre el PR mueve la tarjeta a `Done` en el Project.

## 7. Review

- El owner del carril es el revisor por defecto (CODEOWNERS lo pide solo).
- Objetivo de respuesta: **24 h hábiles**. Si no puedes, dilo y sugiere otro revisor.
- Revisa en este orden:
  1. **Privacidad**: ¿esto manda datos clínicos al servidor? ¿Los guarda? ¿Los loguea?
  2. **Corrección**: ¿el criterio de aceptación del issue se cumple? ¿Hay tests que lo prueben?
  3. **Alcance**: ¿el PR hace solo lo que dice el título?
  4. **Estilo**: lo deja el formateador y el linter; no gastes comentarios ahí.
- Comenta con intención: `[bloqueante]`, `[sugerencia]`, `[nit]`. Una aprobación con comentarios
  menores no bloquea el merge; un `[bloqueante]` sí.
- No apruebes tu propio PR. Si eres el único disponible, pide review cruzada al lead.

## 8. Issues y tablero

- Usa las plantillas: **Funcionalidad**, **Bug** o **Spike**. No se abren issues en blanco.
- Todo issue necesita: objetivo, criterio de aceptación verificable, carril, tamaño y dependencias.
- **Definition of Ready**: dependencias cerradas, carril y tamaño asignados, criterio claro. Si no,
  se queda en `Todo`.
- **WIP ≤ 2** por persona. El riesgo no es ir lento, es tener cinco frentes abiertos.
- Issue de más de 16 h (`size/L`) se parte **antes** de empezar.
- Una ola activa a la vez. No se abre la siguiente hasta cerrar la actual (salvo spikes puntuales).
- Cadencia semanal de 30 min: bloqueados (5') → cerrado (5') → qué entra a `Ready` (10') → riesgos y
  corte de beta (10').
- Release captain por ola, rota. Es dueño de que la ola cierre, no de hacer todo.

## 9. Releases

El release es un PR de `develop` → `master` que abre el release captain cuando la ola está lista:

1. Verifica que `develop` está verde (etiquetando el PR con `run-ci-full` antes de mergear) y que el corte de beta del issue #44 se cumple.
2. Abre y mergea el PR `develop` → `master` con título convencional (`feat: release 1.1.0`).
3. Tras el merge, ejecuta manualmente **Actions → Build & Release Android APK → Run workflow** sobre la rama `master` (seleccionando el `bump`: `patch`, `minor`, `major`, `auto` o `none`). El workflow [`.github/workflows/build-apk.yml`](.github/workflows/build-apk.yml):
   - calcula la siguiente versión SemVer en `apps/mobile/pubspec.yaml`;
   - corre `flutter analyze` y `flutter test`;
   - compila el APK release `arm64-v8a` con la URL fija de producción;
   - verifica la firma con `apksigner` y el SHA-256 esperado (`ANDROID_CERT_SHA256`)
     antes de subir el artifact y de nuevo antes de publicar;
   - commitea `pubspec.yaml` en `master` con `[skip ci]`, crea el tag `vX.Y.Z` y publica el GitHub
     Release con el `.apk` adjunto.
4. Si hubo cambios en la API, ejecuta también manualmente **Actions → Publish API Container (GHCR) → Run workflow** sobre `master` para publicar la nueva imagen multi-arch.

> **Firma release obligatoria (#125):** sin los secrets `ANDROID_KEYSTORE_BASE64`,
> `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` y `ANDROID_KEY_PASSWORD`, y sin la
> variable `ANDROID_CERT_SHA256`, el release falla. El build `--release` tampoco cae
> a la clave debug. `workflow_dispatch` solo genera release cuando se ejecuta sobre
> `master`; el resto de ramas compila un APK debug sin publicar.

Cómo se decide el bump:

| Señal | Resultado |
|---|---|
| Label `major` o `BREAKING CHANGE` / `!:` | MAJOR |
| Label `minor` o commit `feat:` | MINOR |
| Label `patch` o cualquier otro | PATCH |
| `--bump none` (solo `workflow_dispatch`) | sin release |

El `+BUILD_NUMBER` se incrementa siempre y es el `versionCode` de Android.

## 10. Privacidad y datos (no negociable)

- **Cero PII en el servidor.** Ni texto clínico, ni nombres, ni cédulas, ni teléfonos en Postgres,
  logs, MinIO o telemetría. El servidor guarda usuarios, métricas de actividad y reportes de error.
- Los datos clínicos viven **solo en el dispositivo**, cifrados (SQLCipher + clave en Keystore).
- Toda llamada a IA remota pasa por DeID antes de salir del teléfono.
- Si tocas DeID, adjunta evidencia en el PR: `make bench-deid-hard` debe seguir en **0 fugas**.
- Nunca commitees secretos. Si pasa, rota la clave y avísalo de inmediato.
- La app debe ser útil **sin IA**; la IA solo acelera y siempre con confirmación humana.
- Nada de IA de diagnóstico ni redacción automática de historias clínicas.

## 11. Administración del repositorio

Estas operaciones requieren permisos de admin y **GitHub Pro** (el repo es privado). Están aquí para
que la configuración sea reproducible cuando el plan esté disponible; hoy **no están aplicadas**.

### Ajustes de merge y default branch

```bash
REPO=Gardic-Coder/Proyecto-Clinico

gh api -X PATCH "repos/$REPO" \
  -F allow_squash_merge=true \
  -F allow_merge_commit=false \
  -F allow_rebase_merge=false \
  -F delete_branch_on_merge=true \
  -F allow_update_branch=true

# Opcional: cuando la protección esté activa, develop es el destino natural de los PRs.
# gh api -X PATCH "repos/$REPO" -F default_branch=develop
```

### Protección de `develop` y `master`

El check requerido es `ci/required`. Solo aparece en el selector **después del primer run** del
workflow, así que primero hay que mergear un PR que lo dispare.

```bash
REPO=Gardic-Coder/Proyecto-Clinico

for BRANCH in develop master; do
  gh api -X PUT "repos/$REPO/branches/$BRANCH/protection" \
    -H "Accept: application/vnd.github+json" \
    --input - <<'JSON'
{
  "required_status_checks": {
    "strict": true,
    "contexts": ["ci/required"]
  },
  "enforce_admins": false,
  "required_pull_request_reviews": {
    "dismiss_stale_reviews": true,
    "require_code_owner_reviews": true,
    "required_approving_review_count": 1
  },
  "restrictions": null,
  "required_linear_history": true,
  "required_conversation_resolution": true,
  "allow_force_pushes": false,
  "allow_deletions": false,
  "lock_branch": false,
  "allow_fork_syncing": false
}
JSON
done
```

`enforce_admins` se deja en `false` por una razón concreta: el workflow de release empuja el commit de
versión a `master`. Al activar la protección hay que darle salida, en este orden de preferencia:

1. Añadir un **bypass** para GitHub Actions en un ruleset (si el plan lo permite).
2. Usar un PAT de grano fino en el secret `RELEASE_BOT_TOKEN` y cambiar el `push` del workflow para
   usarlo.

Sin una de las dos, el paso "Guardar nueva versión y tag en master" fallará.

### CODEOWNERS

`.github/CODEOWNERS` asigna un owner por ruta. GitHub solo pide review automáticamente a usuarios con
acceso de escritura al repo. Al cambiar un owner, edita la línea y valida que el usuario exista; un
username inválido invalida **todo** el archivo.

## 12. Problemas frecuentes

**`flutter analyze` falla por versiones.** El repo se compila con Flutter 3.44.6. Comprueba
`flutter --version` antes de culpar al código.

**Go pide una versión que no tengo.** `apps/api/go.mod` fija 1.27.4. Con Go ≥ 1.21 y
`GOTOOLCHAIN=auto`, la toolchain se descarga sola. En CI se usa `go-version-file`.

**Python 3.13.** Si tu distro trae 3.12, usa `uv` o `pyenv`:
`uv venv --python 3.13 && source .venv/bin/activate`.

**`make up` consume demasiada RAM.** Usa `make up-core`, `make up-ocr` o `make up-asr`. El ADR
[0004](docs/adr/0004-presupuesto-ram.md) explica el presupuesto.

**Docker compose no encontrado.** Hace falta Compose v2 (`docker compose`, no `docker-compose`).

**El PR queda en "Expected — waiting for status".** El check requerido es `ci/required`, no los jobs
individuales. Si acabas de crear el workflow, el check no existía al configurar la protección.

**¿Dónde está la decisión de X?** En [`docs/adr/`](docs/adr/). Si tomas una decisión de arquitectura,
añade un ADR en el mismo PR.
