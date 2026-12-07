SHELL := /bin/bash
COMPOSE := docker compose --project-directory . -f infra/compose/compose.yaml
GO ?= $(shell command -v go1.27.4 2>/dev/null || ([ -x "$(HOME)/sdk/go1.27.4/bin/go" ] && echo "$(HOME)/sdk/go1.27.4/bin/go") || echo go)
RAG_PY := scripts/rag/.venv/bin/python
RAG_VERSION ?= 0.1.0
RAG_PROFILE ?= release
EMBEDDINGS ?= all

.PHONY: help dev seed check contracts-check security security-pins locks models-check models-embeddings up up-core up-ai up-ocr up-asr down ps logs build models test test-go test-ai test-flutter e2e \
        rag-venv rag-fetch rag-verify rag-check \
        bench-deid bench-deid-hard bench-pii bench-ocr bench-audio bench-dataset fmt lint clean apk-arm64 deploy-bundle

help:
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

dev: ## Levanta el entorno MVP reproducible (.env + Postgres + API + seed)
	bash scripts/dev.sh

seed: ## Siembra usuarios de desarrollo (idempotente) y verifica smoke check MVP
	bash scripts/seed.sh

check: ## Corre los checks base de CI en local (Go, compose, scripts, JSON y opcionales)
	bash scripts/check.sh

contracts-check: ## Valida JSON Schemas y fixtures de packages/contracts
	python3 packages/contracts/validate_schemas.py

security: ## Ejecuta todos los escaneos de supply chain en local
	bash scripts/security/scan.sh

security-pins: ## Verifica pins de actions/imágenes y manifiesto de modelos
	bash scripts/security/check-action-pins.sh
	bash scripts/security/check-image-pins.sh
	cd services/ai && python -m app.core.models check

locks: ## Regenera requirements*.lock con hashes (requiere Docker)
	bash scripts/security/compile-locks.sh

models-check: ## Verifica los checksums de los modelos descargados
	cd services/ai && python -m app.core.models check

up: ## Levanta el stack MVP (solo API + Postgres, sin IA de servidor ni PII clínica)
	SERVER_AI_ENABLED=false $(COMPOSE) up -d --build

up-core: up ## Alias de `up` (solo API + Postgres, modo MVP)

up-ai: ## Levanta el stack completo con IA en servidor (post-MVP / benchmarks: OCR + ASR)
	SERVER_AI_ENABLED=true $(COMPOSE) --profile all up -d --build

up-ocr: ## Levanta API + Worker + Redis + MinIO + solo ai-ocr (SERVER_AI_ENABLED=true)
	SERVER_AI_ENABLED=true AI_ASR_URL=disabled AI_OCR_MEM_LIMIT=2048m $(COMPOSE) --profile ocr up -d --build

up-asr: ## Levanta API + Worker + Redis + MinIO + solo ai-asr (SERVER_AI_ENABLED=true)
	SERVER_AI_ENABLED=true AI_OCR_URL=disabled AI_DEID_URL=http://ai-asr:8000 $(COMPOSE) --profile asr up -d --build

down: ## Baja todo el stack (todos los perfiles)
	$(COMPOSE) --profile all down

ps: ## Estado de los servicios
	$(COMPOSE) --profile all ps

logs: ## Logs en vivo
	$(COMPOSE) --profile all logs -f --tail=100

build: ## Construye las imágenes del stack MVP
	$(COMPOSE) build

models: ## Descarga modelos de IA al volumen infra/models
	$(COMPOSE) --profile tools run --rm models

models-embeddings: ## Descarga embeddings (EMBEDDINGS=mobile|server|all) al volumen infra/models
	$(COMPOSE) --profile tools run --rm models --embeddings $(EMBEDDINGS)

rag-venv: scripts/rag/.venv/.installed ## Crea el entorno aislado del fetcher RAG

scripts/rag/.venv/.installed: scripts/rag/requirements.txt
	python3 -m venv scripts/rag/.venv
	$(RAG_PY) -m pip install --upgrade pip
	$(RAG_PY) -m pip install -r scripts/rag/requirements.txt
	@touch $@

rag-fetch: scripts/rag/.venv/.installed ## Descarga artefactos RAG de HF (RAG_PROFILE=release|server|mobile)
	$(RAG_PY) scripts/rag/fetch.py --version $(RAG_VERSION) --profile $(RAG_PROFILE)

rag-verify: scripts/rag/.venv/.installed ## Verifica hashes y firma Ed25519 de los artefactos RAG
	$(RAG_PY) scripts/rag/fetch.py --version $(RAG_VERSION) --profile $(RAG_PROFILE) --verify-only

rag-check: ## Verifica offline lock, clave pública, enlaces y que no haya binarios versionados
	python3 scripts/rag/check.py

test: test-go test-ai ## Tests de backend y IA

test-go:
	cd apps/api && $(GO) vet ./... && $(GO) test -race ./...

test-ai:
	cd services/ai && python -m pytest -q

test-flutter:
	cd apps/mobile && flutter analyze && flutter test

e2e: ## Prueba E2E con IA de servidor (requiere `make up-ai`)
	scripts/e2e.sh

bench-dataset: ## Genera fixtures sintéticos (OCR, audio, PHI)
	python bench/gen_labs.py --count $${BENCH_OCR_FIXTURES:-40}
	python bench/gen_phi.py
	python bench/gen_adversarial.py
	python bench/gen_audio.py --count $${BENCH_ASR_FIXTURES:-12}

bench-deid: ## Mide anonimización (recall, fugas) en el corpus sintético
	python bench/run_deid.py

bench-deid-hard: ## Mide anonimización en la suite adversarial held-out
	python bench/run_deid.py --dir bench/fixtures/deid_hard --out bench/results/hard

bench-pii: ## Valida el corpus PII (500+) y falla ante fugas o baja cobertura (#214)
	python bench/gen_phi.py
	cd apps/mobile && flutter test test/ai/pii_corpus_test.dart

bench-mlkit-entity: ## Calcula el techo de recall de ML Kit Entity Extraction (#209)
	python bench/mlkit_entity_coverage.py

bench-ocr: ## Mide OCR (CER, campos, latencia)
	python bench/run_ocr.py

bench-audio: ## Mide ASR (WER, RTF)
	python bench/run_asr.py

fmt:
	cd apps/api && $(GO) fmt ./...
	cd services/ai && ruff format app tests

lint:
	cd apps/api && $(GO) vet ./...
	cd services/ai && ruff check app tests

clean:
	$(COMPOSE) --profile all down -v

apk-arm64: ## Compila APK release solo para android-arm64 (requiere KEYSTORE_PATH, KEYSTORE_PASSWORD, KEY_ALIAS y KEY_PASSWORD)
	JAVA_HOME=/home/gardic/Android/jdk-17 ANDROID_HOME=/home/gardic/Android/Sdk \
	  bash -c 'cd apps/mobile && /home/gardic/development/flutter/bin/flutter build apk --release --target-platform android-arm64 --split-per-abi --dart-define=API_BASE_URL=https://mednexo-api.gardic-coder.dev --dart-define=GOOGLE_SERVER_CLIENT_ID=$${GOOGLE_SERVER_CLIENT_ID:-}'

deploy-bundle: ## Empaqueta infra/deploy/ en mednexo-vps-deploy.tar.gz listo para copiar por SCP a la VPS
	tar -czf mednexo-vps-deploy.tar.gz -C infra deploy
	@ls -lh mednexo-vps-deploy.tar.gz
