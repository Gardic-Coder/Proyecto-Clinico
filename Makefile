SHELL := /bin/bash
COMPOSE := docker compose --project-directory . -f infra/compose/compose.yaml
GO ?= go1.27.4

.PHONY: help up up-ocr up-asr up-core down ps logs build models test test-go test-ai test-flutter e2e \
        bench-deid bench-deid-hard bench-ocr bench-audio bench-dataset fmt lint clean apk-arm64

help:
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-16s\033[0m %s\n", $$1, $$2}'

up: ## Levanta el stack completo (OCR + ASR)
	$(COMPOSE) --profile all up -d --build

up-ocr: ## Levanta core + solo ai-ocr (sin ai-asr, libera ~1.5 GB RAM)
	AI_ASR_URL=disabled AI_OCR_MEM_LIMIT=2048m $(COMPOSE) --profile ocr up -d --build

up-asr: ## Levanta core + solo ai-asr (sin ai-ocr; DeID corre en ai-asr)
	AI_OCR_URL=disabled AI_DEID_URL=http://ai-asr:8000 $(COMPOSE) --profile asr up -d --build

up-core: ## Levanta solo core (API + Worker + BD + MinIO + Redis, sin IAs)
	AI_OCR_URL=disabled AI_ASR_URL=disabled AI_DEID_URL=disabled $(COMPOSE) up -d --build

down: ## Baja todo el stack (todos los perfiles)
	$(COMPOSE) --profile all down

ps: ## Estado de los servicios
	$(COMPOSE) --profile all ps

logs: ## Logs en vivo
	$(COMPOSE) --profile all logs -f --tail=100

build: ## Solo construye imágenes
	$(COMPOSE) --profile all build

models: ## Descarga modelos de IA al volumen infra/models
	$(COMPOSE) --profile tools run --rm models

test: test-go test-ai ## Tests de backend y IA

test-go:
	cd apps/api && $(GO) vet ./... && $(GO) test ./...

test-ai:
	cd services/ai && python -m pytest -q

test-flutter:
	cd apps/mobile && flutter analyze && flutter test

e2e: ## Prueba de extremo a extremo contra el stack levantado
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

bench-ocr: ## Mide OCR (CER, campos, latencia)
	python bench/run_ocr.py

bench-audio: ## Mide ASR (WER, RTF)
	python bench/run_asr.py

fmt:
	cd apps/api && $(GO) fmt ./...
	cd services/ai && ruff format app tests 2>/dev/null || true

lint:
	cd apps/api && $(GO) vet ./...
	cd services/ai && ruff check app tests 2>/dev/null || true

clean:
	$(COMPOSE) --profile all down -v

apk-arm64: ## Compila APK release solo para android-arm64 (uso reducido de RAM)
	JAVA_HOME=/home/gardic/Android/jdk-17 ANDROID_HOME=/home/gardic/Android/Sdk \
	  bash -c 'cd apps/mobile && /home/gardic/development/flutter/bin/flutter build apk --release --target-platform android-arm64 --split-per-abi --dart-define=API_BASE_URL=$${API_URL:-http://192.168.0.227:8080}'
