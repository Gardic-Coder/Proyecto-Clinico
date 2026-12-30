# Revisión Legal y Re-curación Comercial del Corpus RAG (#288 / ADR 0020)

## 1. Separación entre evaluación interna (`v0.1.0`) y producción comercial (`v0.2.0`)

- **`v0.1.0` (`configs/rag/sources.yaml`):** se conserva intacto en `infra/rag/rag.lock.json` **exclusivamente** para auditoría y rollback interno; contiene 12 fuentes `CC-BY-NC-SA-3.0-IGO` y 3 textos propietarios y falla el gate `production`.
- **`v0.2.0` (`configs/rag/sources.production.yaml`):** registro depurado con **0 fuentes NC/ND** y **0 libros propietarios**, validado automáticamente por:
  ```bash
  python scripts/rag/verify_commercial_corpus.py --selftest
  ```

## 2. Procedimiento reproducible para construir y publicar `v0.2.0` en Hugging Face

Cuando se incorporen las guías comerciales adicionales (p. ej. guías CC-BY-4.0 / CC0 / dominio público) y se disponga del token de escritura HF y la clave privada Ed25519 offline:

1. Validar el registro comercial:
   ```bash
   python scripts/rag/verify_commercial_corpus.py --selftest
   ```
2. Ejecutar el pipeline de vectorización dual, empaquetado, firma Ed25519 y evaluación con el golden set de `#225` (`Recall@5`, MRR, citas, abstención y 0 PII).
3. Publicar la revisión `v0.2.0` en el dataset privado de HF manteniendo `v0.1.0` para rollback.
4. Actualizar `infra/rag/rag.lock.json` con los nuevos SHA-256 y verificar localmente:
   ```bash
   make rag-fetch && make rag-verify && make rag-check
   ```

## 3. Acta de revisión legal externa (Checklist de firma)

| Requisito legal | Estado técnico | Firma asesoría legal externa |
|---|---|---|
| Exclusión total de fuentes `CC-BY-NC` y `PROPRIETARY` en `sources.production.yaml` | Verificado automáticamente (`verify_commercial_corpus.py`) | Pendiente firma externa antes de lanzamiento comercial |
| Cero datos personales de pacientes (`contains_phi: false`) | Verificado automáticamente | Pendiente firma externa |
| Atribución visible en app y `docs/rag/ATTRIBUTIONS.production.md` | Generado y verificado | Pendiente firma externa |
| Cobertura de sustitución de guías esenciales (`ATLS`/`Bates`/`OPS NC`) por fuentes CC-BY-4.0 / dominio público o permiso escrito | Planificado para expansión de `v0.2.0+` | Pendiente revisión comercial |
