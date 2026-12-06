# Pacientes, encuentros y notas v2

> Referencia: [ADR 0017](adr/0017-modelo-v2-paciente-fragmento-ancla.md) y
> [ADR 0018](https://github.com/Gardic-Coder/Proyecto-Clinico/issues/247)
> (nube Zero-Knowledge y sincronización).

## 1. Modelo

```text
Patient
  └── 1..N Encounter
  └── 1..N Note
             └── 1..N NoteFieldValue
```

- `Patient`: identidad local mínima (nombre visible, documento, fecha de
  nacimiento, sexo, contacto). Es PII directa y vive cifrada en SQLCipher.
- `Encounter`: episodio/asistencia (fecha, tipo, motivo, especialidad, lugar).
- `Note`: pertenece **siempre** a un paciente (`patient_id NOT NULL`). El
  encuentro es opcional (`encounter_id`).

## 2. Contrato de nota v2

- Esquema: `packages/contracts/schemas/note.v2.schema.json`
- Fixture: `packages/contracts/fixtures/note-v2-example.json`
- Campos nuevos: `contract_version: 2`, `patient_id` obligatorio,
  `encounter_id` opcional.
- Las notas v1 se aceptan solo para importación/backup y se les asigna el
  paciente placeholder.

Validación:

```bash
make contracts-check
```

## 3. Paciente placeholder

- ID estable: `01950f3a-0000-7000-8000-0000000000ff`.
- `is_placeholder = 1` y nombre “Paciente sin identificar”.
- Existe siempre en la BD v3 para que las notas creadas antes de #208 tengan
  un propietario válido.
- La UI lo oculta por defecto; puede reasignarse a un paciente real.

## 4. Búsqueda y aislamiento

- `patients_fts` indexa nombre y documento dentro de la BD cifrada.
- La búsqueda de pacientes es **solo local**; no hay índice de pacientes en
  servidor.
- Una nota nunca puede mezclar pacientes: si `encounter_id` existe, su
  `patient_id` debe coincidir con el de la nota.
- `listNotesByPatient(patientId)` alimenta el timeline de #208.

## 5. Borrado

- `softDeletePatient` oculta al paciente y lo retira de FTS.
- `purgePatient` borra en una transacción:
  1. Notas del paciente (cascade de valores/fragmentos).
  2. Entradas FTS de esas notas.
  3. Encuentros.
  4. Entrada FTS del paciente.
  5. Paciente.
- `ON DELETE RESTRICT` en `notes.patient_id` impide borrar un paciente con
  notas sin purga explícita.

## 6. Privacidad

- `Patient` se cifra en reposo con SQLCipher; nunca se envía al servidor.
- No se registran nombres, documentos ni contactos en logs ni telemetría.
- El formato de blob cifrado para sincronización se define en el ADR 0018
  (#247); este modelo solo prepara IDs, revisión y tombstones.
