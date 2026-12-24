package rag

import (
	"context"
	"sort"
	"testing"
	"time"
)

func TestRAGServiceTopKFiltersCitationsCacheAndLatency(t *testing.T) {
	repo := NewMemoryRepository()
	svc := NewService(repo, 2*time.Minute)

	chunks := []Chunk{
		{
			ChunkID:     "cardio-sca-01",
			SourceID:    "esc-acs-2023",
			SourceTitle: "Guía ESC Síndrome Coronario Agudo",
			License:     "CC-BY-4.0",
			Specialty:   "cardiologia",
			Pathology:   "sca",
			Page:        14,
			Content:     "En dolor toracico sugestivo de sindrome coronario agudo realizar electrocardiograma de 12 derivaciones en menos de 10 minutos y troponina de alta sensibilidad.",
		},
		{
			ChunkID:     "cardio-ic-02",
			SourceID:    "esc-hf-2023",
			SourceTitle: "Guía ESC Insuficiencia Cardíaca",
			License:     "CC-BY-4.0",
			Specialty:   "cardiologia",
			Pathology:   "insuficiencia_cardiaca",
			Page:        32,
			Content:     "En insuficiencia cardiaca con fraccion de eyeccion reducida evaluar peptidos natriureticos BNP o NT-proBNP y ecocardiografia transtoracica.",
		},
		{
			ChunkID:     "neumo-nac-01",
			SourceID:    "separ-nac-2024",
			SourceTitle: "Guía Neumonía Adquirida en la Comunidad",
			License:     "CC-BY-4.0",
			Specialty:   "neumologia",
			Pathology:   "neumonia",
			Page:        8,
			Content:     "La escala CURB-65 estratifica gravedad en neumonia adquirida en la comunidad considerando confusion, urea, frecuencia respiratoria, presion arterial y edad.",
		},
	}
	if err := svc.Ingest(context.Background(), chunks); err != nil {
		t.Fatalf("Ingest: %v", err)
	}

	// 1. Recuperación top-k con cita exacta (fuente + página + chunk_id).
	res, err := svc.Search(context.Background(), SearchRequest{
		Query:     "dolor toracico electrocardiograma troponina sindrome coronario agudo",
		Specialty: "cardiologia",
		TopK:      2,
		MinScore:  0.1,
	})
	if err != nil {
		t.Fatalf("Search: %v", err)
	}
	if len(res.Citations) == 0 || res.Citations[0].ChunkID != "cardio-sca-01" || res.Citations[0].Page != 14 {
		t.Fatalf("cita top-1 inesperada: %+v", res.Citations)
	}
	if res.Cached {
		t.Fatal("primera búsqueda no debía ser cache hit")
	}

	// 2. Segunda búsqueda idéntica sirve desde caché efímera TTL.
	res2, err := svc.Search(context.Background(), SearchRequest{
		Query:     "dolor toracico electrocardiograma troponina sindrome coronario agudo",
		Specialty: "cardiologia",
		TopK:      2,
		MinScore:  0.1,
	})
	if err != nil || !res2.Cached || len(res2.Citations) != len(res.Citations) {
		t.Fatalf("segunda búsqueda debía usar caché TTL: res2=%+v err=%v", res2, err)
	}

	// 3. Filtro de especialidad reduce espacio de búsqueda (neumologia excluye cardiologia).
	neumoRes, err := svc.Search(context.Background(), SearchRequest{
		Query:     "escala CURB-65 neumonia gravedad",
		Specialty: "neumologia",
		TopK:      5,
		MinScore:  0.05,
	})
	if err != nil {
		t.Fatalf("Search neumologia: %v", err)
	}
	if len(neumoRes.Citations) != 1 || neumoRes.Citations[0].ChunkID != "neumo-nac-01" {
		t.Fatalf("filtro especialidad debía devolver solo neumologia, got %+v", neumoRes.Citations)
	}

	// 4. Verificación p95 de latencia sobre 20 consultas sintéticas (< 100 ms objetivo local).
	latencies := make([]int64, 0, 20)
	for i := 0; i < 20; i++ {
		r, err := svc.Search(context.Background(), SearchRequest{
			Query: "dolor toracico troponina", TopK: 3,
		})
		if err != nil {
			t.Fatalf("search iter %d: %v", i, err)
		}
		latencies = append(latencies, r.LatencyMs)
	}
	sort.Slice(latencies, func(i, j int) bool { return latencies[i] < latencies[j] })
	p95 := latencies[18]
	if p95 > 100 {
		t.Fatalf("latencia p95 demasiado alta: %d ms", p95)
	}
}
